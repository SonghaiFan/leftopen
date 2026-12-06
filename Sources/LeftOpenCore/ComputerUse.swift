import Foundation

/// A coding agent that holds macOS screen control ("computer use"). Only one session holds it at a
/// time; it keeps holding it while idle until the session ends.
public struct ComputerUseHold: Sendable, Equatable {
    public enum State: String, Sendable {
        /// The session is working and drove the screen within the last couple of minutes.
        case active
        /// The session holds screen control but isn't using it.
        case standby
    }

    public let state: State
    public let acquiredAt: Date
    /// The last screen action, or `acquiredAt` when none is found in the transcript's tail.
    public let lastUsedAt: Date

    public init(state: State, acquiredAt: Date, lastUsedAt: Date) {
        self.state = state
        self.acquiredAt = acquiredAt
        self.lastUsedAt = lastUsedAt
    }
}

/// Reads the agent's computer-use lock and transcript (never writes them).
public enum ComputerUseLock {
    public struct Lock: Sendable, Equatable {
        public let sessionID: String
        public let pid: Int32
        public let acquiredAt: Date
    }

    /// A screen action this recent, while the session is working, counts as active.
    public static let activeWindow: TimeInterval = 120
    /// Only the end of the transcript is read on each scan.
    static let tailBytes = 256 * 1024
    static let toolPrefix = "mcp__computer-use__"

    /// `LEFTOPEN_COMPUTER_USE_LOCK` points at another lock file, for tests and snapshots.
    public static func lockPath(home: String = NSHomeDirectory(),
                                environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let path = environment["LEFTOPEN_COMPUTER_USE_LOCK"], !path.isEmpty { return path }
        return "\(home)/.claude/computer-use.lock"
    }

    public static func parse(_ data: Data) -> Lock? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = json["sessionId"] as? String, !id.isEmpty,
              let pid = (json["pid"] as? NSNumber)?.int32Value, pid > 0,
              let acquired = (json["acquiredAt"] as? NSNumber)?.doubleValue
        else { return nil }
        return Lock(sessionID: id, pid: pid, acquiredAt: Date(timeIntervalSince1970: acquired / 1000))
    }

    /// The latest computer-use tool call in a chunk of JSONL. The first line may be cut off by the
    /// tail read and is skipped when it doesn't parse.
    public static func lastToolUse(inJSONL data: Data) -> Date? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        var latest: Date?
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) where line.contains(toolPrefix) {
            guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let stamp = json["timestamp"] as? String,
                  let date = iso.date(from: stamp) ?? isoPlain.date(from: stamp),
                  let message = json["message"] as? [String: Any],
                  let content = message["content"] as? [[String: Any]],
                  content.contains(where: { ($0["type"] as? String) == "tool_use"
                      && (($0["name"] as? String)?.hasPrefix(toolPrefix) ?? false) })
            else { continue }
            if latest.map({ date > $0 }) ?? true { latest = date }
        }
        return latest
    }

    public static func state(isWorking: Bool?, lastUsedAt: Date, now: Date) -> ComputerUseHold.State {
        isWorking == true && now.timeIntervalSince(lastUsedAt) <= activeWindow ? .active : .standby
    }

    /// The hold for one session, if the lock names this pid and session. The lock is stale when its
    /// pid isn't this session's, so a reused pid or ended session never shows a badge.
    public static func hold(lock: Lock, pid: Int32, sessionID: String?, isWorking: Bool?,
                            transcriptTail: () -> Data?, now: Date = Date()) -> ComputerUseHold? {
        guard lock.pid == pid, let sessionID, sessionID == lock.sessionID else { return nil }
        let last = transcriptTail().flatMap(lastToolUse(inJSONL:)).map { max($0, lock.acquiredAt) } ?? lock.acquiredAt
        return ComputerUseHold(state: state(isWorking: isWorking, lastUsedAt: last, now: now),
                               acquiredAt: lock.acquiredAt, lastUsedAt: last)
    }

    /// The last `tailBytes` of the session's transcript, found under any project folder.
    public static func transcriptTail(sessionID: String, home: String = NSHomeDirectory()) -> Data? {
        guard !sessionID.contains("/") else { return nil }
        let projects = "\(home)/.claude/projects"
        guard let dirs = try? FileManager.default.contentsOfDirectory(atPath: projects) else { return nil }
        for dir in dirs {
            let path = "\(projects)/\(dir)/\(sessionID).jsonl"
            guard let handle = FileHandle(forReadingAtPath: path) else { continue }
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            try? handle.seek(toOffset: size > UInt64(tailBytes) ? size - UInt64(tailBytes) : 0)
            return try? handle.readToEnd()
        }
        return nil
    }
}

extension ComputerUseHold {
    public var stateLabel: String {
        state == .active ? L("Active", "使用中") : L("Standby", "待命")
    }

    /// "Active · since 19:59" or "Standby · last used 20:00 (14h ago)".
    public func summary(now: Date = Date()) -> String {
        let time = { (date: Date) in date.formatted(date: Calendar.current.isDate(date, inSameDayAs: now) ? .omitted : .abbreviated,
                                                    time: .shortened) }
        switch state {
        case .active:
            return L("Active · since \(time(acquiredAt))", "使用中 · 自 \(time(acquiredAt)) 起")
        case .standby:
            let ago = Self.compactInterval(now.timeIntervalSince(lastUsedAt))
            return L("Standby · last used \(time(lastUsedAt)) (\(ago) ago)", "待命 · 上次使用 \(time(lastUsedAt))（\(ago)前）")
        }
    }

    static func compactInterval(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return "<1m" }
        if s < 3600 { return "\(s / 60)m" }
        if s < 86_400 { return "\(s / 3600)h" }
        return "\(s / 86_400)d"
    }
}
