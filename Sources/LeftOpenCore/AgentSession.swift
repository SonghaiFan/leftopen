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
    private var antigravityConversations: [String: AntigravityConversation] = [:]
    private var antigravityLoaded = false
    private lazy var computerUseLock: ComputerUseLock.Lock? = FileManager.default
        .contents(atPath: ComputerUseLock.lockPath(home: home)).flatMap(ComputerUseLock.parse)
    private let findLaunchedBrowsers: () -> [Int32: LaunchedBrowser]
    private lazy var launchedBrowsers: [Int32: LaunchedBrowser] = findLaunchedBrowsers()
    private let scanner: TranscriptScanner
    private let now: () -> Date

    /// `openFiles` lists a process's open file paths (only asked for Codex and Antigravity, whose
    /// conversation may be named only by the files it has open).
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

    private struct AntigravityConversation {
        var title: String
        var parentID: String
    }

    private func antigravitySession(_ process: ProcessFact) -> AgentSession {
        let args = process.arguments ?? ""
        var id: String?
        if let range = args.range(of: "--conversation=") {
            id = String(args[range.upperBound...].prefix { !$0.isWhitespace })
        } else if let range = args.range(of: "--conversation ") {
            id = String(args[range.upperBound...].prefix { !$0.isWhitespace })
        }
        // A plain `agy` (new or picked from its list) names no conversation, but keeps that
        // conversation's files open.
        if id == nil { id = antigravityConversation(openFiles: openFiles(process.pid)) }
        let title = id.flatMap { loadAntigravityConversations()[$0.lowercased()]?.title }
        return AgentSession(tool: .antigravity, name: title?.isEmpty == false ? title : nil, sessionID: id, status: nil)
    }

    /// The conversation an `agy` process is in, from the files it holds open: its conversation
    /// database first, else its working folders. Subagents keep their own folders open too, so
    /// those resolve to the conversation that started them.
    func antigravityConversation(openFiles: [String]) -> String? {
        let conversations = loadAntigravityConversations()
        func root(_ id: String) -> String {
            var id = id.lowercased()
            for _ in 0..<8 {
                guard let parent = conversations[id]?.parentID.lowercased(), !parent.isEmpty else { break }
                id = parent
            }
            return id
        }
        var fromDatabase: [String] = []
        var fromFolders: [String] = []
        for path in openFiles where path.contains("/.gemini/antigravity") {
            let parts = path.split(separator: "/").map(String.init)
            guard let index = parts.lastIndex(where: { $0 == "conversations" || $0 == "brain" }),
                  index + 1 < parts.count, let id = Self.uuid(in: parts[index + 1]) else { continue }
            if parts[index] == "conversations" { fromDatabase.append(root(id)) } else { fromFolders.append(root(id)) }
        }
        let candidates = fromDatabase.isEmpty ? fromFolders : fromDatabase
        return candidates.first { conversations[$0]?.title.isEmpty == false } ?? candidates.first
    }

    private func loadAntigravityConversations() -> [String: AntigravityConversation] {
        if !antigravityLoaded {
            antigravityLoaded = true
            // The CLI (agy) and the desktop app keep separate conversation stores.
            for dir in ["antigravity", "antigravity-cli"] {
                antigravityConversations.merge(Self.readAntigravityConversations(
                    dbPath: "\(home)/.gemini/\(dir)/conversation_summaries.db")) { $1 }
            }
        }
        return antigravityConversations
    }

    private static func readAntigravityConversations(dbPath: String) -> [String: AntigravityConversation] {
        guard FileManager.default.fileExists(atPath: dbPath) else { return [:] }
        // The store is in WAL mode. A read-only reader can't create the -shm file, so once agy has
        // closed it (and removed it) a plain read-only open fails; with no WAL left to replay,
        // reading the file as immutable is exact.
        return readAntigravityConversations(dbPath: dbPath, options: "mode=ro")
            ?? readAntigravityConversations(dbPath: dbPath, options: "immutable=1") ?? [:]
    }

    private static func readAntigravityConversations(dbPath: String, options: String) -> [String: AntigravityConversation]? {
        var db: OpaquePointer?
        let uri = "file:\(dbPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? dbPath)?\(options)"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 200)
        var statement: OpaquePointer?
        // Older stores have no parent column.
        var hasParent = true
        if sqlite3_prepare_v2(db, "SELECT conversation_id, title, parent_conversation_id FROM conversation_summaries",
                              -1, &statement, nil) != SQLITE_OK {
            sqlite3_finalize(statement)
            statement = nil
            hasParent = false
            guard sqlite3_prepare_v2(db, "SELECT conversation_id, title FROM conversation_summaries",
                                     -1, &statement, nil) == SQLITE_OK else { return nil }
        }
        defer { sqlite3_finalize(statement) }
        var conversations: [String: AntigravityConversation] = [:]
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { return nil }
            guard let idText = sqlite3_column_text(statement, 0) else { continue }
            let title = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
            let parent = hasParent ? sqlite3_column_text(statement, 2).map { String(cString: $0) } ?? "" : ""
            conversations[String(cString: idText).lowercased()] = AntigravityConversation(title: title, parentID: parent)
        }
        return conversations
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
