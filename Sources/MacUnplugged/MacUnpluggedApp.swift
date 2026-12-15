import AppKit
import BatteryCore
import SwiftUI

@main
enum Entry {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--probe") && !CommandLine.arguments.contains(where: { $0.hasPrefix("--demo") }) {
            let monitor = BatteryMonitor()
            if let value = monitor.read() {
                print("Charge: \(value.charge)% · Source: \(value.source) · Charging: \(value.charging.map { String($0) } ?? "unknown")")
                print("Battery watts: \(value.watts.map { String($0) } ?? "unavailable")")
                print("ETA minutes: \(value.minutes.map { String($0) } ?? "unavailable")")
                print("Cycle count: \(value.cycles.map { String($0) } ?? "unavailable")")
                print("Health: \(monitor.readHealth().map { "\($0)%" } ?? "unavailable")")
                var tracker = ProcessDeltas()
                let sampler = ProcessSampler()
                _ = tracker.update(sampler.read())
                let workloadEnd = ContinuousClock.now.advanced(by: .milliseconds(150))
                while ContinuousClock.now < workloadEnd {}
                Thread.sleep(forTimeInterval: 0.05)
                let processes = tracker.update(sampler.read())
                print("Processes with changing energy: \(processes.count)")
                print("Probe registered process work: \(processes.contains { $0.name == "mac-unplugged" })")
            } else {
                print("No internal battery detected.")
            }
            return
        }
        MacUnpluggedApp.main()
    }
}

@MainActor
final class TrackingLifecycle: NSObject, NSApplicationDelegate {
    let tracker = Tracker(
        demo: CommandLine.arguments.contains { $0.hasPrefix("--demo") },
        emptyDemo: CommandLine.arguments.contains("--demo-empty"),
        demoAccess: CommandLine.arguments.contains("--demo-denied") ? .denied : .authorized
    )
    private var sampling: Task<Void, Never>?

    override init() {
        super.init()
        let args = CommandLine.arguments
        if args.contains("--demo-intro") { tracker.preferences.tips = true }
        if args.contains("--demo-black") { tracker.preferences.appearance = .black }
        if tracker.demo && (args.contains("--demo-reminders") || args.contains("--demo-denied") || args.contains("--demo-preview")) {
            tracker.reminders.preferences.enabled = true
            tracker.reminders.preferences.quietEnabled = !args.contains("--demo-preview")
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        guard !tracker.demo else { return }
        center.addObserver(self, selector: #selector(displayChanged), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(displayChanged), name: NSWorkspace.screensDidWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(frontChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        if tracker.reminders.preferences.enabled { Task { await tracker.reminders.refreshAccess() } }
        sampling = Task {
            while !Task.isCancelled {
                await tracker.capture()
                do { try await Task.sleep(for: .seconds(30)) }
                catch { return }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        sampling?.cancel()
        tracker.sleep()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func sleep(_ notification: Notification) { tracker.willSleep() }
    @objc private func displayChanged(_ notification: Notification) { tracker.activity?.screenTransition() }
    @objc private func frontChanged(_ notification: Notification) { tracker.activity?.appTransition() }

    @objc private func wake(_ notification: Notification) {
        tracker.wake()
        Task { await tracker.capture() }
    }
}

struct MacUnpluggedApp: App {
    @NSApplicationDelegateAdaptor(TrackingLifecycle.self) private var lifecycle
    private var tracker: Tracker { lifecycle.tracker }

    private var showReminderDemo: Bool {
        tracker.demo && CommandLine.arguments.contains { ["--demo-reminders", "--demo-denied", "--demo-preview"].contains($0) }
    }
    private var monitorDemo: Bool { CommandLine.arguments.contains("--demo-monitor") }
    private var compactDemo: Bool { CommandLine.arguments.contains("--demo-compact") }
    private var appearance: ColorScheme? {
        if CommandLine.arguments.contains("--demo-light") { return .light }
        if CommandLine.arguments.contains("--demo-dark") { return .dark }
        return tracker.preferences.appearance.scheme
    }

    var body: some Scene {
        MenuBarExtra {
            MenuPanel(tracker: tracker)
        } label: {
            let level = tracker.live.map { "\(Int($0.charge.rounded()))%" } ?? "Battery"
            let watts = tracker.preferences.menuWatts ? tracker.live?.watts.map { power($0) } : nil
            let label = [tracker.reminders.preferences.showPercentage ? level : nil, watts].compactMap { $0 }.joined(separator: " · ")
            if !label.isEmpty {
                Label(label, systemImage: tracker.symbol)
            } else {
                Image(systemName: tracker.symbol).accessibilityLabel("Battery history, \(level)")
            }
        }
        .menuBarExtraStyle(.window)

        Window("mac-unplugged", id: "history") {
            Dashboard(tracker: tracker)
                .frame(minWidth: 720, minHeight: 540)
                .preferredColorScheme(appearance)
                .task {
                    guard tracker.demo, !showReminderDemo, !monitorDemo else { return }
                    // Window restoration can override defaultSize on subsequent launches.
                    if compactDemo || CommandLine.arguments.contains("--demo-screenshot") || CommandLine.arguments.contains("--demo-tour") || CommandLine.arguments.contains("--demo-gallery") {
                        try? await Task.sleep(for: .milliseconds(200))
                        NSApp.windows.first { $0.title == "mac-unplugged" }?.setContentSize(
                            NSSize(width: compactDemo ? 720 : 1050, height: compactDemo ? 540 : 840)
                        )
                    }
                    await captureDemoIfRequested()
                }
        }
        .defaultSize(width: compactDemo ? 720 : 1050, height: compactDemo ? 540 : 840)
        .defaultLaunchBehavior((tracker.demo && !showReminderDemo && !monitorDemo) || tracker.preferences.tips ? .presented : .suppressed)

        Window("Battery monitor", id: "monitor") {
            FloatingMonitor(tracker: tracker).preferredColorScheme(appearance)
                .task { if monitorDemo { await captureDemoIfRequested() } }
        }
        .windowLevel(.floating)
        .defaultSize(width: 320, height: 340)
        .defaultLaunchBehavior(monitorDemo ? .presented : .suppressed)
        .restorationBehavior(.disabled)

        Window("Charge reminder", id: "reminders") {
            ReminderSettings(reminders: tracker.reminders, demo: tracker.demo)
                .preferredColorScheme(appearance)
                .task {
                    if showReminderDemo { await captureDemoIfRequested() }
                }
        }
        .defaultSize(width: 510, height: 720)
        .defaultLaunchBehavior(showReminderDemo ? .presented : .suppressed)
        .restorationBehavior(.disabled)
    }

    @MainActor private func captureDemoIfRequested() async {
        let arguments = CommandLine.arguments
        guard tracker.demo,
              let flag = arguments.firstIndex(where: { $0 == "--demo-screenshot" || $0 == "--demo-tour" || $0 == "--demo-gallery" }),
              arguments.indices.contains(flag + 1) else { return }
        do {
            let output = URL(fileURLWithPath: arguments[flag + 1])
            try await Task.sleep(for: .milliseconds(750))
            if arguments[flag] == "--demo-tour" {
                try await captureTour(in: output)
            } else if arguments[flag] == "--demo-gallery" {
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                for page in SectionPage.allCases {
                    tracker.page = page
                    try await Task.sleep(for: .milliseconds(350))
                    try captureWindow(to: output.appendingPathComponent(page.rawValue + ".png"), options: .withoutOverwriting)
                }
                tracker.page = .usage
                for period in [Period.week, .month] {
                    tracker.period = period
                    try await Task.sleep(for: .milliseconds(350))
                    try captureWindow(to: output.appendingPathComponent(period.rawValue + ".png"), options: .withoutOverwriting)
                }
            } else {
                try captureWindow(to: output, options: .atomic)
            }
            NSApp.terminate(nil)
        } catch {
            if !Task.isCancelled {
                FileHandle.standardError.write(Data("Demo screenshot failed: \(error)\n".utf8))
                exit(1)
            }
        }
    }

    /// Exercise the same observable selections as the sidebar and interval picker.
    @MainActor private func captureTour(in directory: URL) async throws {
        guard let connected = tracker.connectedSessions.first, let single = tracker.connectedSessions.first(where: { $0.start == $0.end }),
              let discharge = tracker.sessions.first else { throw CocoaError(.fileReadCorruptFile) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        tracker.page = .history
        for (name, id, index) in [
            ("connected", connected.id, 0), ("pause", connected.id, 9),
            ("drain", connected.id, 12), ("resumed", connected.id, 16),
            ("missing", connected.id, 19), ("single", single.id, 0),
            ("discharge", discharge.id, 0), ("before", discharge.id, 5), ("dip", discharge.id, 26)
        ] {
            tracker.selected = id
            guard tracker.samples.indices.contains(index) else { throw CocoaError(.fileReadCorruptFile) }
            tracker.selectedSampleID = index == 0 ? nil : tracker.samples[index].id
            try await Task.sleep(for: .milliseconds(400))
            try captureWindow(to: directory.appendingPathComponent(name + ".png"), options: .withoutOverwriting)
        }
    }

    @MainActor private func captureWindow(to output: URL, options: Data.WritingOptions) throws {
        let title = showReminderDemo ? "Charge reminder" : monitorDemo ? "Battery monitor" : "mac-unplugged"
        guard let view = NSApp.windows.first(where: { $0.title == title })?.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { throw CocoaError(.fileWriteUnknown) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        // AppKit caches translucent materials without the window behind them.
        // Composite over the effective system background for standalone PNGs.
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw CocoaError(.fileWriteUnknown) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            NSRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh).fill(using: .destinationOver)
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let png = bitmap.representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: output, options: options)
    }

}

private struct MenuPanel: View {
    let tracker: Tracker
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if tracker.demo { Label("Demo data", systemImage: "sparkles") }
            LiveStatus(reading: tracker.live, observedAt: tracker.observedAt)
            Divider()
            Button("Show Today") {
                tracker.page = .today
                openWindow(id: "history")
                NSApp.activate()
            }
            Button("Open Battery History") {
                tracker.page = .history
                openWindow(id: "history")
                NSApp.activate()
            }
            .keyboardShortcut("h")
            Button("Floating monitor") {
                openWindow(id: "monitor")
                NSApp.activate()
            }
            ReminderButton(tracker: tracker)
            Button("Settings…") {
                tracker.page = .settings
                openWindow(id: "history")
                NSApp.activate()
            }.keyboardShortcut(",", modifiers: .command)
            Button("Quit mac-unplugged") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(18)
        .frame(width: 285)
    }
}
