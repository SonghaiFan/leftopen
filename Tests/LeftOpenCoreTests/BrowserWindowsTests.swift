import XCTest
@testable import LeftOpenCore

final class BrowserWindowsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_796_550_000)

    func testCountsOnlyRealWindows() {
        // What a windowless Playwright Chrome owns: offscreen strips plus a small floating layer.
        let windowless = [
            BrowserWindow(ownerPID: 53, layer: 0, width: 3360, height: 30),
            BrowserWindow(ownerPID: 53, layer: 0, width: 2056, height: 39),
            BrowserWindow(ownerPID: 53, layer: 3, width: 84, height: 77),
        ]
        XCTAssertNil(BrowserWindows.counts(windowless)[53])
        let windows = windowless + [
            BrowserWindow(ownerPID: 53, layer: 0, width: 1280, height: 800),
            BrowserWindow(ownerPID: 53, layer: 0, width: 1200, height: 700),  // e.g. minimized: still counts
            BrowserWindow(ownerPID: 53, layer: 8, width: 1280, height: 800),  // not a normal window level
            BrowserWindow(ownerPID: 99, layer: 0, width: 900, height: 600),
            BrowserWindow(ownerPID: 99, layer: 0, width: 199, height: 600),   // too narrow
        ]
        XCTAssertEqual(BrowserWindows.counts(windows), [53: 2, 99: 1])
    }

    func testStateFollowsWindows() {
        let old = now.addingTimeInterval(-40 * 60)
        func use(working: Bool, windows: Int?, last: Date = Date(timeIntervalSince1970: 1_796_550_000 - 40 * 60)) -> BrowserUse? {
            BrowserUseRules.use(isWorking: working, calls: [.playwright: last],
                                launched: LaunchedBrowser(pid: 700, tool: .playwright, windows: windows), now: now)
        }
        XCTAssertEqual(use(working: false, windows: 1)?.state, .open)
        XCTAssertEqual(use(working: false, windows: 0),
                       BrowserUse(state: .noWindow, tool: .playwright, lastUsedAt: old, browserPID: 700, windows: 0))
        // Uncounted windows keep the earlier behaviour.
        XCTAssertEqual(use(working: false, windows: nil)?.state, .open)
        // Active still wins while it's being used, whatever the windows.
        let active = use(working: true, windows: 0, last: now.addingTimeInterval(-30))
        XCTAssertEqual(active?.state, .active)
        XCTAssertEqual(active?.windows, 0)
    }

    func testLaunchedBrowserCarriesItsWindows() {
        let parents: [Int32: Int32] = [100: 50, 120: 100, 130: 120]
        let probe = SessionHostProbe(parent: { parents[$0] },
            executablePath: { $0 == 130 ? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" : "/usr/local/bin/node" },
            arguments: { $0 == 120 ? ["node", "/x/.bin/playwright-mcp"] : [] },
            environment: { _ in [:] }, tty: { _ in nil }, allPIDs: { [100, 120, 130] }, bundleInfo: { _ in nil })
        XCTAssertEqual(LaunchedBrowser.byAncestor(probe: probe, windows: { $0 == 130 ? 0 : nil })[100],
                       LaunchedBrowser(pid: 130, tool: .playwright, windows: 0))
    }

    func testShowOutcome() {
        let launched = BrowserUse(state: .open, tool: .playwright, lastUsedAt: nil, browserPID: 700, windows: 1)
        XCTAssertEqual(BrowserShowOutcome.decide(use: launched, target: 700, alive: true, windows: 2), .focus(pid: 700))
        XCTAssertEqual(BrowserShowOutcome.decide(use: launched, target: 700, alive: true, windows: 0),
                       .noWindows(pid: 700, canClose: true))
        XCTAssertEqual(BrowserShowOutcome.decide(use: launched, target: 700, alive: false, windows: 0), .closed)
        XCTAssertEqual(BrowserShowOutcome.decide(use: launched, target: nil, alive: false, windows: 0), .closed)
        // The extension drives the user's own Chrome: shown when it has windows, never offered for closing.
        let extensionUse = BrowserUse(state: .recent, tool: .chromeExtension, lastUsedAt: now, browserPID: nil)
        XCTAssertEqual(BrowserShowOutcome.decide(use: extensionUse, target: 300, alive: true, windows: 3), .focus(pid: 300))
        XCTAssertEqual(BrowserShowOutcome.decide(use: extensionUse, target: 300, alive: true, windows: 0),
                       .noWindows(pid: 300, canClose: false))
        XCTAssertEqual(BrowserShowOutcome.decide(use: extensionUse, target: nil, alive: false, windows: 0), .unavailable)
    }

    func testNoWindowWording() {
        let use = BrowserUse(state: .noWindow, tool: .playwright, lastUsedAt: nil, browserPID: 1, windows: 0)
        XCTAssertEqual(use.stateLabel, "No window")
        XCTAssertEqual(use.summary(now: now), "Playwright · Running, no windows")
    }
}
