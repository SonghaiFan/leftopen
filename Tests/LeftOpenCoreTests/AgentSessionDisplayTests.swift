import XCTest
@testable import LeftOpenCore

final class AgentSessionDisplayTests: XCTestCase {
    private func activity(port: Int, pid: Int32, session: AgentSession?, command: String = "node") -> Activity {
        let listener = Listener(pid: pid, command: command, uid: Int32(getuid()), user: nil, port: port, addresses: ["127.0.0.1"])
        let process = ProcessFact(pid: pid, ppid: 1, command: command, executablePath: "/usr/bin/\(command)",
                                  uid: Int32(getuid()), user: nil, cwd: "/work/site")
        var activity = Activity(listener: listener, process: process, parentChain: [], projectMarker: nil,
                                applicationBundle: nil, scope: .local,
                                inference: OwnerInference(label: "x", category: .service, confidence: "high", reason: "test"))
        activity.agentSession = session
        return activity
    }

    private func session(status: String? = "idle", computer: Bool = false, browser: BrowserUse? = nil) -> AgentSession {
        var s = AgentSession(tool: .claude, name: "Fix login redirect", sessionID: "id", status: status)
        if computer { s.computerUse = ComputerUseHold(state: .standby, acquiredAt: Date(), lastUsedAt: Date()) }
        s.browserUse = browser
        return s
    }

    func testToolDescriptionAddsVersionOnlyForVersionNamedExecutables() {
        let s = session()
        XCTAssertEqual(s.toolDescription(command: "2.1.337"), "Claude Code 2.1.337")
        XCTAssertEqual(s.toolDescription(command: "claude"), "Claude Code")
        XCTAssertEqual(s.toolDescription(command: "12"), "Claude Code")
        XCTAssertEqual(s.toolDescription(command: ""), "Claude Code")
    }

    func testStatusLabel() {
        XCTAssertEqual(session(status: "busy").statusLabel, "Working")
        XCTAssertEqual(session(status: "idle").statusLabel, "Idle")
        XCTAssertEqual(session(status: "paused").statusLabel, "paused")
        XCTAssertNil(session(status: nil).statusLabel)
    }

    func testUsingSummary() {
        XCTAssertNil(session().usingSummary)
        XCTAssertEqual(session(computer: true).usingSummary, "Computer use: Standby")
        let open = BrowserUse(state: .open, tool: .playwright, lastUsedAt: nil, browserPID: 7)
        XCTAssertEqual(session(browser: open).usingSummary, "Browser: Open (Playwright)")
        let none = BrowserUse(state: .noWindow, tool: .chromeDevTools, lastUsedAt: nil, browserPID: 7, windows: 0)
        XCTAssertEqual(session(computer: true, browser: none).usingSummary,
                       "Computer use: Standby · Browser: No window (Chrome DevTools)")
    }

    func testFilters() {
        let plain = activity(port: 3000, pid: 1, session: nil)
        let idle = activity(port: 4000, pid: 2, session: session())
        let holding = activity(port: 4001, pid: 3, session: session(computer: true))
        let browsing = activity(port: 4002, pid: 4, session: session(browser:
            BrowserUse(state: .recent, tool: .chromeExtension, lastUsedAt: nil, browserPID: nil)))
        let all = [plain, idle, holding, browsing]

        XCTAssertEqual(AgentSessionFilter().apply(all).map(\.listener.port), [3000, 4000, 4001, 4002])
        XCTAssertEqual(AgentSessionFilter(arguments: ["--ai"]).apply(all).map(\.listener.port), [4000, 4001, 4002])
        XCTAssertEqual(AgentSessionFilter(arguments: ["--computer-use"]).apply(all).map(\.listener.port), [4001])
        XCTAssertEqual(AgentSessionFilter(arguments: ["--browser"]).apply(all).map(\.listener.port), [4002])
        XCTAssertEqual(AgentSessionFilter(arguments: ["--browser", "--computer-use"]).apply(all).map(\.listener.port), [4001, 4002])
        XCTAssertFalse(AgentSessionFilter(arguments: ["--browsers"]).isActive)
    }

    func testCommandsFollowWhatTheSessionHolds() {
        XCTAssertEqual(AgentSessionCommands.list(for: activity(port: 3000, pid: 1, session: nil)), [])
        XCTAssertEqual(AgentSessionCommands.list(for: activity(port: 4000, pid: 2, session: session())),
                       ["leftopen focus 4000", "leftopen close 4000"])
        let launched = BrowserUse(state: .open, tool: .playwright, lastUsedAt: nil, browserPID: 9)
        XCTAssertEqual(AgentSessionCommands.list(for: activity(port: 4001, pid: 3, session: session(computer: true, browser: launched))),
                       ["leftopen focus 4001", "leftopen show-browser 4001", "leftopen close-browser 4001",
                        "leftopen release-computer-use 4001", "leftopen close 4001"])
        // The extension runs in the user's own Chrome: it can be shown, never closed.
        let extensionUse = BrowserUse(state: .recent, tool: .chromeExtension, lastUsedAt: nil, browserPID: nil)
        XCTAssertEqual(AgentSessionCommands.list(for: activity(port: 4002, pid: 4, session: session(browser: extensionUse))),
                       ["leftopen focus 4002", "leftopen show-browser 4002", "leftopen close 4002"])
        // A tool that left no browser behind has nothing to show.
        let gone = BrowserUse(state: .recent, tool: .playwright, lastUsedAt: nil, browserPID: nil)
        XCTAssertFalse(session(browser: gone).canShowBrowser)
    }

    func testPaneDescriptions() {
        XCTAssertEqual(SessionPane.rex(block: "block:1", executable: "/rex", listen: nil).planDescription, "Rex block block:1")
        XCTAssertEqual(SessionPane.herdr(pane: "w7:pX", executable: "/herdr", socket: nil).planDescription, "herdr pane w7:pX")
        XCTAssertEqual(SessionPane.tmux(pane: "%3", executable: "/tmux", socket: "/s").planDescription, "tmux pane %3")
        XCTAssertEqual(SessionPane.tab(tty: "ttys004").planDescription, "tab on ttys004")
        XCTAssertEqual(SessionPane.tab(tty: "ttys004").noun, "tab")
        XCTAssertEqual(SessionPane.tmux(pane: "%3", executable: "/tmux", socket: "/s").noun, "pane")
    }
}
