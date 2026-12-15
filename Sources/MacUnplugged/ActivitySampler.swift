import AppKit
import BatteryCore
import CoreGraphics
import CBatteryProcess

@MainActor protocol ActivitySampling {
    func screenTransition()
    func appTransition()
    func sample(includeApp: Bool) -> ActivityContext
}

/// Endpoint sampling only. No event tap, input content, screenshots or window titles.
@MainActor final class ActivitySampler: ActivitySampling {
    private var screenChanged = false
    private var appChanged = false
    private var lastPID: pid_t?

    func screenTransition() { screenChanged = true }
    func appTransition() { appChanged = true }

    func sample(includeApp: Bool) -> ActivityContext {
        var count: UInt32 = 0
        var displays = [CGDirectDisplayID](repeating: 0, count: 32)
        var screen: Bool?
        if !screenChanged, CGGetOnlineDisplayList(32, &displays, &count) == .success, count > 0, count < 32 {
            let ids = displays.prefix(Int(count))
            if ids.contains(where: { CGDisplayIsActive($0) != 0 && CGDisplayIsAsleep($0) == 0 }) {
                screen = true
            } else if ids.allSatisfy({ CGDisplayIsAsleep($0) != 0 }) {
                screen = false
            }
        }
        let seconds = seconds_since_any_input()
        let front = includeApp && screen == true ? NSWorkspace.shared.frontmostApplication : nil
        let sameApp = lastPID == nil || front?.processIdentifier == lastPID
        let name = !appChanged && sameApp ? front?.localizedName : nil
        screenChanged = false
        appChanged = false
        lastPID = front?.processIdentifier
        return ActivityContext(screenOn: screen, foreground: name,
                               idle: seconds.isFinite && seconds >= 0 ? seconds >= 300 : nil)
    }
}
