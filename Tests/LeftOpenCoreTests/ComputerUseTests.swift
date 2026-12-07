import XCTest
@testable import LeftOpenCore

final class ComputerUseTests: XCTestCase {
    private let acquired = Date(timeIntervalSince1970: 1_796_468_395.356)
    private var lock: ComputerUseLock.Lock {
        ComputerUseLock.Lock(sessionID: "s-1", pid: 36008, acquiredAt: acquired)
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

    func testActiveOnlyWhenWorkingAndRecent() {
        let used = acquired.addingTimeInterval(30)
        XCTAssertEqual(ComputerUseLock.state(isWorking: true, lastUsedAt: used, now: used.addingTimeInterval(60)), .active)
        XCTAssertEqual(ComputerUseLock.state(isWorking: true, lastUsedAt: used, now: used.addingTimeInterval(600)), .standby)
        XCTAssertEqual(ComputerUseLock.state(isWorking: false, lastUsedAt: used, now: used.addingTimeInterval(10)), .standby)
        XCTAssertEqual(ComputerUseLock.state(isWorking: nil, lastUsedAt: used, now: used), .standby)
    }

    func testHoldNeedsMatchingPidAndSession() {
        let used = Date(timeIntervalSince1970: 1_796_468_414.524)
        var askedFrom: Date?
        let tail: (Date) -> Date? = { askedFrom = $0; return used }
        let now = acquired.addingTimeInterval(14 * 3600)
        let hold = ComputerUseLock.hold(lock: lock, pid: 36008, sessionID: "s-1", isWorking: false, lastCall: tail, now: now)
        XCTAssertEqual(hold?.state, .standby)
        XCTAssertEqual(hold?.lastUsedAt, used)
        XCTAssertEqual(askedFrom, acquired, "only calls since the lock was taken matter")
        // A reused pid or another session in the same process: stale lock, no badge.
        XCTAssertNil(ComputerUseLock.hold(lock: lock, pid: 1, sessionID: "s-1", isWorking: true, lastCall: tail, now: now))
        XCTAssertNil(ComputerUseLock.hold(lock: lock, pid: 36008, sessionID: "s-2", isWorking: true, lastCall: tail, now: now))
        // No screen action in the transcript: fall back to when the lock was taken.
        let fresh = ComputerUseLock.hold(lock: lock, pid: 36008, sessionID: "s-1", isWorking: true,
                                         lastCall: { _ in nil }, now: acquired.addingTimeInterval(30))
        XCTAssertEqual(fresh, ComputerUseHold(state: .active, acquiredAt: acquired, lastUsedAt: acquired))
    }

    func testSummaryWording() {
        let used = Date(timeIntervalSince1970: 1_796_468_414)
        let standby = ComputerUseHold(state: .standby, acquiredAt: acquired, lastUsedAt: used)
        XCTAssertTrue(standby.summary(now: used.addingTimeInterval(14 * 3600 + 120)).hasSuffix("(14h ago)"))
        XCTAssertEqual(ComputerUseHold.compactInterval(30), "<1m")
        XCTAssertEqual(ComputerUseHold.compactInterval(3 * 86_400), "3d")
    }
}
