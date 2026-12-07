import Foundation

/// Agent tools that drive the screen or a browser, told apart by their MCP server name.
public enum ControlTool: String, CaseIterable, Sendable {
    case computerUse
    case chromeExtension
    case playwright
    case chromeDevTools

    /// `mcp__<server>__<tool>`; plugin servers carry a prefix, so the server is matched loosely.
    public static func classify(toolName: String) -> ControlTool? {
        guard toolName.hasPrefix("mcp__") else { return nil }
        let rest = toolName.dropFirst("mcp__".count)
        guard let end = rest.range(of: "__") else { return nil }
        let server = rest[..<end.lowerBound].lowercased()
        if server.contains("computer-use") { return .computerUse }
        if server.contains("in-chrome") { return .chromeExtension }
        if server.contains("playwright") { return .playwright }
        if server.contains("chrome-devtools") { return .chromeDevTools }
        return nil
    }
}

/// The latest call of each control tool in a session transcript (JSONL, append-only).
///
/// Transcripts of sessions that drive the screen or a browser are mostly base64 screenshots, so the
/// last call can sit megabytes from the end. The file is read backwards in chunks until each asked-for
/// tool is found or its horizon (the oldest call that still matters) is passed, or `maxBytes` have
/// been read. Results are cached per file, and when the file only grew, just the appended lines are read.
public final class TranscriptScanner: @unchecked Sendable {
    public static let shared = TranscriptScanner()

    static let chunkBytes = 1 << 20
    static let maxBytes: UInt64 = 32 << 20
    /// Longer lines are tool results (screenshots), never a tool call, and are skipped unread.
    static let maxLineBytes = 4 << 20
    /// Timestamps are only read from lines this short; long lines are skipped for the horizon check.
    static let maxStampLineBytes = 64 << 10

    private struct Entry {
        var inode: UInt64
        var size: UInt64
        /// Offset just past the last complete line read.
        var completeEnd: UInt64
        var latest: [ControlTool: Date]
        /// Per tool, the latest call at or after this date is known (`distantPast` once found, or
        /// when the whole file or `maxBytes` was read).
        var covered: [ControlTool: Date]
    }

    private let lock = NSLock()
    private var cache: [String: Entry] = [:]

    public init() {}

    /// The latest call of each tool at or after its horizon (older calls may be included but aren't guaranteed).
    public func latestCalls(path: String, horizons: [ControlTool: Date]) -> [ControlTool: Date] {
        guard !horizons.isEmpty else { return [:] }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = (attributes[.size] as? NSNumber)?.uint64Value,
              let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
              let handle = FileHandle(forReadingAtPath: path)
        else { return [:] }
        defer { try? handle.close() }

        lock.lock()
        let cached = cache[path]
        lock.unlock()

        var entry: Entry
        if var cached, cached.inode == inode, size >= cached.size,
           horizons.allSatisfy({ tool, horizon in cached.covered[tool].map { $0 <= horizon } ?? false }) {
            if size > cached.size {
                let appended = Self.scanForward(handle, from: cached.completeEnd, to: size)
                cached.latest.merge(appended.latest) { max($0, $1) }
                cached.completeEnd = appended.completeEnd
                cached.size = size
            }
            entry = cached
        } else {
            let scan = Self.scanBackward(handle, end: size, horizons: horizons)
            entry = Entry(inode: inode, size: size, completeEnd: scan.completeEnd,
                          latest: scan.latest, covered: scan.covered)
        }
        lock.lock()
        cache[path] = entry
        lock.unlock()
        return entry.latest
    }

    // MARK: Reading

    struct Scan {
        var latest: [ControlTool: Date] = [:]
        var completeEnd: UInt64 = 0
        var covered: [ControlTool: Date] = [:]
    }

    static func scanBackward(_ handle: FileHandle, end: UInt64, horizons: [ControlTool: Date],
                             chunk: Int = chunkBytes, limit: UInt64 = maxBytes) -> Scan {
        var scan = Scan()
        var open = horizons               // tools still looked for, with how far back they matter
        defer {
            // Whatever is still open was read to the start of the file or to the byte limit.
            for tool in open.keys { scan.covered[tool] = .distantPast }
        }
        var pos = end
        var carry = Data()           // the start of a line whose end was read in an earlier chunk
        var skipping = false         // inside a line longer than maxLineBytes
        var sawEnd = false

        while pos > 0, end - pos < limit {
            let start = pos > UInt64(chunk) ? pos - UInt64(chunk) : 0
            guard (try? handle.seek(toOffset: start)) != nil,
                  let data = try? handle.read(upToCount: Int(pos - start)), !data.isEmpty else { break }
            pos = start

            if !sawEnd {
                sawEnd = true
                // A trailing line without "\n" may still be being written: leave it for the next scan.
                if let last = data.lastIndex(of: 0x0A) {
                    scan.completeEnd = start + UInt64(last - data.startIndex) + 1
                }
            }

            var block = data
            if skipping {
                // The bytes after this chunk's last newline belong to the long line being skipped.
                guard let last = block.lastIndex(of: 0x0A) else { continue }
                block = block[block.startIndex...last]
                skipping = false
            } else {
                block.append(carry)
            }
            carry = Data()

            var lines = block.split(separator: 0x0A, omittingEmptySubsequences: false)
            if start > 0, let first = lines.first {
                // The first piece may begin mid-line: finish it with the next (earlier) chunk.
                carry = Data(first)
                lines.removeFirst()
                if carry.count > maxLineBytes {
                    carry = Data()
                    skipping = true
                }
            }
            for line in lines.reversed() where !line.isEmpty {
                if line.count <= maxStampLineBytes, let stamp = timestamp(in: line) {
                    for (tool, horizon) in open where stamp < horizon {
                        scan.covered[tool] = horizon
                        open[tool] = nil
                    }
                }
                if let (tool, date) = call(in: line), open.removeValue(forKey: tool) != nil {
                    scan.latest[tool] = date
                    scan.covered[tool] = .distantPast
                }
                if open.isEmpty { return scan }
            }
        }
        return scan
    }

    static func scanForward(_ handle: FileHandle, from: UInt64, to end: UInt64, chunk: Int = chunkBytes) -> Scan {
        var scan = Scan(completeEnd: from)
        var pos = from
        var carry = Data()
        var skipping = false
        while pos < end {
            guard (try? handle.seek(toOffset: pos)) != nil,
                  let data = try? handle.read(upToCount: Int(min(UInt64(chunk), end - pos))), !data.isEmpty else { break }
            let chunkStart = pos
            pos += UInt64(data.count)
            guard let lastNewline = data.lastIndex(of: 0x0A) else {
                if !skipping { carry.append(data) }
                if carry.count > maxLineBytes { carry = Data(); skipping = true }
                continue
            }
            var block = data[data.startIndex...lastNewline]
            if skipping, let first = block.firstIndex(of: 0x0A) {
                block = block[block.index(after: first)...]
                skipping = false
            } else {
                carry.append(block)
                block = carry[...]
            }
            for line in block.split(separator: 0x0A) {
                if let (tool, date) = call(in: line), scan.latest[tool].map({ date > $0 }) ?? true {
                    scan.latest[tool] = date
                }
            }
            carry = Data(data[data.index(after: lastNewline)...])
            scan.completeEnd = chunkStart + UInt64(lastNewline - data.startIndex) + 1
        }
        return scan
    }

    // MARK: Lines

    private static let stampKey = Data(#""timestamp":""#.utf8)
    private static let toolUseKey = Data(#""tool_use""#.utf8)
    private static let mcpKey = Data("mcp__".utf8)

    static func timestamp(in line: Data) -> Date? {
        guard let key = line.range(of: stampKey) else { return nil }
        let rest = line[key.upperBound...]
        guard let close = rest.firstIndex(of: 0x22),
              let text = String(data: rest[..<close], encoding: .utf8) else { return nil }
        return parseDate(text)
    }

    /// A control-tool call on this line, with the line's timestamp.
    static func call(in line: Data) -> (ControlTool, Date)? {
        guard line.count <= maxLineBytes, line.range(of: toolUseKey) != nil, line.range(of: mcpKey) != nil,
              let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let stamp = (json["timestamp"] as? String).flatMap(parseDate),
              let message = json["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]]
        else { return nil }
        for block in content where (block["type"] as? String) == "tool_use" {
            if let tool = (block["name"] as? String).flatMap(ControlTool.classify(toolName:)) {
                return (tool, stamp)
            }
        }
        return nil
    }

    static func parseDate(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    /// The session's transcript, found under any project folder.
    public static func transcriptPath(sessionID: String, home: String = NSHomeDirectory()) -> String? {
        guard !sessionID.isEmpty, !sessionID.contains("/") else { return nil }
        let projects = "\(home)/.claude/projects"
        guard let dirs = try? FileManager.default.contentsOfDirectory(atPath: projects) else { return nil }
        for dir in dirs {
            let path = "\(projects)/\(dir)/\(sessionID).jsonl"
            if FileManager.default.fileExists(atPath: path) { return path }
        }
        return nil
    }
}
