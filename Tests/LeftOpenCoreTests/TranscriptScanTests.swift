import XCTest
@testable import LeftOpenCore

final class TranscriptScanTests: XCTestCase {
    private var dir: String!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: dir)
    }

    private func call(_ stamp: String, _ tool: String) -> String {
        #"{"type":"assistant","timestamp":"\#(stamp)","message":{"role":"assistant","content":[{"type":"tool_use","id":"t","name":"\#(tool)","input":{}}]}}"#
    }

    /// A tool result carrying a screenshot: one very long line.
    private func screenshot(_ stamp: String, bytes: Int) -> String {
        #"{"type":"user","timestamp":"\#(stamp)","message":{"content":[{"type":"tool_result","content":[{"type":"image","source":{"data":""#
            + String(repeating: "A", count: bytes) + #""}}]}]}}"#
    }

    private func date(_ stamp: String) -> Date { TranscriptScanner.parseDate(stamp)! }
    private let everything = Dictionary(uniqueKeysWithValues: ControlTool.allCases.map { ($0, Date.distantPast) })

    func testClassifiesToolNames() {
        XCTAssertEqual(ControlTool.classify(toolName: "mcp__computer-use__computer_batch"), .computerUse)
        XCTAssertEqual(ControlTool.classify(toolName: "mcp__claude-in-chrome__navigate"), .chromeExtension)
        XCTAssertEqual(ControlTool.classify(toolName: "mcp__playwright__browser_click"), .playwright)
        XCTAssertEqual(ControlTool.classify(toolName: "mcp__plugin_web_playwright__browser_click"), .playwright)
        XCTAssertEqual(ControlTool.classify(toolName: "mcp__chrome-devtools__take_screenshot"), .chromeDevTools)
        XCTAssertNil(ControlTool.classify(toolName: "Bash"))
        XCTAssertNil(ControlTool.classify(toolName: "mcp__github__get_me"))
    }

    func testFindsCallsBehindScreenshotsAcrossChunks() throws {
        let path = "\(dir!)/s.jsonl"
        let lines = [
            call("2026-12-06T08:00:00.000Z", "mcp__playwright__browser_navigate"),
            call("2026-12-06T09:05:26.102Z", "mcp__computer-use__screenshot"),
            screenshot("2026-12-06T09:05:27.000Z", bytes: 300_000),   // spans several 64 KB chunks
            #"{"type":"user","timestamp":"2026-12-06T09:06:00.000Z","message":{"content":"mentions mcp__computer-use__ in text"}}"#,
            call("2026-12-06T09:07:00.000Z", "Bash"),
            screenshot("2026-12-06T09:08:00.000Z", bytes: 200_000),
        ]
        try (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        let handle = try XCTUnwrap(FileHandle(forReadingAtPath: path))
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        let scan = TranscriptScanner.scanBackward(handle, end: size, horizons: everything, chunk: 64 << 10)
        XCTAssertEqual(scan.latest[.computerUse], date("2026-12-06T09:05:26.102Z"))
        XCTAssertEqual(scan.latest[.playwright], date("2026-12-06T08:00:00.000Z"))
        XCTAssertNil(scan.latest[.chromeExtension])
        XCTAssertEqual(scan.completeEnd, size)
    }

    func testSkipsLinesLongerThanTheLimit() throws {
        let path = "\(dir!)/long.jsonl"
        let long = screenshot("2026-12-06T09:00:00.000Z", bytes: TranscriptScanner.maxLineBytes + 10)
        try ([call("2026-12-06T08:59:00.000Z", "mcp__chrome-devtools__click"), long, ""].joined(separator: "\n"))
            .write(toFile: path, atomically: true, encoding: .utf8)
        let handle = try XCTUnwrap(FileHandle(forReadingAtPath: path))
        defer { try? handle.close() }
        let scan = TranscriptScanner.scanBackward(handle, end: try handle.seekToEnd(), horizons: everything, chunk: 1 << 20)
        XCTAssertEqual(scan.latest[.chromeDevTools], date("2026-12-06T08:59:00.000Z"))
    }

    func testStopsAtTheHorizon() throws {
        let path = "\(dir!)/h.jsonl"
        try ([call("2026-12-01T00:00:00.000Z", "mcp__playwright__browser_click"),
              call("2026-12-06T09:00:00.000Z", "Bash"), ""].joined(separator: "\n"))
            .write(toFile: path, atomically: true, encoding: .utf8)
        let handle = try XCTUnwrap(FileHandle(forReadingAtPath: path))
        defer { try? handle.close() }
        let horizon = date("2026-12-06T08:30:00.000Z")
        let scan = TranscriptScanner.scanBackward(handle, end: try handle.seekToEnd(),
                                                  horizons: [.playwright: horizon, .computerUse: horizon])
        XCTAssertNil(scan.latest[.playwright], "older than the horizon")
        XCTAssertEqual(scan.covered[.playwright], horizon)
    }

    func testStopsOnceEachToolIsFoundOrPastItsHorizon() throws {
        // Newest first: a screen action right away, then a long run back to an old browser call.
        let path = "\(dir!)/stop.jsonl"
        try ([call("2026-12-01T00:00:00.000Z", "mcp__playwright__browser_click"),
              call("2026-12-06T09:00:00.000Z", "Bash"),
              call("2026-12-06T09:05:00.000Z", "mcp__computer-use__key"), ""].joined(separator: "\n"))
            .write(toFile: path, atomically: true, encoding: .utf8)
        let handle = try XCTUnwrap(FileHandle(forReadingAtPath: path))
        defer { try? handle.close() }
        let scan = TranscriptScanner.scanBackward(handle, end: try handle.seekToEnd(),
            horizons: [.computerUse: .distantPast, .playwright: date("2026-12-06T08:30:00.000Z")])
        XCTAssertEqual(scan.latest[.computerUse], date("2026-12-06T09:05:00.000Z"))
        XCTAssertNil(scan.latest[.playwright], "the scan stopped before reaching it")

        // Asking again for older browser use than the cache covers reads the file again.
        let scanner = TranscriptScanner()
        _ = scanner.latestCalls(path: path, horizons: [.playwright: date("2026-12-06T08:30:00.000Z")])
        XCTAssertEqual(scanner.latestCalls(path: path, horizons: [.playwright: .distantPast])[.playwright],
                       date("2026-12-01T00:00:00.000Z"))
    }

    func testCachedScanReadsOnlyAppendedLines() throws {
        let path = "\(dir!)/grow.jsonl"
        try (call("2026-12-06T09:00:00.000Z", "mcp__playwright__browser_click") + "\n")
            .write(toFile: path, atomically: true, encoding: .utf8)
        let scanner = TranscriptScanner()
        XCTAssertEqual(scanner.latestCalls(path: path, horizons: everything)[.playwright], date("2026-12-06T09:00:00.000Z"))

        let handle = try XCTUnwrap(FileHandle(forWritingAtPath: path))
        try handle.seekToEnd()
        // A partial line (still being written) is left for the next scan.
        let next = call("2026-12-06T09:10:00.000Z", "mcp__claude-in-chrome__navigate")
        handle.write(Data(next.prefix(40).utf8))
        let partial = scanner.latestCalls(path: path, horizons: everything)
        XCTAssertNil(partial[.chromeExtension])
        handle.write(Data((next.dropFirst(40) + "\n" + screenshot("2026-12-06T09:10:01.000Z", bytes: 100) + "\n").utf8))
        try handle.close()
        let calls = scanner.latestCalls(path: path, horizons: everything)
        XCTAssertEqual(calls[.chromeExtension], date("2026-12-06T09:10:00.000Z"))
        XCTAssertEqual(calls[.playwright], date("2026-12-06T09:00:00.000Z"))
    }

    func testFindsTranscriptUnderAnyProject() throws {
        try FileManager.default.createDirectory(atPath: "\(dir!)/.claude/projects/-Users-x-site", withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: "\(dir!)/.claude/projects/-Users-x-site/s-1.jsonl", contents: Data())
        XCTAssertEqual(TranscriptScanner.transcriptPath(sessionID: "s-1", home: dir),
                       "\(dir!)/.claude/projects/-Users-x-site/s-1.jsonl")
        XCTAssertNil(TranscriptScanner.transcriptPath(sessionID: "missing", home: dir))
        XCTAssertNil(TranscriptScanner.transcriptPath(sessionID: "../x", home: dir))
    }
}
