import BatteryCore
import Foundation
import XCTest
@testable import MacUnplugged

@MainActor private struct FakeActivity: ActivitySampling {
    func screenTransition() {}
    func appTransition() {}
    func sample(includeApp: Bool) -> ActivityContext {
        ActivityContext(screenOn: true, foreground: includeApp ? "Transient" : nil, idle: false)
    }
}

private final class BlockedCollector: BatteryReading, ProcessReading {
    let entered = AsyncStream<Void>.makeStream()
    let resume = DispatchSemaphore(value: 0)
    func read() -> BatteryReadingValue? {
        .init(charge: 50, source: .battery, charging: false, watts: -6)
    }
    func readHealth() -> Double? { nil }
    func read(names: [Int32: String]) -> [ProcessCounter] {
        entered.continuation.yield()
        if resume.wait(timeout: .now() + 5) != .success { XCTFail("Capture timed out") }
        return []
    }
}

@MainActor
final class ReportIntegrationTests: XCTestCase {
    func testClearingDuringProcessCollectionCannotRestoreForegroundName() async throws {
        let store = try SessionStore(path: ":memory:")
        let probe = BlockedCollector()
        let tracker = Tracker(battery: probe, processes: probe, store: store, activity: FakeActivity(),
                              appNames: { [:] }, clock: { .init(date: .init(timeIntervalSince1970: 60), uptime: 60) })
        tracker.preferences.foreground = true
        let tick = Task { await tracker.capture() }
        var events = probe.entered.stream.makeAsyncIterator()
        _ = await events.next()
        try tracker.forgetActivity()
        tracker.preferences.foreground = true
        probe.resume.signal()
        await tick.value
        let rows = try store.observations(from: .distantPast, to: .distantFuture)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.context, ActivityContext(screenOn: true, idle: false))
        XCTAssertEqual(rows.first?.reading.watts, -6)
    }

    func testRollbackDropsFutureCacheAndIncludesFreshSamples() throws {
        let store = try SessionStore(path: ":memory:")
        let date = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600)
        func query(_ now: Date) -> ReportQuery {
            .init(period: .day, day: now, now: now, target: 80, design: nil, revision: 0)
        }
        let future = date.addingTimeInterval(7200)
        let reading = BatteryReadingValue(charge: 50, source: .battery, charging: false)
        for t in [-240, -210, 0] {
            try store.record(reading, on: future.addingTimeInterval(Double(t)), processes: [])
        }
        let cached = try ReportData.read(store, query: query(future))
        try store.record(reading, on: date, processes: [])
        let current = try ReportData.read(store, query: query(date), cached: cached.recent)
        XCTAssertEqual(current.recent.map(\.date), [date])
        XCTAssertEqual(current.today.total.seconds, 0)
        XCTAssertEqual(current.today.starts, 1)
    }

    func testDemoCombinesScreenDrainSleepForecastAndLocalComparison() async throws {
        let tracker = Tracker(demo: true)
        await tracker.loadReport(tracker.query)
        let result = try XCTUnwrap(tracker.report)
        XCTAssertTrue(tracker.hasFreshReading)
        let summary = try XCTUnwrap(tracker.connected?.summary)
        XCTAssertEqual(summary.screenOnSeconds, 1800)
        XCTAssertEqual(summary.currentSeconds, 1680)
        XCTAssertEqual(summary.chargeMAh, summary.chargeWh * 1000 / 12, accuracy: 0.001)
        XCTAssertEqual(result.today.off.seconds, 3600, accuracy: 1)
        XCTAssertEqual(result.today.off.loss, 3, accuracy: 0.001)
        XCTAssertEqual(result.sleeps.last?.loss, 2)
        XCTAssertEqual(try XCTUnwrap(result.performance.minutesToEmpty), 292, accuracy: 0.001)
        XCTAssertEqual(result.performance.capacityEstimates.count, 5)
        let closed = tracker.sessions.filter { $0.end != nil }
        XCTAssertGreaterThanOrEqual(closed.count, 2)
        guard closed.count >= 2 else { return }
        await tracker.compare(closed[0].id, closed[1].id)
        XCTAssertEqual(tracker.comparison?.left.id, closed[0].id)
        XCTAssertNotNil(tracker.comparison?.right.averageDischargeWatts)
        try tracker.forgetActivity()
        await tracker.loadReport(tracker.query)
        XCTAssertTrue(tracker.recent.allSatisfy { $0.context.foreground == nil })
        XCTAssertFalse(tracker.report?.processes.isEmpty ?? true)
    }
}
