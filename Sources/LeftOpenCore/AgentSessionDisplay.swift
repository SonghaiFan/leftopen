import Foundation

/// Wording shared by the app and the CLI, so both describe a session the same way.
extension AgentSession {
    /// "Claude Code 2.1.337" when the executable is named after its version, else the tool's name.
    public func toolDescription(command: String) -> String {
        let isVersion = !command.isEmpty && command.contains(".") && command.allSatisfy { $0.isNumber || $0 == "." }
        return isVersion ? "\(tool.displayName) \(command)" : tool.displayName
    }

    /// "Working" or "Idle"; an unrecognised status is shown as written.
    public var statusLabel: String? {
        switch isWorking {
        case true?: L("Working", "工作中")
        case false?: L("Idle", "空闲")
        case nil: status
        }
    }

    /// "Computer use: Standby · Browser: Open (Playwright)", or nil when neither is in use.
    public var usingSummary: String? {
        var parts: [String] = []
        if let hold = computerUse { parts.append(L("Computer use: \(hold.stateLabel)", "电脑操控：\(hold.stateLabel)")) }
        if let use = browserUse {
            parts.append(L("Browser: \(use.stateLabel) (\(use.tool.displayName))", "浏览器：\(use.stateLabel)（\(use.tool.displayName)）"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Whether showing the browser can do anything: a launched browser, or the user's Chrome for the extension.
    public var canShowBrowser: Bool {
        guard let use = browserUse else { return false }
        return use.browserPID != nil || use.tool == .chromeExtension
    }
}

/// Which AI sessions a listing keeps.
public struct AgentSessionFilter: Equatable, Sendable {
    public var aiOnly = false
    public var computerUse = false
    public var browser = false

    public init(aiOnly: Bool = false, computerUse: Bool = false, browser: Bool = false) {
        self.aiOnly = aiOnly
        self.computerUse = computerUse
        self.browser = browser
    }

    /// `--ai`, `--computer-use`, `--browser`.
    public init(arguments: [String]) {
        self.init(aiOnly: arguments.contains("--ai"), computerUse: arguments.contains("--computer-use"),
                  browser: arguments.contains("--browser"))
    }

    public var isActive: Bool { aiOnly || computerUse || browser }

    /// With `--computer-use` and `--browser` together, a session using either is kept.
    public func keeps(_ activity: Activity) -> Bool {
        guard isActive else { return true }
        guard let session = activity.agentSession else { return false }
        guard computerUse || browser else { return true }
        return (computerUse && session.computerUse != nil) || (browser && session.browserUse != nil)
    }

    public func apply(_ activities: [Activity]) -> [Activity] { activities.filter(keeps) }
}

/// The CLI commands that make sense for an AI session right now, in the order the app shows them.
public enum AgentSessionCommands {
    public static func list(for activity: Activity) -> [String] {
        guard let session = activity.agentSession else { return [] }
        let port = activity.listener.port
        var commands = ["leftopen focus \(port)"]
        if session.canShowBrowser { commands.append("leftopen show-browser \(port)") }
        if session.browserUse?.browserPID != nil { commands.append("leftopen close-browser \(port)") }
        if session.computerUse != nil { commands.append("leftopen release-computer-use \(port)") }
        commands.append("leftopen close \(port)")
        return commands
    }
}

extension SessionPane {
    /// "Rex block block:01…", "herdr pane w7:pX", "tmux pane %3", "tab on ttys004".
    public var planDescription: String {
        switch self {
        case let .rex(block, _, _): L("Rex block \(block)", "Rex 区块 \(block)")
        case let .herdr(pane, _, _): L("herdr pane \(pane)", "herdr 窗格 \(pane)")
        case let .tmux(pane, _, _): L("tmux pane \(pane)", "tmux 窗格 \(pane)")
        case let .tab(tty): L("tab on \(tty)", "\(tty) 上的标签页")
        }
    }

    /// What a selection is called: a Terminal or iTerm2 tab, otherwise a pane.
    public var noun: String {
        if case .tab = self { return L("tab", "标签页") }
        return L("pane", "窗格")
    }
}
