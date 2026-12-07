import XCTest
@testable import LeftOpenCore

final class BrowserUseTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_796_550_000)

    func testStates() {
        let recent = now.addingTimeInterval(-60)
        let calls: [ControlTool: Date] = [.playwright: recent, .computerUse: now]
        XCTAssertEqual(BrowserUseRules.use(isWorking: true, calls: calls, launched: nil, now: now),
                       BrowserUse(state: .active, tool: .playwright, lastUsedAt: recent, browserPID: nil))
        // Idle, nothing left open, used a minute ago: recent.
        XCTAssertEqual(BrowserUseRules.use(isWorking: false, calls: calls, launched: nil, now: now)?.state, .recent)
        // Idle with its own browser still running: open, even when the last use is days old.
        let old = now.addingTimeInterval(-2 * 86_400)
        let launched = LaunchedBrowser(pid: 700, tool: .playwright)
        XCTAssertEqual(BrowserUseRules.use(isWorking: false, calls: [.playwright: old], launched: launched, now: now),
                       BrowserUse(state: .open, tool: .playwright, lastUsedAt: old, browserPID: 700))
        XCTAssertEqual(BrowserUseRules.use(isWorking: false, calls: [:], launched: launched, now: now)?.lastUsedAt, nil)
        // Long ago and nothing open: no badge. Computer use alone is not browser use.
        XCTAssertNil(BrowserUseRules.use(isWorking: true, calls: [.chromeExtension: old], launched: nil, now: now))
        XCTAssertNil(BrowserUseRules.use(isWorking: true, calls: [.computerUse: now], launched: nil, now: now))
    }

    func testNamesTheLatestTool() {
        let calls: [ControlTool: Date] = [.playwright: now.addingTimeInterval(-600), .chromeExtension: now.addingTimeInterval(-60)]
        XCTAssertEqual(BrowserUseRules.use(isWorking: false, calls: calls, launched: nil, now: now)?.tool, .chromeExtension)
    }

    func testAttributesLaunchedBrowsersToTheirSession() {
        // claude (100) → npm exec @playwright/mcp (110) → node playwright-mcp (120) → Chrome (130) → helper (131)
        // claude (200) → chrome-devtools-mcp (210), nothing launched; the user's own Chrome (300) under launchd.
        let parents: [Int32: Int32] = [100: 50, 110: 100, 120: 110, 130: 120, 131: 130, 200: 50, 210: 200, 300: 1]
        let paths: [Int32: String] = [
            100: "/Users/me/.local/share/claude/versions/2.1.337", 110: "/usr/local/bin/node", 120: "/usr/local/bin/node",
            130: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
            131: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper",
            200: "/Users/me/.local/share/claude/versions/2.1.337", 210: "/usr/local/bin/node",
            300: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        ]
        let args: [Int32: [String]] = [
            100: ["claude"], 110: ["npm", "exec", "@playwright/mcp@latest"], 120: ["node", "/x/.bin/playwright-mcp"],
            200: ["claude"], 210: ["chrome-devtools-mcp", "--autoConnect"],
        ]
        let probe = SessionHostProbe(parent: { parents[$0] }, executablePath: { paths[$0] }, arguments: { args[$0] ?? [] },
                                     environment: { _ in [:] }, tty: { _ in nil },
                                     allPIDs: { Array(parents.keys) + [130, 131, 300] }, bundleInfo: { _ in nil })
        let found = LaunchedBrowser.byAncestor(probe: probe)
        XCTAssertEqual(found[100], LaunchedBrowser(pid: 130, tool: .playwright))
        XCTAssertNil(found[200])
        XCTAssertNil(found[1])
        XCTAssertFalse(found.values.contains { $0.pid == 300 }, "the user's own Chrome isn't the agent's")
    }

    func testSummary() {
        let used = now.addingTimeInterval(-2 * 3600)
        let use = BrowserUse(state: .open, tool: .playwright, lastUsedAt: used, browserPID: 1)
        XCTAssertTrue(use.summary(now: now).hasPrefix("Playwright · Open · last used"))
        XCTAssertTrue(use.summary(now: now).hasSuffix("(2h ago)"))
        XCTAssertEqual(BrowserUse(state: .open, tool: .chromeDevTools, lastUsedAt: nil, browserPID: 1).summary(now: now),
                       "Chrome DevTools · Open")
    }
}
