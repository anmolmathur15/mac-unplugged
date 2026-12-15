import BatteryCore
import Foundation
import XCTest
@testable import MacUnplugged

@MainActor
private final class FakeReminderNotifier: ReminderNotifying {
    struct Delivery: Equatable {
        let target: Int
        let sound: Bool
    }

    var status: ReminderAuthorization = .authorized
    var permissionResponse: ReminderAuthorization = .authorized
    var failSend = false
    var duringAuthorization: (() -> Void)?
    private(set) var permissionRequests = 0
    private(set) var deliveries: [Delivery] = []

    func authorization() async -> ReminderAuthorization {
        let action = duringAuthorization
        duringAuthorization = nil
        action?()
        return status
    }

    func requestAccess() async throws -> ReminderAuthorization {
        permissionRequests += 1
        status = permissionResponse
        return status
    }

    func send(target: Int, sound: Bool) async throws {
        deliveries.append(Delivery(target: target, sound: sound))
        if failSend { throw CocoaError(.fileWriteUnknown) }
    }
}

@MainActor
final class ChargeReminderTests: XCTestCase {
    func testOptInReplaysReferenceCrossingOnceAndObservedDisconnectRearms() async {
        let notifier = FakeReminderNotifier()
        notifier.status = .undetermined
        let reminders = ChargeReminders(notifier: notifier)
        XCTAssertFalse(reminders.preferences.enabled)
        XCTAssertEqual(reminders.preferences.target, 80)
        await replay([78, 82], into: reminders)
        XCTAssertTrue(notifier.deliveries.isEmpty)
        XCTAssertEqual(notifier.permissionRequests, 0)

        await reminders.setEnabled(true)
        XCTAssertEqual(notifier.permissionRequests, 1)
        await observe(77, source: .battery, at: 60, in: reminders)
        await replay([78, 79, 81, 80, 82, 77, 80], from: 90, into: reminders)
        XCTAssertEqual(notifier.deliveries.map(\.target), [80])

        await observe(78, source: .battery, at: 300, in: reminders)
        await replay([78, 80], from: 330, into: reminders)
        XCTAssertEqual(notifier.deliveries.map(\.target), [80, 80])
        XCTAssertEqual(notifier.permissionRequests, 1)
    }

    func testExternalTransitionsDoNotDependOnChargingFlagOrWattSign() async {
        let notifier = FakeReminderNotifier()
        let reminders = ChargeReminders(notifier: notifier)
        await reminders.setEnabled(true)
        await observe(79, charging: nil, watts: -3, at: 0, in: reminders)
        await observe(80, charging: false, watts: 0, at: 30, in: reminders)
        XCTAssertEqual(notifier.deliveries.map(\.target), [80])
    }

    func testFirstObservationAtOrAboveTargetDoesNotNotifyOrRearmOnOscillation() async {
        let notifier = FakeReminderNotifier()
        let reminders = ChargeReminders(notifier: notifier)
        await reminders.setEnabled(true)
        await replay([80, 83, 79, 81], into: reminders)
        XCTAssertTrue(notifier.deliveries.isEmpty)

        await observe(78, source: .battery, at: 120, in: reminders)
        await replay([79, 80], from: 150, into: reminders)
        XCTAssertEqual(notifier.deliveries.map(\.target), [80])
    }

    func testTargetEditDropsBaselineAndDoesNotRearmConsumedConnection() async {
        let notifier = FakeReminderNotifier()
        let reminders = ChargeReminders(notifier: notifier)
        await reminders.setEnabled(true)
        await observe(79, at: 0, in: reminders)
        reminders.preferences.target = 81
        await replay([82, 79, 82], from: 30, into: reminders)
        XCTAssertTrue(notifier.deliveries.isEmpty)

        await observe(79, source: .battery, at: 120, in: reminders)
        await replay([79, 82], from: 150, into: reminders)
        XCTAssertEqual(notifier.deliveries.map(\.target), [81])

        reminders.preferences.target = 85
        await replay([82, 86], from: 210, into: reminders)
        XCTAssertEqual(notifier.deliveries.map(\.target), [81])
    }

    func testDisableClearsBaselineAndPercentagePreferenceDoesNotDisableReminders() async {
        let notifier = FakeReminderNotifier()
        let reminders = ChargeReminders(notifier: notifier)
        await reminders.setEnabled(true)
        await observe(79, at: 0, in: reminders)
        await reminders.setEnabled(false)
        await observe(80, at: 30, in: reminders)
        await reminders.setEnabled(true)
        await observe(81, at: 60, in: reminders)
        XCTAssertTrue(notifier.deliveries.isEmpty)

        await observe(78, source: .battery, at: 90, in: reminders)
        await observe(79, at: 120, in: reminders)
        reminders.preferences.showPercentage = false
        reminders.preferences.sound = false
        await observe(81, at: 150, in: reminders)
        XCTAssertFalse(reminders.preferences.showPercentage)
        XCTAssertEqual(notifier.deliveries, [.init(target: 80, sound: false)])
    }

    func testSleepOrUnknownObservationBreaksAdjacency() async {
        let notifier = FakeReminderNotifier()
        let reminders = ChargeReminders(notifier: notifier)
        await reminders.setEnabled(true)
        await observe(79, at: 0, in: reminders)
        reminders.interrupt()
        await replay([81, 79, 81], from: 30, into: reminders)
        XCTAssertTrue(notifier.deliveries.isEmpty)

        await observe(79, source: .battery, at: 120, in: reminders)
        await observe(79, at: 150, in: reminders)
        await observe(82, source: .unknown, at: 180, in: reminders)
        await observe(82, at: 210, in: reminders)
        XCTAssertTrue(notifier.deliveries.isEmpty)

        await observe(78, source: .battery, at: 240, in: reminders)
        await observe(78, at: 270, in: reminders)
        reminders.interrupt()
        await replay([79, 80], from: 300, into: reminders)
        XCTAssertEqual(notifier.deliveries.map(\.target), [80])
    }

    func testTimingRejectsZeroNegativeAndOverNinetySeconds() async {
        for duration in [0.0, -1.0, 90.0, 91.0] {
            let notifier = FakeReminderNotifier()
            let reminders = ChargeReminders(notifier: notifier)
            await reminders.setEnabled(true)
            await observe(79, at: 300, in: reminders)
            await observe(80, at: 300 + duration, in: reminders)
            XCTAssertEqual(notifier.deliveries.count, duration == 90 ? 1 : 0, "Elapsed \(duration) s")
        }
    }

    func testDeniedDeliveryIsConsumedWithoutRepeatedPermissionPrompts() async {
        let notifier = FakeReminderNotifier()
        notifier.status = .undetermined
        notifier.permissionResponse = .denied
        let reminders = ChargeReminders(notifier: notifier)
        await reminders.setEnabled(true)
        XCTAssertTrue(reminders.preferences.enabled)
        XCTAssertEqual(notifier.permissionRequests, 1)
        await replay([79, 80], into: reminders)
        XCTAssertTrue(notifier.deliveries.isEmpty)

        notifier.status = .authorized
        await replay([79, 81], from: 60, into: reminders)
        XCTAssertTrue(notifier.deliveries.isEmpty)
        XCTAssertEqual(notifier.permissionRequests, 1)
        await observe(79, source: .battery, at: 120, in: reminders)
        await replay([79, 80], from: 150, into: reminders)
        XCTAssertEqual(notifier.deliveries.map(\.target), [80])
    }

    func testFailedDeliveryIsConsumedUntilObservedDisconnect() async {
        let notifier = FakeReminderNotifier()
        notifier.failSend = true
        let reminders = ChargeReminders(notifier: notifier)
        await reminders.setEnabled(true)
        await replay([79, 80], into: reminders)
        XCTAssertEqual(notifier.deliveries.count, 1)
        notifier.failSend = false
        await replay([79, 80], from: 60, into: reminders)
        XCTAssertEqual(notifier.deliveries.count, 1)
        await observe(79, source: .battery, at: 120, in: reminders)
        await replay([79, 80], from: 150, into: reminders)
        XCTAssertEqual(notifier.deliveries.count, 2)
    }

    func testQuietHoursWrapAroundMidnightAndIncludeStartExcludeEnd() async {
        let calendar = utcCalendar()
        for (start, end, minute, expected) in [
            (22 * 60, 7 * 60, 22 * 60, 0),
            (22 * 60, 7 * 60, 0, 0),
            (22 * 60, 7 * 60, 7 * 60, 1),
            (9 * 60, 17 * 60, 12 * 60, 0),
            (9 * 60, 17 * 60, 17 * 60, 1),
            (7 * 60, 7 * 60, 12 * 60, 0)
        ] {
            let notifier = FakeReminderNotifier()
            let reminders = ChargeReminders(notifier: notifier, calendar: calendar)
            reminders.preferences.quietEnabled = true
            reminders.preferences.quietStart = start
            reminders.preferences.quietEnd = end
            await reminders.setEnabled(true)
            let crossing = Double(minute * 60)
            await replay([79, 80], from: crossing - 30, into: reminders)
            XCTAssertEqual(notifier.deliveries.count, expected, "Quiet \(start)→\(end), crossing at \(minute)")
        }
    }

    func testQuietCrossingIsNotDeliveredLaterOrOnRepeatWithinSameConnection() async {
        let notifier = FakeReminderNotifier()
        let reminders = ChargeReminders(notifier: notifier, calendar: utcCalendar())
        reminders.preferences.quietEnabled = true
        reminders.preferences.quietStart = 0
        reminders.preferences.quietEnd = 1
        await reminders.setEnabled(true)
        await replay([79, 80, 79, 81], into: reminders)
        XCTAssertTrue(notifier.deliveries.isEmpty)
        await observe(79, source: .battery, at: 120, in: reminders)
        await replay([79, 80], from: 150, into: reminders)
        XCTAssertEqual(notifier.deliveries.map(\.target), [80])
    }

    func testRelaunchPersistsPreferencesAndConsumptionWithoutPersistingBaseline() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("synthetic-reminders.json")
        let first = FakeReminderNotifier()
        let initial = ChargeReminders(notifier: first, file: file)
        initial.preferences.target = 85
        initial.preferences.sound = false
        initial.preferences.showPercentage = false
        await initial.setEnabled(true)
        await replay([84, 85], into: initial)
        XCTAssertEqual(first.deliveries, [.init(target: 85, sound: false)])

        let second = FakeReminderNotifier()
        let reopened = ChargeReminders(notifier: second, file: file)
        XCTAssertEqual(reopened.preferences, initial.preferences)
        await replay([84, 86], from: 60, into: reopened)
        XCTAssertTrue(second.deliveries.isEmpty)
        await observe(84, source: .battery, at: 120, in: reopened)
        await observe(84, at: 150, in: reopened)

        let third = FakeReminderNotifier()
        let relaunchedBelow = ChargeReminders(notifier: third, file: file)
        await observe(86, at: 180, in: relaunchedBelow)
        XCTAssertTrue(third.deliveries.isEmpty)
        await observe(84, source: .battery, at: 210, in: relaunchedBelow)
        await replay([84, 85], from: 240, into: relaunchedBelow)
        XCTAssertEqual(third.deliveries, [.init(target: 85, sound: false)])
        XCTAssertEqual(second.permissionRequests + third.permissionRequests, 0)
    }

    func testInterruptedAuthorizationCannotSendStaleCrossing() async {
        let notifier = FakeReminderNotifier()
        let reminders = ChargeReminders(notifier: notifier)
        await reminders.setEnabled(true)
        await observe(79, at: 0, in: reminders)
        notifier.duringAuthorization = { reminders.interrupt() }
        await observe(81, at: 30, in: reminders)
        XCTAssertTrue(notifier.deliveries.isEmpty)
        await replay([79, 80], from: 60, into: reminders)
        XCTAssertTrue(notifier.deliveries.isEmpty)
    }

    func testPersistenceFailurePreventsSendAndRecoveryRequiresFreshConnection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = directory.appendingPathComponent("synthetic-reminders.json")
        let notifier = FakeReminderNotifier()
        let reminders = ChargeReminders(notifier: notifier, file: file)
        await reminders.setEnabled(true)
        await replay([79, 80], into: reminders)
        XCTAssertNotNil(reminders.storageError)
        XCTAssertTrue(notifier.deliveries.isEmpty)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        reminders.preferences.sound = false
        XCTAssertNil(reminders.storageError)
        await replay([79, 81], from: 60, into: reminders)
        XCTAssertTrue(notifier.deliveries.isEmpty)

        await observe(79, source: .battery, at: 120, in: reminders)
        await replay([79, 80], from: 150, into: reminders)
        XCTAssertEqual(notifier.deliveries, [.init(target: 80, sound: false)])
    }

    private func replay(_ levels: [Double], from start: TimeInterval = 0,
                        into reminders: ChargeReminders) async {
        for (index, level) in levels.enumerated() {
            await observe(level, at: start + Double(index * 30), in: reminders)
        }
    }

    private func observe(_ level: Double, source: PowerSource = .external, charging: Bool? = true,
                         watts: Double? = nil, at seconds: TimeInterval, in reminders: ChargeReminders) async {
        let reading = BatteryReadingValue(charge: level, source: source, charging: charging, watts: watts)
        await reminders.observe(reading, at: Date(timeIntervalSince1970: seconds))?.value
    }

    private func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
}
