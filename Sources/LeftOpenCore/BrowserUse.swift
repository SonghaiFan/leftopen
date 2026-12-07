import Foundation

/// A coding agent driving a web browser through its browser tools.
public struct BrowserUse: Sendable, Equatable {
    public enum State: String, Sendable {
        /// The session is working and used the browser within the last couple of minutes.
        case active
        /// A browser the session launched is still open, with a window, while the session isn't using it.
        case open
        /// A browser the session launched is still running but has no window left to show.
        case noWindow
        /// Used within the last half hour, with no browser of its own left open.
        case recent
    }

    public enum Tool: String, Sendable {
        case chromeExtension
        case playwright
        case chromeDevTools

        public var displayName: String {
            switch self {
            case .chromeExtension: "Chrome (extension)"
            case .playwright: "Playwright"
            case .chromeDevTools: "Chrome DevTools"
            }
        }

        init?(_ tool: ControlTool) {
            switch tool {
            case .chromeExtension: self = .chromeExtension
            case .playwright: self = .playwright
            case .chromeDevTools: self = .chromeDevTools
            case .computerUse: return nil
            }
        }
    }

    public let state: State
    public let tool: Tool
    /// The last browser action found in the transcript; nil for an open browser not used lately.
    public let lastUsedAt: Date?
    /// The browser process the session launched, while it's still running.
    public let browserPID: Int32?
    /// Real windows of the launched browser when last scanned; nil when there is no launched browser.
    public let windows: Int?

    public init(state: State, tool: Tool, lastUsedAt: Date?, browserPID: Int32?, windows: Int? = nil) {
        self.state = state
        self.tool = tool
        self.lastUsedAt = lastUsedAt
        self.browserPID = browserPID
        self.windows = windows
    }
}

public enum BrowserUseRules {
    /// A browser action this recent, while the session is working, counts as active.
    public static let activeWindow: TimeInterval = 120
    /// Without a browser left open, use within this window still shows as recent.
    public static let recentWindow: TimeInterval = 30 * 60
    /// How far back the transcript is read for a session that left a browser open.
    public static let openLookback: TimeInterval = 7 * 86_400

    /// The browser tool calls in `calls` (computer use is ignored), newest first.
    static func browserCalls(_ calls: [ControlTool: Date]) -> [(tool: BrowserUse.Tool, date: Date)] {
        calls.compactMap { key, date in BrowserUse.Tool(key).map { ($0, date) } }.sorted { $0.date > $1.date }
    }

    public static func use(isWorking: Bool?, calls: [ControlTool: Date],
                           launched: LaunchedBrowser?, now: Date) -> BrowserUse? {
        let latest = browserCalls(calls).first
        if let latest, isWorking == true, now.timeIntervalSince(latest.date) <= activeWindow {
            return BrowserUse(state: .active, tool: latest.tool, lastUsedAt: latest.date, browserPID: launched?.pid,
                              windows: launched?.windows)
        }
        if let launched {
            let last = calls[launched.tool.controlTool] ?? latest?.date
            // Unknown window count (no window server) keeps the old behaviour: assume it's open.
            let state: BrowserUse.State = launched.windows == 0 ? .noWindow : .open
            return BrowserUse(state: state, tool: launched.tool, lastUsedAt: last, browserPID: launched.pid,
                              windows: launched.windows)
        }
        if let latest, now.timeIntervalSince(latest.date) <= recentWindow {
            return BrowserUse(state: .recent, tool: latest.tool, lastUsedAt: latest.date, browserPID: nil)
        }
        return nil
    }
}

extension BrowserUse.Tool {
    var controlTool: ControlTool {
        switch self {
        case .chromeExtension: .chromeExtension
        case .playwright: .playwright
        case .chromeDevTools: .chromeDevTools
        }
    }
}

/// A browser an agent's browser tool launched (Playwright, or Chrome DevTools without auto-connect).
/// The agent's browser tools run as child processes of every session from the start, so only a
/// browser below one of them shows the session is holding a browser. The Chrome extension drives the
/// user's own Chrome and leaves no such process.
public struct LaunchedBrowser: Sendable, Equatable {
    public let pid: Int32
    public let tool: BrowserUse.Tool
    /// Its real windows when found; nil when they couldn't be counted.
    public let windows: Int?

    public init(pid: Int32, tool: BrowserUse.Tool, windows: Int? = nil) {
        self.pid = pid
        self.tool = tool
        self.windows = windows
    }

    static let maxSteps = 24
    static let browserNames: Set<String> = [
        "google chrome", "google chrome for testing", "google chrome canary", "google chrome beta",
        "chromium", "chrome", "headless_shell", "chrome-headless-shell", "microsoft edge", "firefox",
    ]

    static func isBrowserMain(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        return browserNames.contains(name) && !path.contains("Helper")
    }

    static func tool(forArguments arguments: [String]) -> BrowserUse.Tool? {
        let joined = arguments.joined(separator: " ").lowercased()
        if joined.contains("playwright") { return .playwright }
        if joined.contains("chrome-devtools-mcp") { return .chromeDevTools }
        return nil
    }

    /// Every launched browser, keyed by each of its ancestors (so a session finds its own by pid).
    /// `windows` gives each browser's real window count (nil when unknown).
    public static func byAncestor(probe: SessionHostProbe,
                                  windows: (Int32) -> Int? = { _ in nil }) -> [Int32: LaunchedBrowser] {
        var result: [Int32: LaunchedBrowser] = [:]
        for pid in probe.allPIDs() {
            guard let path = probe.executablePath(pid), isBrowserMain(path) else { continue }
            var tool: BrowserUse.Tool?
            var ancestors: [Int32] = []
            var current = probe.parent(pid)
            for _ in 0..<maxSteps {
                guard let ancestor = current, ancestor > 1 else { break }
                if tool == nil { tool = Self.tool(forArguments: probe.arguments(ancestor)) }
                if tool != nil { ancestors.append(ancestor) }
                current = probe.parent(ancestor)
            }
            guard let tool else { continue }
            for ancestor in ancestors where result[ancestor] == nil {
                result[ancestor] = LaunchedBrowser(pid: pid, tool: tool, windows: windows(pid))
            }
        }
        return result
    }
}

extension BrowserUse {
    public var stateLabel: String {
        switch state {
        case .active: L("Active", "使用中")
        case .open: L("Open", "已打开")
        case .noWindow: L("No window", "无窗口")
        case .recent: L("Recent", "最近")
        }
    }

    /// The longer wording for tooltips and the session page.
    public var stateDetail: String {
        state == .noWindow ? L("Running, no windows", "运行中，无窗口") : stateLabel
    }

    /// "Playwright · Open · last used 18:05 (2h ago)".
    public func summary(now: Date = Date()) -> String {
        var parts = [tool.displayName, stateDetail]
        if let lastUsedAt {
            let time = lastUsedAt.formatted(date: Calendar.current.isDate(lastUsedAt, inSameDayAs: now) ? .omitted : .abbreviated,
                                            time: .shortened)
            let ago = ComputerUseHold.compactInterval(now.timeIntervalSince(lastUsedAt))
            parts.append(L("last used \(time) (\(ago) ago)", "上次使用 \(time)（\(ago)前）"))
        }
        return parts.joined(separator: " · ")
    }
}
