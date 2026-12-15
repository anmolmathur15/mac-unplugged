import BatteryCore
import Foundation
import Observation

enum ReminderAuthorization {
    case undetermined, denied, authorized, unavailable
}

@MainActor
protocol ReminderNotifying: AnyObject {
    func authorization() async -> ReminderAuthorization
    func requestAccess() async throws -> ReminderAuthorization
    func send(target: Int, sound: Bool) async throws
}

struct ReminderPreferences: Codable, Equatable {
    var enabled = false
    var target = 80
    var sound = true
    var showPercentage = true
    var quietEnabled = false
    var quietStart = 22 * 60
    var quietEnd = 7 * 60

    var isValid: Bool {
        (1...100).contains(target) && (0..<1440).contains(quietStart) && (0..<1440).contains(quietEnd)
    }

    func isQuiet(at date: Date, calendar: Calendar) -> Bool {
        guard quietEnabled else { return false }
        let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        if quietStart < quietEnd { return (quietStart..<quietEnd).contains(minute) }
        return minute >= quietStart || minute < quietEnd
    }
}

@MainActor @Observable
final class ChargeReminders {
    private struct Saved: Codable {
        let preferences: ReminderPreferences
        let consumed: Bool
    }

    private let notifier: any ReminderNotifying
    private let file: URL?
    private let calendar: Calendar
    private var previous: (date: Date, level: Double)?
    private var revision = 0
    private var permissionCheck = 0
    private(set) var access: ReminderAuthorization = .undetermined
    private(set) var asking = false
    private(set) var consumed = false
    private(set) var message: String?
    private(set) var storageError: String?
    var preferences = ReminderPreferences() {
        didSet {
            guard preferences != oldValue else { return }
            if !preferences.isValid { preferences = oldValue; return }
            if preferences.enabled != oldValue.enabled || preferences.target != oldValue.target {
                interrupt()
                message = nil
            } else if preferences.sound != oldValue.sound || preferences.quietEnabled != oldValue.quietEnabled ||
                        preferences.quietStart != oldValue.quietStart || preferences.quietEnd != oldValue.quietEnd {
                revision += 1
            }
            save()
        }
    }

    init(notifier: any ReminderNotifying, file: URL? = nil, calendar: Calendar = .autoupdatingCurrent) {
        self.notifier = notifier
        self.file = file
        self.calendar = calendar
        guard let file else { return }
        do {
            let saved = try JSONDecoder().decode(Saved.self, from: Data(contentsOf: file))
            guard saved.preferences.isValid else { throw CocoaError(.fileReadCorruptFile) }
            consumed = saved.consumed
            preferences = saved.preferences
        } catch CocoaError.fileReadNoSuchFile {
            // First launch. Do not write a file or ask permission.
        } catch {
            consumed = true
            storageError = "Couldn’t load reminders. Changing a setting will replace the unreadable preferences. Unplug to rearm alerts."
        }
    }

    private func save() {
        guard let file else { return }
        do {
            let data = try JSONEncoder().encode(Saved(preferences: preferences, consumed: consumed))
            try data.write(to: file, options: .atomic)
            storageError = nil
        } catch {
            storageError = "Couldn’t save reminder settings. Alerts are paused until a change saves successfully."
        }
    }

    func refreshAccess() async {
        guard !asking else { return }
        permissionCheck += 1
        let check = permissionCheck
        let result = await notifier.authorization()
        if check == permissionCheck { access = result }
    }

    func setEnabled(_ enabled: Bool) async {
        preferences.enabled = enabled
        guard enabled, !asking else { return }
        asking = true
        permissionCheck += 1
        defer { asking = false }
        let current = await notifier.authorization()
        guard preferences.enabled else { return }
        do {
            access = current == .undetermined ? try await notifier.requestAccess() : current
        } catch {
            access = .unavailable
            message = "Couldn’t request notifications. Check System Settings and try again."
        }
    }

    func interrupt() {
        previous = nil
        revision += 1
    }

    /// The at-most-once latch outlives the short history segment and the in-memory baseline.
    @discardableResult
    func observe(_ reading: BatteryReadingValue, at date: Date) -> Task<Void, Never>? {
        guard date.timeIntervalSince1970.isFinite, (0...100).contains(reading.charge),
              reading.source != .unknown else { interrupt(); return nil }
        if reading.source == .battery {
            interrupt()
            if consumed {
                consumed = false
                // Only an explicit preference edit may replace unreadable state.
                if storageError == nil { save() }
            }
            message = nil
            return nil
        }
        guard preferences.enabled, !consumed else { return nil }
        let target = preferences.target
        let last = previous
        previous = (date, reading.charge)
        guard reading.charge >= Double(target) else { return nil }
        consumed = true
        guard storageError == nil else { return nil }
        save()
        guard storageError == nil, let last, last.level < Double(target),
              date > last.date, date.timeIntervalSince(last.date) <= 90 else { return nil }
        if preferences.isQuiet(at: date, calendar: calendar) {
            message = "Target reached during quiet hours. No notification sent."
            return nil
        }
        let ticket = revision
        return Task {
            let status = await notifier.authorization()
            guard ticket == revision, preferences.enabled, !Task.isCancelled else { return }
            access = status
            guard status == .authorized else { return }
            do {
                try await notifier.send(target: target, sound: preferences.sound)
                guard ticket == revision else { return }
                message = "Reached the \(target)% target. Reminder requested."
            } catch {
                guard ticket == revision else { return }
                message = "Couldn’t send the reminder. Try again on your next connection."
            }
        }
    }
}
