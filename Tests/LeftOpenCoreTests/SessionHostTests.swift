@testable import LeftOpenCore
import XCTest

final class SessionHostTests: XCTestCase {
    private struct Proc {
        var parent: Int32
        var path: String
        var arguments: [String] = []
        var environment: [String: String] = [:]
        var tty: String?
    }

    private static let bundles: [String: (id: String?, name: String)] = [
        "/Applications/Terminal.app": ("com.apple.Terminal", "Terminal"),
        "/Applications/iTerm.app": ("com.googlecode.iterm2", "iTerm2"),
        "/Applications/cmux.app": ("com.cmuxterm.app", "cmux"),
        "/Applications/Ghostty.app": ("com.mitchellh.ghostty", "Ghostty"),
        "/Applications/Visual Studio Code.app": ("com.microsoft.VSCode", "Code"),
        "/Applications/Agent Desk.app": ("dev.example.agentdesk", "Agent Desk"),
    ]

    private func probe(_ table: [Int32: Proc]) -> SessionHostProbe {
        SessionHostProbe(
            parent: { table[$0]?.parent },
            executablePath: { table[$0]?.path },
            arguments: { table[$0]?.arguments ?? [] },
            environment: { table[$0]?.environment ?? [:] },
            tty: { table[$0]?.tty },
            allPIDs: { Array(table.keys) },
            bundleInfo: { Self.bundles[$0] })
    }

    private let rexServer = "/Users/me/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
    private let block = "block:01a23f05-c9ef-7b1f-8dd6-97a31206028f"

    func testRexBlockFromEnvironment() {
        let host = SessionHostResolver.resolve(pid: 100, probe: probe([
            100: Proc(parent: 90, path: "/Users/me/.local/share/claude/versions/2.1.332",
                      environment: ["REX_BLOCK": block], tty: "/dev/ttys010"),
            90: Proc(parent: 80, path: "/bin/zsh", tty: "/dev/ttys010"),
            80: Proc(parent: 70, path: "/usr/bin/login", tty: "/dev/ttys010"),
            70: Proc(parent: 1, path: rexServer,
                     arguments: [rexServer, "server", "run", "--listen", "unix:///Users/me/rex/serve"]),
        ]))
        XCTAssertEqual(host?.app?.bundleID, "com.superlogical.rex")
        XCTAssertEqual(host?.displayName, "Rex")
        XCTAssertEqual(host?.buttonName, "Rex")
        XCTAssertEqual(host?.tty, "/dev/ttys010")
        XCTAssertEqual(host?.panes, [.rex(block: block, executable: rexServer, listen: "unix:///Users/me/rex/serve")])
    }

    func testRexWithoutAValidBlockOnlyActivatesTheApp() {
        let host = SessionHostResolver.resolve(pid: 100, probe: probe([
            100: Proc(parent: 70, path: "/x/claude", environment: ["REX_BLOCK": "block:../../etc"]),
            70: Proc(parent: 1, path: rexServer, arguments: [rexServer, "server", "run"]),
        ]))
        XCTAssertEqual(host?.displayName, "Rex")
        XCTAssertEqual(host?.panes, [])
        XCTAssertEqual(host?.canSelectPane, false)
    }

    func testHerdrPaneReachesTheAppThroughItsClient() {
        let herdr = "/Users/me/.local/bin/herdr"
        let host = SessionHostResolver.resolve(pid: 100, probe: probe([
            100: Proc(parent: 90, path: "/x/claude",
                      environment: ["HERDR_PANE_ID": "w7:pX", "HERDR_SOCKET_PATH": "/Users/me/.config/herdr/herdr.sock"],
                      tty: "/dev/ttys010"),
            90: Proc(parent: 50, path: "/bin/zsh", tty: "/dev/ttys010"),
            50: Proc(parent: 1, path: herdr, arguments: ["herdr", "server"]),
            // A one-shot command is not a client.
            61: Proc(parent: 1, path: herdr, arguments: ["herdr", "agent", "list"], tty: "/dev/ttys003"),
            60: Proc(parent: 59, path: herdr, arguments: ["herdr"], tty: "/dev/ttys000"),
            59: Proc(parent: 58, path: "/bin/zsh", tty: "/dev/ttys000"),
            58: Proc(parent: 57, path: "/usr/bin/login", tty: "/dev/ttys000"),
            57: Proc(parent: 1, path: "/Applications/cmux.app/Contents/MacOS/cmux"),
        ]))
        XCTAssertEqual(host?.app?.name, "cmux")
        XCTAssertEqual(host?.app?.pid, 57)
        XCTAssertEqual(host?.displayName, "herdr in cmux")
        XCTAssertEqual(host?.buttonName, "herdr")
        XCTAssertEqual(host?.panes, [.herdr(pane: "w7:pX", executable: herdr, socket: "/Users/me/.config/herdr/herdr.sock")])
    }

    func testHerdrClientInsideRexSelectsBothPanes() {
        let herdr = "/usr/local/bin/herdr"
        let host = SessionHostResolver.resolve(pid: 100, probe: probe([
            100: Proc(parent: 50, path: "/x/claude", environment: ["HERDR_PANE_ID": "w1:p2"]),
            50: Proc(parent: 1, path: herdr, arguments: ["herdr", "server"]),
            60: Proc(parent: 70, path: herdr, arguments: ["herdr"], environment: ["REX_BLOCK": block], tty: "/dev/ttys001"),
            70: Proc(parent: 1, path: rexServer, arguments: [rexServer, "server", "run"]),
        ]))
        XCTAssertEqual(host?.displayName, "herdr in Rex")
        XCTAssertEqual(host?.panes, [.rex(block: block, executable: rexServer, listen: nil),
                                     .herdr(pane: "w1:p2", executable: herdr, socket: nil)])
    }

    func testTmuxPaneUsesTheSocketFromTheEnvironment() {
        let tmux = "/opt/homebrew/bin/tmux"
        let host = SessionHostResolver.resolve(pid: 100, probe: probe([
            100: Proc(parent: 50, path: "/x/codex",
                      environment: ["TMUX": "/private/tmp/tmux-501/default,50,0", "TMUX_PANE": "%3"]),
            50: Proc(parent: 1, path: tmux, arguments: ["tmux"]),
            60: Proc(parent: 61, path: tmux, arguments: ["tmux", "attach"], tty: "/dev/ttys002"),
            61: Proc(parent: 1, path: "/Applications/Ghostty.app/Contents/MacOS/ghostty"),
        ]))
        XCTAssertEqual(host?.displayName, "tmux in Ghostty")
        XCTAssertEqual(host?.panes, [.tmux(pane: "%3", executable: tmux, socket: "/private/tmp/tmux-501/default")])
    }

    func testTerminalAppSelectsTheTabByTTY() {
        let host = SessionHostResolver.resolve(pid: 100, probe: probe([
            100: Proc(parent: 90, path: "/x/claude", tty: "/dev/ttys004"),
            90: Proc(parent: 80, path: "/bin/zsh", tty: "/dev/ttys004"),
            80: Proc(parent: 70, path: "/usr/bin/login", tty: "/dev/ttys004"),
            70: Proc(parent: 1, path: "/Applications/Terminal.app/Contents/MacOS/Terminal"),
        ]))
        XCTAssertEqual(host?.app?.family, .terminal)
        XCTAssertEqual(host?.panes, [.tab(tty: "/dev/ttys004")])
    }

    func testITermServerHelperBelongsToITerm() {
        let host = SessionHostResolver.resolve(pid: 100, probe: probe([
            100: Proc(parent: 70, path: "/x/claude", tty: "/dev/ttys009"),
            70: Proc(parent: 1, path: "/Users/me/Library/Application Support/iTerm2/iTermServer-3.6.4"),
        ]))
        XCTAssertEqual(host?.app?.family, .iterm)
        XCTAssertEqual(host?.panes, [.tab(tty: "/dev/ttys009")])
    }

    func testIntegratedTerminalBelongsToTheOutermostApp() {
        let host = SessionHostResolver.resolve(pid: 100, probe: probe([
            100: Proc(parent: 70, path: "/x/claude", tty: "/dev/ttys012"),
            70: Proc(parent: 1, path: "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)"),
        ]))
        XCTAssertEqual(host?.app?.family, .vscode)
        XCTAssertEqual(host?.app?.pid, 70)
        XCTAssertEqual(host?.panes, [], "VS Code is only activated")
    }

    func testGUIAppRunningAHeadlessAgent() {
        let host = SessionHostResolver.resolve(pid: 100, probe: probe([
            100: Proc(parent: 70, path: "/Users/me/.local/bin/claude", arguments: ["claude", "-p"]),
            70: Proc(parent: 1, path: "/Applications/Agent Desk.app/Contents/MacOS/PHKitty"),
        ]))
        XCTAssertEqual(host?.displayName, "Agent Desk")
        XCTAssertEqual(host?.app?.family, .other)
        XCTAssertNil(host?.tty)
    }

    func testNoHostWhenTheChainReachesLaunchd() {
        XCTAssertNil(SessionHostResolver.resolve(pid: 100, probe: probe([
            100: Proc(parent: 90, path: "/x/claude"),
            90: Proc(parent: 1, path: "/bin/zsh"),
        ])))
    }

    func testTTYNames() {
        XCTAssertEqual(SessionHostResolver.ttyPath(deviceName: "ttys010"), "/dev/ttys010")
        XCTAssertEqual(SessionHostResolver.ttyPath(deviceName: " ttys010 "), "/dev/ttys010")
        XCTAssertEqual(SessionHostResolver.ttyPath(deviceName: "/dev/ttys002"), "/dev/ttys002")
        XCTAssertNil(SessionHostResolver.ttyPath(deviceName: "??"))
        XCTAssertNil(SessionHostResolver.ttyPath(deviceName: ""))
        XCTAssertNil(SessionHostResolver.ttyPath(deviceName: nil))
        XCTAssertNil(SessionHostResolver.ttyPath(deviceName: "../etc/passwd"))
    }

    func testProcArgsSplitsArgumentsFromEnvironment() {
        var buffer: [UInt8] = [3, 0, 0, 0]
        for part in ["/usr/bin/claude", "", "", "claude", "--resume", "", "REX_BLOCK=\(block)", "A=b=c", "", "junk"] {
            buffer += Array(part.utf8) + [0]
        }
        let split = SessionHostResolver.splitProcArgs(buffer)
        XCTAssertEqual(split.arguments, ["claude", "--resume", ""])
        XCTAssertEqual(split.environment, ["REX_BLOCK": block, "A": "b=c"])
        XCTAssertTrue(SessionHostResolver.splitProcArgs([1, 0]).arguments.isEmpty)
    }

    func testListenAddressIsUnixOnly() {
        XCTAssertEqual(SessionHostResolver.unixListenAddress(["rex", "server", "run", "--listen", "unix:///a/b"]), "unix:///a/b")
        XCTAssertEqual(SessionHostResolver.unixListenAddress(["--listen=unix:///c"]), "unix:///c")
        XCTAssertNil(SessionHostResolver.unixListenAddress(["--listen", "tcp://0.0.0.0:9"]))
    }

    func testIDs() {
        XCTAssertTrue(SessionHostResolver.isRexID(block, kind: "block"))
        XCTAssertFalse(SessionHostResolver.isRexID(block, kind: "session"))
        XCTAssertTrue(SessionHostResolver.isPlainID("w7:pX"))
        XCTAssertFalse(SessionHostResolver.isPlainID("w7; rm -rf"))
        XCTAssertTrue(SessionHostResolver.isTmuxPane("%12"))
        XCTAssertFalse(SessionHostResolver.isTmuxPane("%"))
        XCTAssertEqual(SessionHostResolver.tmuxSocket("/tmp/tmux-501/default,123,0"), "/tmp/tmux-501/default")
    }

    func testFamilies() {
        XCTAssertEqual(TerminalFamily.classify(bundleID: "com.apple.Terminal"), .terminal)
        XCTAssertEqual(TerminalFamily.classify(bundleID: "com.cmuxterm.app"), .cmux)
        XCTAssertEqual(TerminalFamily.classify(bundleID: "com.todesktop.230313mzl4w4u92"), .cursor)
        XCTAssertEqual(TerminalFamily.classify(bundleID: nil), .other)
        XCTAssertTrue(TerminalFamily.iterm.selectsTabByTTY)
        XCTAssertFalse(TerminalFamily.ghostty.selectsTabByTTY)
    }
}
