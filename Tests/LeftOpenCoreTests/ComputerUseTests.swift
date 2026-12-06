import XCTest
@testable import LeftOpenCore

final class ComputerUseTests: XCTestCase {
    private let acquired = Date(timeIntervalSince1970: 1_796_468_395.356)
    private var lock: ComputerUseLock.Lock {
        ComputerUseLock.Lock(sessionID: "s-1", pid: 36008, acquiredAt: acquired)
    }

    private func line(_ stamp: String, tool: String) -> String {
        #"{"type":"assistant","timestamp":"\#(stamp)","message":{"role":"assistant","content":[{"type":"tool_use","id":"t","name":"\#(tool)","input":{}}]}}"#
    }

    func testParsesLock() {
        let data = Data(#"{"sessionId":"s-1","pid":36008,"acquiredAt":1796468395356}"#.utf8)
        XCTAssertEqual(ComputerUseLock.parse(data), lock)
        XCTAssertNil(ComputerUseLock.parse(Data(#"{"pid":1,"acquiredAt":1}"#.utf8)))
        XCTAssertNil(ComputerUseLock.parse(Data("not json".utf8)))
    }

    func testLockPathOverride() {
        XCTAssertEqual(ComputerUseLock.lockPath(home: "/h", environment: [:]), "/h/.claude/computer-use.lock")
        XCTAssertEqual(ComputerUseLock.lockPath(home: "/h", environment: ["LEFTOPEN_COMPUTER_USE_LOCK": "/tmp/x.lock"]), "/tmp/x.lock")
    }

    func testFindsLatestScreenActionAndSkipsCutLine() {
        let jsonl = [
            #"ial":"cut off by the tail read","name":"mcp__computer-use__screenshot"}"#,
            line("2026-12-05T10:59:00.000Z", tool: "mcp__computer-use__screenshot"),
            line("2026-12-05T11:00:14.524Z", tool: "mcp__computer-use__computer_batch"),
            line("2026-12-05T11:05:00.000Z", tool: "Bash"),
            #"{"type":"user","timestamp":"2026-12-05T11:06:00.000Z","message":{"content":"mentions mcp__computer-use__ in text"}}"#,
        ].joined(separator: "\n")
        let last = ComputerUseLock.lastToolUse(inJSONL: Data(jsonl.utf8))
        XCTAssertEqual(last.map { $0.timeIntervalSince1970 } ?? 0, 1_796_468_414.524, accuracy: 0.01)
        XCTAssertNil(ComputerUseLock.lastToolUse(inJSONL: Data(line("2026-12-05T11:00:00Z", tool: "Read").utf8)))
    }

    func testActiveOnlyWhenWorkingAndRecent() {
        let used = acquired.addingTimeInterval(30)
        XCTAssertEqual(ComputerUseLock.state(isWorking: true, lastUsedAt: used, now: used.addingTimeInterval(60)), .active)
        XCTAssertEqual(ComputerUseLock.state(isWorking: true, lastUsedAt: used, now: used.addingTimeInterval(600)), .standby)
        XCTAssertEqual(ComputerUseLock.state(isWorking: false, lastUsedAt: used, now: used.addingTimeInterval(10)), .standby)
        XCTAssertEqual(ComputerUseLock.state(isWorking: nil, lastUsedAt: used, now: used), .standby)
    }

    func testHoldNeedsMatchingPidAndSession() {
        let tail = { Data(self.line("2026-12-05T11:00:14.524Z", tool: "mcp__computer-use__key").utf8) }
        let now = acquired.addingTimeInterval(14 * 3600)
        let hold = ComputerUseLock.hold(lock: lock, pid: 36008, sessionID: "s-1", isWorking: false, transcriptTail: tail, now: now)
        XCTAssertEqual(hold?.state, .standby)
        XCTAssertEqual(hold?.lastUsedAt.timeIntervalSince1970 ?? 0, 1_796_468_414.524, accuracy: 0.01)
        // A reused pid or another session in the same process: stale lock, no badge.
        XCTAssertNil(ComputerUseLock.hold(lock: lock, pid: 1, sessionID: "s-1", isWorking: true, transcriptTail: tail, now: now))
        XCTAssertNil(ComputerUseLock.hold(lock: lock, pid: 36008, sessionID: "s-2", isWorking: true, transcriptTail: tail, now: now))
        // No screen action in the tail: fall back to when the lock was taken.
        let fresh = ComputerUseLock.hold(lock: lock, pid: 36008, sessionID: "s-1", isWorking: true,
                                         transcriptTail: { nil }, now: acquired.addingTimeInterval(30))
        XCTAssertEqual(fresh, ComputerUseHold(state: .active, acquiredAt: acquired, lastUsedAt: acquired))
    }

    func testTranscriptTailReadsOnlyTheEnd() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: home) }
        let dir = "\(home)/.claude/projects/-Users-x-site"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let filler = String(repeating: "x", count: ComputerUseLock.tailBytes) + "\n"
        try (filler + line("2026-12-05T11:00:14.524Z", tool: "mcp__computer-use__key") + "\n")
            .write(toFile: "\(dir)/s-1.jsonl", atomically: true, encoding: .utf8)
        let tail = try XCTUnwrap(ComputerUseLock.transcriptTail(sessionID: "s-1", home: home))
        XCTAssertEqual(tail.count, ComputerUseLock.tailBytes)
        XCTAssertNotNil(ComputerUseLock.lastToolUse(inJSONL: tail))
        XCTAssertNil(ComputerUseLock.transcriptTail(sessionID: "missing", home: home))
    }

    func testSummaryWording() {
        let used = Date(timeIntervalSince1970: 1_796_468_414)
        let standby = ComputerUseHold(state: .standby, acquiredAt: acquired, lastUsedAt: used)
        XCTAssertTrue(standby.summary(now: used.addingTimeInterval(14 * 3600 + 120)).hasSuffix("(14h ago)"))
        XCTAssertEqual(ComputerUseHold.compactInterval(30), "<1m")
        XCTAssertEqual(ComputerUseHold.compactInterval(3 * 86_400), "3d")
    }
}
