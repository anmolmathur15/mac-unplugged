import BatteryCore
import Foundation
import Synchronization
import UserNotifications
import XCTest
@testable import MacUnplugged

private final class SimulatedCharge: BatteryReading, ProcessReading {
    private let index = Mutex(0)
    private let levels: [Double] = [78, 79, 81, 80, 82, 79, 81]

    func read() -> BatteryReadingValue? {
        let level = index.withLock { n in
            defer { n += 1 }
            return levels[n]
        }
        return BatteryReadingValue(charge: level, source: .external, charging: true, watts: 12)
    }

    func readHealth() -> Double? { nil }
    func read(names: [Int32: String]) -> [ProcessCounter] {
        XCTFail("No process sampling on external power")
        return []
    }

    func tick() -> CaptureTime {
        let elapsed = index.withLock { Double($0 * 30) }
        return CaptureTime(date: Date(timeIntervalSince1970: elapsed), uptime: elapsed)
    }
}

@MainActor
final class ReminderIntegrationTests: XCTestCase {
    func testNativePayloadIsImmediateLocalAndRespectsSound() async {
        let request = LocalReminderNotifier.request(target: 87, sound: false)
        XCTAssertNil(request.trigger)
        XCTAssertNil(request.content.sound)
        XCTAssertTrue(request.content.body.contains("87%"))
        XCTAssertTrue(request.content.userInfo.isEmpty)
        XCTAssertNotNil(LocalReminderNotifier.request(target: 87, sound: true).content.sound)
    }

    func testTrackerRecordsAcrossSleepAndDeniedPermission() async throws {
        for access in [ReminderAuthorization.authorized, .denied] {
            let source = SimulatedCharge()
            let notifier = PreviewNotifier(access)
            let model = ChargeReminders(notifier: notifier)
            await model.setEnabled(true)
            let store = try SessionStore(path: ":memory:")
            let tracker = Tracker(battery: source, processes: source, store: store, reminders: model,
                                  appNames: { XCTFail("Unexpected name collection"); return [:] }, clock: source.tick)
            for _ in 0..<5 { await tracker.capture() }
            XCTAssertTrue(model.consumed)
            XCTAssertEqual(tracker.samples.map(\.charge), [78, 79, 81, 80, 82])
            XCTAssertEqual(notifier.previewBody?.contains("80%") == true, access == .authorized)
            tracker.sleep()
            tracker.wake()
            for _ in 0..<2 { await tracker.capture() }
            XCTAssertEqual(tracker.connectedSessions.count, 2)
            XCTAssertTrue(model.consumed)
            XCTAssertNil(tracker.issue)
        }
    }

    func testInvalidPreferencesFailClosedAndDemoIgnoresInjectedNotifier() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("reminders.json")
        try Data("invalid".utf8).write(to: url)
        let model = ChargeReminders(notifier: PreviewNotifier(), file: url)
        XCTAssertNotNil(model.storageError)
        XCTAssertFalse(model.preferences.enabled)
        XCTAssertTrue(model.consumed)
        model.observe(BatteryReadingValue(charge: 70, source: .battery, charging: false), at: Date())
        XCTAssertNotNil(model.storageError)
        XCTAssertFalse(model.preferences.enabled)
        XCTAssertFalse(model.consumed)
        let demo = Tracker(demo: true, reminders: model)
        XCTAssertFalse(demo.reminders === model)
        await demo.reminders.setEnabled(true)
        XCTAssertFalse(model.preferences.enabled)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "invalid")
        model.preferences.target = 85
        XCTAssertNil(model.storageError)
        let restored = ChargeReminders(notifier: PreviewNotifier(), file: url)
        XCTAssertNil(restored.storageError)
        XCTAssertEqual(restored.preferences.target, 85)
        XCTAssertFalse(restored.preferences.enabled)
    }
}
