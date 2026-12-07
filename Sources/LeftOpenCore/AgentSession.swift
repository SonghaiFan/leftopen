import Foundation
import SQLite3

/// A coding agent (Claude Code, Codex, Antigravity, Gemini CLI) whose process holds a port. The
/// agent's own CLI opens it (IDE bridges, MCP callbacks); closing it ends the conversation.
public enum AgentTool: String, CaseIterable, Sendable {
    case claude
    case codex
    case antigravity
    case gemini

    public var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        case .gemini: "Gemini CLI"
        }
    }

    /// The desktop app whose icon stands for the tool when it is installed.
    public var bundleIdentifiers: [String] {
        switch self {
        case .claude: ["com.anthropic.claudefordesktop"]
        case .codex: ["com.openai.codex", "com.openai.chat"]
        case .antigravity: ["com.google.antigravity", "com.google.antigravity-ide"]
        case .gemini: ["com.google.GeminiMacOS"]
        }
    }
}

public struct AgentSession: Sendable, Equatable {
    public let tool: AgentTool
    /// The conversation's name as the tool shows it, when it has one.
    public let name: String?
    public let sessionID: String?
    /// "busy" or "idle" where the tool records it (Claude Code).
    public let status: String?
    /// Set on the one session that holds macOS screen control.
    public var computerUse: ComputerUseHold? = nil
    /// Set while the session drives a browser, or keeps one it launched open.
    public var browserUse: BrowserUse? = nil

    public init(tool: AgentTool, name: String?, sessionID: String?, status: String?) {
        self.tool = tool
        self.name = name
        self.sessionID = sessionID
        self.status = status
    }

    public var isWorking: Bool? {
        switch status?.lowercased() {
        case "busy", "working", "running", "shell": true
        case "idle", "waiting": false
        default: nil
        }
    }

    /// Row title: the conversation's name, else the tool and the folder it runs in.
    public func title(cwd: String?) -> String {
        if let name, !name.isEmpty { return name }
        guard let cwd, cwd != NSHomeDirectory(), cwd != "/" else { return tool.displayName }
        return "\(tool.displayName) · \((cwd as NSString).lastPathComponent)"
    }
}

/// Reads each tool's own session records (never writes them). One detector per scan, so every file
/// and database is read at most once.
public final class AgentSessionDetector: @unchecked Sendable {
    private let home: String
    private let openFiles: (Int32) -> [String]
    private var codexNames: [String: String]?
    private var antigravityTitles: [String: String] = [:]
    private var antigravityLoaded = false
    private lazy var computerUseLock: ComputerUseLock.Lock? = FileManager.default
        .contents(atPath: ComputerUseLock.lockPath(home: home)).flatMap(ComputerUseLock.parse)
    private let findLaunchedBrowsers: () -> [Int32: LaunchedBrowser]
    private lazy var launchedBrowsers: [Int32: LaunchedBrowser] = findLaunchedBrowsers()
    private let scanner: TranscriptScanner
    private let now: () -> Date

    /// `openFiles` lists a process's open file paths (only asked for Codex, whose session id may
    /// live only in the rollout file it writes).
    public init(home: String = NSHomeDirectory(), openFiles: @escaping (Int32) -> [String] = AgentSessionDetector.lsofOpenFiles,
                launchedBrowsers: @escaping () -> [Int32: LaunchedBrowser] = {
                    let counts = BrowserWindows.counts(BrowserWindows.live())
                    return LaunchedBrowser.byAncestor(probe: .live, windows: { counts[$0] ?? 0 })
                },
                scanner: TranscriptScanner = .shared, now: @escaping () -> Date = Date.init) {
        self.home = home
        self.openFiles = openFiles
        self.findLaunchedBrowsers = launchedBrowsers
        self.scanner = scanner
        self.now = now
    }

    public func detect(_ process: ProcessFact) -> AgentSession? {
        guard let tool = Self.tool(for: process, home: home) else { return nil }
        switch tool {
        case .claude: return claudeSession(process)
        case .codex: return codexSession(process)
        case .antigravity: return antigravitySession(process)
        case .gemini: return AgentSession(tool: .gemini, name: nil, sessionID: nil, status: nil)
        }
    }

    // MARK: Which tool

    static func tool(for process: ProcessFact, home: String) -> AgentTool? {
        let exec = process.executablePath ?? ""
        let execName = (exec as NSString).lastPathComponent.lowercased()
        let command = (process.command as NSString).lastPathComponent.lowercased()
        let args = process.arguments ?? ""
        let argv0 = ((args.split(separator: " ", maxSplits: 1).first.map(String.init) ?? "") as NSString)
            .lastPathComponent.lowercased()
        let names = [execName, command, argv0]

        // Claude Code ships as ~/.local/share/claude/versions/<version>, so the binary is named
        // after its version; its session file is the surest sign.
        if names.contains("claude") || exec.contains("/claude/versions/") || exec.hasSuffix("/claude")
            || FileManager.default.fileExists(atPath: "\(home)/.claude/sessions/\(process.pid).json") {
            return .claude
        }
        if names.contains("agy") || names.contains("antigravity-cli") { return .antigravity }
        if names.contains("codex") || args.contains("@openai/codex") || exec.contains("/codex/codex") { return .codex }
        if names.contains("gemini") || args.contains("@google/gemini-cli") { return .gemini }
        return nil
    }

    // MARK: Claude Code

    private func claudeSession(_ process: ProcessFact) -> AgentSession {
        let path = "\(home)/.claude/sessions/\(process.pid).json"
        guard let data = FileManager.default.contents(atPath: path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["pid"] as? Int).map({ Int32($0) == process.pid }) ?? true
        else { return AgentSession(tool: .claude, name: nil, sessionID: nil, status: nil) }
        let name = (json["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var session = AgentSession(tool: .claude, name: name?.isEmpty == false ? name : nil,
                                   sessionID: json["sessionId"] as? String, status: json["status"] as? String)
        guard let id = session.sessionID else { return session }
        // One transcript read serves both, going back only as far as each tool still matters: to the
        // lock for screen control, far enough to date an open browser, else the recent-use window.
        let now = now()
        let launched = launchedBrowsers[process.pid]
        var horizons: [ControlTool: Date] = [:]
        for tool in [ControlTool.chromeExtension, .playwright, .chromeDevTools] {
            horizons[tool] = now.addingTimeInterval(-BrowserUseRules.recentWindow)
        }
        if let launched { horizons[launched.tool.controlTool] = now.addingTimeInterval(-BrowserUseRules.openLookback) }
        let holdsScreen = computerUseLock.map { $0.pid == process.pid && $0.sessionID == id } ?? false
        if holdsScreen, let lock = computerUseLock { horizons[.computerUse] = lock.acquiredAt }
        let transcript = TranscriptScanner.transcriptPath(sessionID: id, home: home)
        let calls = transcript.map { scanner.latestCalls(path: $0, horizons: horizons) } ?? [:]
        if holdsScreen, let lock = computerUseLock {
            session.computerUse = ComputerUseLock.hold(lock: lock, pid: process.pid, sessionID: id,
                isWorking: session.isWorking, lastCall: { _ in calls[.computerUse] }, now: now)
        }
        session.browserUse = BrowserUseRules.use(isWorking: session.isWorking, calls: calls, launched: launched, now: now)
        return session
    }

    // MARK: Codex

    private func codexSession(_ process: ProcessFact) -> AgentSession {
        var id = Self.uuid(in: process.arguments ?? "")
        if id == nil {
            id = openFiles(process.pid)
                .first { $0.contains("/.codex/sessions/") && $0.hasSuffix(".jsonl") }
                .flatMap { Self.uuid(in: ($0 as NSString).lastPathComponent) }
        }
        let name = id.flatMap { loadCodexNames()[$0.lowercased()] }
        return AgentSession(tool: .codex, name: name, sessionID: id, status: nil)
    }

    private func loadCodexNames() -> [String: String] {
        if let codexNames { return codexNames }
        var names: [String: String] = [:]
        if let text = try? String(contentsOfFile: "\(home)/.codex/session_index.jsonl", encoding: .utf8) {
            for line in text.split(separator: "\n") {
                guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let id = json["id"] as? String, let name = json["thread_name"] as? String, !name.isEmpty
                else { continue }
                names[id.lowercased()] = name // later lines are newer renames
            }
        }
        codexNames = names
        return names
    }

    // MARK: Antigravity

    private func antigravitySession(_ process: ProcessFact) -> AgentSession {
        let args = process.arguments ?? ""
        var id: String?
        if let range = args.range(of: "--conversation=") {
            id = String(args[range.upperBound...].prefix { !$0.isWhitespace })
        } else if let range = args.range(of: "--conversation ") {
            id = String(args[range.upperBound...].prefix { !$0.isWhitespace })
        }
        let title = id.flatMap { antigravityTitle($0) }
        return AgentSession(tool: .antigravity, name: title, sessionID: id, status: nil)
    }

    private func antigravityTitle(_ id: String) -> String? {
        if !antigravityLoaded {
            antigravityLoaded = true
            // The CLI (agy) and the desktop app keep separate conversation stores.
            for dir in ["antigravity", "antigravity-cli"] {
                antigravityTitles.merge(Self.readAntigravityTitles(dbPath: "\(home)/.gemini/\(dir)/conversation_summaries.db")) { $1 }
            }
        }
        return antigravityTitles[id.lowercased()]
    }

    static func readAntigravityTitles(dbPath: String) -> [String: String] {
        guard FileManager.default.fileExists(atPath: dbPath) else { return [:] }
        var db: OpaquePointer?
        let uri = "file:\(dbPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? dbPath)?mode=ro"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return [:]
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 200)
        var statement: OpaquePointer?
        let sql = "SELECT conversation_id, title FROM conversation_summaries WHERE title != ''"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [:] }
        defer { sqlite3_finalize(statement) }
        var titles: [String: String] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let idText = sqlite3_column_text(statement, 0), let titleText = sqlite3_column_text(statement, 1) else { continue }
            titles[String(cString: idText).lowercased()] = String(cString: titleText)
        }
        return titles
    }

    // MARK: Helpers

    static func uuid(in text: String) -> String? {
        let pattern = "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        return String(text[range])
    }

    public static func lsofOpenFiles(_ pid: Int32) -> [String] {
        guard let output = try? CommandRunner.output("/usr/sbin/lsof", ["-nP", "-p", String(pid), "-Fn"],
                                                     allowEmptyLsof: true) else { return [] }
        return output.split(separator: "\n").compactMap { $0.hasPrefix("n") ? String($0.dropFirst()) : nil }
    }
}
