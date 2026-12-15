import BatteryCore
import Foundation
import Synchronization
import XCTest
@testable import MacUnplugged

private struct NoProcesses: ProcessReading {
    func read(names: [Int32: String]) -> [ProcessCounter] {
        XCTFail("Connected, unknown and absent battery states must not collect processes")
        return []
    }
}

private final class Replay: BatteryReading {
    private let readings: Mutex<[BatteryReadingValue?]>
    private let ticks = Mutex(0)
    private let beforeRead: @Sendable () -> Void

    init(_ readings: [BatteryReadingValue?], beforeRead: @escaping @Sendable () -> Void = {}) {
        self.readings = Mutex(readings)
        self.beforeRead = beforeRead
    }

    func read() -> BatteryReadingValue? {
        beforeRead()
        return readings.withLock {
            guard !$0.isEmpty else { XCTFail("Unexpected extra capture"); return nil }
            return $0.removeFirst()
        }
    }

    func readHealth() -> Double? { nil }

    func tick() -> CaptureTime {
        let seconds = ticks.withLock { value in value += 30; return Double(value) }
        return CaptureTime(date: Date(timeIntervalSince1970: seconds), uptime: seconds)
    }
}

final class TrackerTests: XCTestCase {
    private static let plugged = BatteryReadingValue(charge: 50, source: .external, charging: true, watts: 12)

    @MainActor
    private func tracker(_ reader: Replay) throws -> Tracker {
        Tracker(battery: reader, processes: NoProcesses(), store: try SessionStore(path: ":memory:"),
                appNames: { XCTFail("Unexpected application inventory"); return [:] }, clock: reader.tick)
    }

    @MainActor
    func testSleepDropsStaleCaptureAndQueuesWake() async throws {
        let started = AsyncStream<Void>.makeStream()
        let resume = DispatchSemaphore(value: 0)
        let count = Mutex(0)
        let stale = BatteryReadingValue(charge: 99, source: .external, charging: nil)
        let reader = Replay([Self.plugged, stale, Self.plugged]) {
            if count.withLock({ $0 += 1; return $0 }) == 2 {
                started.continuation.yield()
                if resume.wait(timeout: .now() + 5) != .success { XCTFail("Wake timed out") }
            }
        }
        let tracker = try tracker(reader)
        await tracker.capture()
        let original = try XCTUnwrap(tracker.selected)
        let pending = Task { await tracker.capture() }
        var events = started.stream.makeAsyncIterator()
        _ = await events.next()
        tracker.sleep()
        XCTAssertNil(tracker.live)
        XCTAssertNil(tracker.observedAt)
        XCTAssertEqual(tracker.connected?.session.end, Date(timeIntervalSince1970: 30))
        await tracker.capture()
        tracker.wake()
        await tracker.capture()
        resume.signal()
        await pending.value
        XCTAssertNil(tracker.issue)
        XCTAssertEqual(tracker.connectedSessions.count, 2)
        XCTAssertEqual(tracker.selected, original)
        XCTAssertEqual(tracker.samples.map(\.charge), [50])
        tracker.selected = tracker.connectedSessions.first?.id
        XCTAssertNotEqual(tracker.selected, original)
        XCTAssertEqual(tracker.samples.map(\.charge), [50])
        XCTAssertEqual(tracker.observedAt, Date(timeIntervalSince1970: 90))
    }

    @MainActor
    func testNoBatteryAndUnknownSourceCloseWithoutHidingHistory() async throws {
        let unknown = BatteryReadingValue(charge: 70, source: .unknown, charging: nil)
        let tracker = try tracker(Replay([nil, Self.plugged, Self.plugged, nil, Self.plugged, unknown, Self.plugged]))
        await tracker.capture()
        XCTAssertTrue(tracker.connectedSessions.isEmpty)
        await tracker.capture()
        await tracker.capture()
        tracker.selectedSampleID = tracker.samples.last?.id
        XCTAssertEqual(tracker.intervalSummary?.measuredSeconds, 30)
        await tracker.capture()
        XCTAssertNil(tracker.live)
        XCTAssertEqual(tracker.connected?.session.end, Date(timeIntervalSince1970: 90))
        await tracker.capture()
        await tracker.capture()
        XCTAssertEqual(tracker.live?.source, .unknown)
        XCTAssertEqual(tracker.connectedSessions.first?.end, Date(timeIntervalSince1970: 150))
        await tracker.capture()
        XCTAssertEqual(tracker.connectedSessions.count, 3)
        XCTAssertEqual(tracker.intervalSummary?.averageWatts ?? 0, 12, accuracy: 1e-10)
        XCTAssertTrue(tracker.sessions.isEmpty)
        XCTAssertNil(tracker.issue)
    }

    @MainActor
    func testDemoSwitchResetsIntervalAndKeepsDischargeRankingSeparate() async throws {
        let tracker = Tracker(demo: true)
        XCTAssertNil(tracker.issue)
        XCTAssertEqual(tracker.sessions.count, 11)
        XCTAssertGreaterThanOrEqual(tracker.connectedSessions.count, 2)
        let connection = try XCTUnwrap(tracker.connected)
        XCTAssertTrue(connection.samples.contains { $0.charging == false && ($0.watts ?? 0) < 0 })
        tracker.selectedSampleID = connection.samples.last?.id
        tracker.selected = tracker.sessions.first?.id
        XCTAssertNil(tracker.selectedSampleID)
        XCTAssertNil(tracker.connected)
        XCTAssertFalse(tracker.ranked.isEmpty)
        tracker.selectedSampleID = tracker.samples.last?.id
        tracker.selected = connection.session.id
        XCTAssertNil(tracker.selectedSampleID)
        XCTAssertTrue(tracker.ranked.isEmpty)
        let empty = Tracker(emptyDemo: true)
        await empty.capture()
        XCTAssertTrue(empty.demo)
        XCTAssertNil(empty.live)
        XCTAssertTrue(empty.sessions.isEmpty && empty.connectedSessions.isEmpty)
    }

    @MainActor
    func testCachedSelectionClosesAndFreshSessionRemainsIndependent() async throws {
        let invalid = BatteryReadingValue(charge: .nan, source: .external, charging: nil)
        let reader = Replay([Self.plugged, invalid, Self.plugged, Self.plugged])
        let tracker = try tracker(reader)
        await tracker.capture()
        let id = try XCTUnwrap(tracker.selected)
        await tracker.capture()
        XCTAssertNil(tracker.live)
        XCTAssertEqual(tracker.connected?.session.end, Date(timeIntervalSince1970: 30))
        await tracker.capture()
        await tracker.capture()
        XCTAssertEqual(tracker.selected, id)
        XCTAssertEqual(tracker.samples.count, 1)
        tracker.selected = tracker.connectedSessions.first?.id
        XCTAssertEqual(tracker.samples.count, 2)
        XCTAssertNil(tracker.connected?.session.end)
        XCTAssertEqual(tracker.connected?.summary.measuredSeconds, 30)
    }

    func testSmallMeasurementsRemainDistinctFromZero() {
        XCTAssertNotEqual(number(0.5 * 30 / 3600), number(0))
        XCTAssertNotEqual(power(0.004), power(0))
        XCTAssertNotEqual(power(-0.004), power(0.004))
        XCTAssertNotEqual(power(nil), power(0))
    }

    func testWallClockChangeInsideOrdinaryWindow() {
        let start = CaptureTime(date: Date(timeIntervalSince1970: 100), uptime: 100)
        let end = Date(timeIntervalSince1970: 130)
        XCTAssertTrue(CaptureTime(date: end, uptime: 130).continues(start))
        XCTAssertFalse(CaptureTime(date: end, uptime: 105).continues(start))
        XCTAssertFalse(CaptureTime(date: end, uptime: 95).continues(start))
    }
}
