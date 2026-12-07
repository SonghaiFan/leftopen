import Darwin
import XCTest
@testable import LeftOpenCore

final class AgentControlTests: XCTestCase {
    /// A fake process table. Signals end a process (or not) as each test decides.
    final class Table {
        var parents: [Int32: Int32] = [:]
        var paths: [Int32: String] = [:]
        var args: [Int32: [String]] = [:]
        var uids: [Int32: UInt32] = [:]
        var starts: [Int32: UInt64] = [:]
        var alive: Set<Int32> = []
        var files: [String: Data] = [:]
        var sent: [(Int32, Int32)] = []
        /// The signal that makes a process exit; nil = it never exits.
        var exitsOn: [Int32: Int32] = [:]
        /// How many of that signal it takes (Ctrl-C twice).
        var signalsNeeded: [Int32: Int] = [:]

        func add(_ pid: Int32, parent: Int32, path: String, args: [String] = [], start: UInt64 = 1_000) {
            parents[pid] = parent; paths[pid] = path; self.args[pid] = args
            uids[pid] = 501; starts[pid] = start; alive.insert(pid)
        }

        var probe: AgentControlProbe {
            AgentControlProbe(
                parent: { self.parents[$0] }, executablePath: { self.alive.contains($0) ? self.paths[$0] : nil },
                arguments: { self.args[$0] ?? [] }, uid: { self.uids[$0] },
                startTime: { self.alive.contains($0) ? self.starts[$0] : nil }, isAlive: { self.alive.contains($0) },
                send: { pid, sig in
                    self.sent.append((pid, sig))
                    let count = self.sent.filter { $0.0 == pid && $0.1 == sig }.count
                    if sig == SIGKILL || (self.exitsOn[pid] == sig && count >= (self.signalsNeeded[pid] ?? 1)) {
                        self.alive.remove(pid)
                    }
                    return 0
                },
                sleep: { _ in }, readFile: { self.files[$0] }, currentUID: 501, currentPID: 99)
        }
    }

    let chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    let agent = "/Users/me/.local/share/claude/versions/2.1.337"

    /// agent (100) → npm exec @playwright/mcp (110) → node playwright-mcp (120) → Chrome (130);
    /// the user's own Chrome (300) under launchd.
    func browserTable() -> Table {
        let t = Table()
        t.add(100, parent: 50, path: agent)
        t.add(110, parent: 100, path: "/usr/local/bin/node", args: ["npm", "exec", "@playwright/mcp@latest"])
        t.add(120, parent: 110, path: "/usr/local/bin/node", args: ["node", "/x/.bin/playwright-mcp"])
        t.add(130, parent: 120, path: chrome, args: [chrome, "--user-data-dir=/tmp/p", "--remote-debugging-pipe"], start: 5_000)
        t.add(300, parent: 1, path: chrome, args: [chrome])
        return t
    }

    func testClosesTheSessionsOwnBrowserWithSIGTERM() throws {
        let t = browserTable()
        t.exitsOn[130] = SIGTERM
        let plan = try AgentControl.planCloseBrowser(sessionPID: 100, browserPID: 130, probe: t.probe)
        XCTAssertEqual(plan.tool, .playwright)
        XCTAssertEqual(try AgentControl.closeBrowser(plan, probe: t.probe), .ended)
        XCTAssertEqual(t.sent.map(\.1), [SIGTERM])
        XCTAssertTrue(t.alive.contains(300), "the user's Chrome is never touched")
    }

    func testEscalatesToSIGKILLOnlyForTheSameProcess() throws {
        let t = browserTable()
        let plan = try AgentControl.planCloseBrowser(sessionPID: 100, browserPID: 130, probe: t.probe)
        XCTAssertEqual(try AgentControl.closeBrowser(plan, probe: t.probe), .endedAfterEscalation)
        XCTAssertEqual(t.sent.map(\.1), [SIGTERM, SIGKILL])
    }

    func testRefusesTheUsersOwnChrome() {
        let t = browserTable()
        XCTAssertThrowsError(try AgentControl.planCloseBrowser(sessionPID: 100, browserPID: 300, probe: t.probe))
        // Even with automation flags, a launchd-parented Chrome is the user's.
        t.args[300] = [chrome, "--user-data-dir=/tmp/x"]
        XCTAssertThrowsError(try AgentControl.planCloseBrowser(sessionPID: 100, browserPID: 300, probe: t.probe))
        XCTAssertTrue(t.sent.isEmpty)
    }

    func testRefusesWhenAncestryIsBroken() {
        let t = browserTable()
        // Reparented away from the session's browser tool.
        t.parents[130] = 400
        t.add(400, parent: 50, path: "/usr/local/bin/node", args: ["node", "something-else"])
        XCTAssertThrowsError(try AgentControl.planCloseBrowser(sessionPID: 100, browserPID: 130, probe: t.probe))
        // A browser under another session's tool doesn't belong to this one.
        let u = browserTable()
        XCTAssertThrowsError(try AgentControl.planCloseBrowser(sessionPID: 200, browserPID: 130, probe: u.probe))
        // Directly under the session, without the browser tool in between: refused.
        let v = browserTable()
        v.parents[130] = 100
        XCTAssertThrowsError(try AgentControl.planCloseBrowser(sessionPID: 100, browserPID: 130, probe: v.probe))
    }

    func testRefusesNonBrowsersAndPlainBrowsers() {
        let t = browserTable()
        XCTAssertThrowsError(try AgentControl.planCloseBrowser(sessionPID: 100, browserPID: 120, probe: t.probe))
        t.args[130] = [chrome]
        XCTAssertThrowsError(try AgentControl.planCloseBrowser(sessionPID: 100, browserPID: 130, probe: t.probe))
        t.args[130] = [chrome, "--user-data-dir=/tmp/p"]
        t.uids[130] = 502
        XCTAssertThrowsError(try AgentControl.planCloseBrowser(sessionPID: 100, browserPID: 130, probe: t.probe))
    }

    func testRefusesPIDReuse() throws {
        let t = browserTable()
        let plan = try AgentControl.planCloseBrowser(sessionPID: 100, browserPID: 130, probe: t.probe)
        t.starts[130] = 9_999
        XCTAssertThrowsError(try AgentControl.closeBrowser(plan, probe: t.probe))
        XCTAssertTrue(t.sent.isEmpty)
    }

    // MARK: Release computer use

    let lockPath = "/fake/computer-use.lock"
    let sessions = "/fake/sessions"

    func releaseTable(lockPID: Int32 = 100, lockSession: String = "abc", fileSession: String = "abc") -> Table {
        let t = Table()
        t.add(100, parent: 50, path: agent, start: 7_000)
        t.files[lockPath] = Data(#"{"sessionId":"\#(lockSession)","pid":\#(lockPID),"acquiredAt":1796468395356}"#.utf8)
        t.files["\(sessions)/100.json"] = Data(#"{"pid":100,"sessionId":"\#(fileSession)","name":"Fix login redirect"}"#.utf8)
        return t
    }

    func testReleaseSendsCtrlCTwice() throws {
        let t = releaseTable()
        t.exitsOn[100] = SIGINT
        t.signalsNeeded[100] = 2
        let plan = try AgentControl.planReleaseComputerUse(sessionPID: 100, lockPath: lockPath, sessionsDirectory: sessions, probe: t.probe)
        XCTAssertEqual(plan.sessionName, "Fix login redirect")
        XCTAssertEqual(try AgentControl.releaseComputerUse(plan, lockPath: lockPath, sessionsDirectory: sessions, probe: t.probe), .ended)
        XCTAssertEqual(t.sent.map(\.1), [SIGINT, SIGINT])
        XCTAssertNotNil(t.files[lockPath], "the lock file is never touched")
    }

    func testReleaseEscalatesToSIGTERM() throws {
        let t = releaseTable()
        t.exitsOn[100] = SIGTERM
        let plan = try AgentControl.planReleaseComputerUse(sessionPID: 100, lockPath: lockPath, sessionsDirectory: sessions, probe: t.probe)
        XCTAssertEqual(try AgentControl.releaseComputerUse(plan, lockPath: lockPath, sessionsDirectory: sessions, probe: t.probe),
                       .endedAfterEscalation)
        XCTAssertEqual(t.sent.map(\.1), [SIGINT, SIGINT, SIGTERM])
    }

    func testReleaseRefusesMismatchedLock() {
        for t in [releaseTable(lockPID: 101), releaseTable(lockSession: "other"), releaseTable(fileSession: "other")] {
            XCTAssertThrowsError(try AgentControl.planReleaseComputerUse(sessionPID: 100, lockPath: lockPath,
                                                                          sessionsDirectory: sessions, probe: t.probe))
            XCTAssertTrue(t.sent.isEmpty)
        }
        let noLock = releaseTable()
        noLock.files[lockPath] = nil
        XCTAssertThrowsError(try AgentControl.planReleaseComputerUse(sessionPID: 100, lockPath: lockPath,
                                                                      sessionsDirectory: sessions, probe: noLock.probe))
    }

    func testReleaseRefusesPIDReuseAndALockThatMoved() throws {
        let t = releaseTable()
        let plan = try AgentControl.planReleaseComputerUse(sessionPID: 100, lockPath: lockPath, sessionsDirectory: sessions, probe: t.probe)
        t.starts[100] = 8_000
        XCTAssertThrowsError(try AgentControl.releaseComputerUse(plan, lockPath: lockPath, sessionsDirectory: sessions, probe: t.probe))
        let u = releaseTable()
        let plan2 = try AgentControl.planReleaseComputerUse(sessionPID: 100, lockPath: lockPath, sessionsDirectory: sessions, probe: u.probe)
        u.files[lockPath] = Data(#"{"sessionId":"zzz","pid":555,"acquiredAt":1}"#.utf8)
        XCTAssertThrowsError(try AgentControl.releaseComputerUse(plan2, lockPath: lockPath, sessionsDirectory: sessions, probe: u.probe))
        XCTAssertTrue(t.sent.isEmpty && u.sent.isEmpty)
    }

    func testReleaseRefusesSystemExecutablesAndOtherUsers() {
        let t = releaseTable()
        t.paths[100] = "/bin/sleep"
        XCTAssertThrowsError(try AgentControl.planReleaseComputerUse(sessionPID: 100, lockPath: lockPath, sessionsDirectory: sessions, probe: t.probe))
        let u = releaseTable()
        u.uids[100] = 0
        XCTAssertThrowsError(try AgentControl.planReleaseComputerUse(sessionPID: 100, lockPath: lockPath, sessionsDirectory: sessions, probe: u.probe))
    }

    func testSessionsDirectoryOverride() {
        XCTAssertEqual(AgentControl.sessionsDirectory(home: "/h", environment: [:]), "/h/.claude/sessions")
        XCTAssertEqual(AgentControl.sessionsDirectory(home: "/h", environment: ["LEFTOPEN_AGENT_SESSIONS_DIR": "/x"]), "/x")
    }
}
