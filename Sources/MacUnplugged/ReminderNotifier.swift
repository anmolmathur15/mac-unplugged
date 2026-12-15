import Foundation
import UserNotifications

/// The notification center is never constructed by previews, tests or unbundled launches.
@MainActor
final class LocalReminderNotifier: NSObject, ReminderNotifying, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()

    override init() {
        super.init()
        center.delegate = self
    }

    func authorization() async -> ReminderAuthorization {
        await withCheckedContinuation { continuation in
            center.getNotificationSettings { @Sendable settings in
                let result: ReminderAuthorization
                switch settings.authorizationStatus {
                case .authorized, .provisional:
                    result = settings.alertSetting == .enabled || settings.notificationCenterSetting == .enabled
                        ? .authorized : .denied
                case .notDetermined: result = .undetermined
                case .denied: result = .denied
                @unknown default: result = .unavailable
                }
                continuation.resume(returning: result)
            }
        }
    }

    func requestAccess() async throws -> ReminderAuthorization {
        _ = try await center.requestAuthorization(options: [.alert, .sound])
        return await authorization()
    }

    static func request(target: Int, sound: Bool) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "Charge target reached"
        content.body = "Your battery reached the \(target)% target. Unplug when you’re ready."
        if sound { content.sound = .default }
        return UNNotificationRequest(identifier: "charge-target", content: content, trigger: nil)
    }

    func send(target: Int, sound: Bool) async throws {
        try await center.add(Self.request(target: target, sound: sound))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                           willPresent notification: UNNotification,
                                           withCompletionHandler completion: @escaping @Sendable (UNNotificationPresentationOptions) -> Void) {
        completion(notification.request.content.sound == nil ? [.banner, .list] : [.banner, .list, .sound])
    }
}

@MainActor
final class PreviewNotifier: ReminderNotifying {
    let status: ReminderAuthorization
    private(set) var previewBody: String?

    init(_ status: ReminderAuthorization = .authorized) { self.status = status }
    func authorization() async -> ReminderAuthorization { status }
    func requestAccess() async throws -> ReminderAuthorization { status }
    func send(target: Int, sound: Bool) async throws {
        // Construct the exact native payload without contacting Notification Center.
        previewBody = LocalReminderNotifier.request(target: target, sound: sound).content.body
    }
}
