import AppKit
import BatteryCore
import SwiftUI

struct ReminderButton: View {
    let tracker: Tracker
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let prefs = tracker.reminders.preferences
        Button {
            openWindow(id: "reminders")
            NSApp.activate()
        } label: {
            let unavailable = tracker.reminders.storageError != nil ||
                tracker.reminders.access == .denied || tracker.reminders.access == .unavailable
            if prefs.enabled && unavailable {
                Label("Reminder paused", systemImage: "bell.slash")
            } else if prefs.enabled && tracker.reminders.access == .undetermined {
                Label(tracker.reminders.asking ? "Checking access…" : "Permission needed", systemImage: "bell.badge")
            } else {
                Label(prefs.enabled ? "Reminder · \(prefs.target)%" : "Charge reminder",
                      systemImage: prefs.enabled ? "bell.fill" : "bell")
            }
        }
        .help("Configure the charge target and menu bar")
    }
}

struct ReminderSettings: View {
    @Bindable var reminders: ChargeReminders
    let demo: Bool
    @Environment(\.scenePhase) private var phase
    @State private var preview: String?
    @State private var editingTarget: Int?
    private var target: Int { editingTarget ?? reminders.preferences.target }
    private let accent = Color(red: 0.79, green: 0.23, blue: 0.19)

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    VStack(alignment: .leading, spacing: 12) {
                        row("Notify at target", symbol: "bell") {
                            Toggle("Notify at target", isOn: Binding(
                                get: { reminders.preferences.enabled },
                                set: { enabled in Task { await reminders.setEnabled(enabled) } }
                            ))
                            .labelsHidden()
                            .disabled(reminders.asking)
                            .accessibilityHint("Requests notification permission when first enabled.")
                        }
                        HStack(spacing: 12) {
                            Text("Charge target")
                            Slider(value: Binding(get: { Double(target) }, set: { value in
                                let level = Int(value.rounded())
                                if editingTarget != nil { editingTarget = level }
                                else { reminders.preferences.target = level }
                            }), in: 1...100) { editing in
                                if editing { editingTarget = reminders.preferences.target }
                                else if let level = editingTarget {
                                    reminders.preferences.target = level
                                    editingTarget = nil
                                }
                            }
                                .accessibilityLabel("Charge target")
                                .accessibilityValue("\(target) percent")
                            Text("\(target)%").monospacedDigit().frame(width: 44, alignment: .trailing)
                            Stepper("Charge target", value: $reminders.preferences.target, in: 1...100)
                                .labelsHidden().accessibilityValue("\(target) percent")
                        }
                        Divider()
                        row("Play a sound", symbol: "speaker.wave.2") {
                            Toggle("Play a sound", isOn: $reminders.preferences.sound).labelsHidden()
                        }
                        permission
                        note("Once per connection, when charge rises from below the target. Charging continues normally.")
                    }
                    .dashboardSurface()
                    VStack(alignment: .leading, spacing: 10) {
                        row("Quiet hours", symbol: "moon") {
                            Toggle("Quiet hours", isOn: $reminders.preferences.quietEnabled).labelsHidden()
                        }
                        if reminders.preferences.quietEnabled {
                            HStack {
                                DatePicker("From", selection: time($reminders.preferences.quietStart), displayedComponents: .hourAndMinute)
                                    .fixedSize()
                                Spacer()
                                DatePicker("Until", selection: time($reminders.preferences.quietEnd), displayedComponents: .hourAndMinute)
                                    .fixedSize()
                            }
                            note(reminders.preferences.quietStart == reminders.preferences.quietEnd
                                 ? "Matching times silence reminders all day."
                                 : "Local time. Skipped reminders won’t be sent later.")
                        }
                    }
                    .dashboardSurface()
                    VStack(alignment: .leading, spacing: 10) {
                        row("Show percentage in menu bar", symbol: "menubar.rectangle") {
                            Toggle("Show percentage in menu bar", isOn: $reminders.preferences.showPercentage).labelsHidden()
                        }
                        note(batteryGuidance)
                    }
                    .dashboardSurface()
                    if demo {
                        Button("Preview target crossing") { previewCrossing() }
                            .buttonStyle(.borderedProminent)
                        if let preview { Text(preview).font(.callout) }
                        note("Preview uses simulated permission. Demo changes stay in memory.")
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(DashboardStyle.canvas)
            .toggleStyle(.switch)
            .tint(accent)
        }
        .frame(minWidth: 475, idealWidth: 510, minHeight: 460, idealHeight: 710)
        .task {
            await reminders.refreshAccess()
            if demo && CommandLine.arguments.contains("--demo-preview") { previewCrossing() }
        }
        .onChange(of: phase) { _, value in
            if value == .active { Task { await reminders.refreshAccess() } }
        }
        .onChange(of: reminders.preferences) { preview = nil }
    }

    private func row<Control: View>(_ label: String, symbol: String,
                                    @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Image(systemName: symbol).frame(width: 20).foregroundStyle(DashboardStyle.coral).accessibilityHidden(true)
            Text(label).font(.headline).accessibilityHidden(true)
            Spacer()
            control()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(DashboardStyle.muted).fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Label(demo ? "DEMO DATA" : "MAC-UNPLUGGED", systemImage: "bolt.fill")
                    .font(.caption.bold()).tracking(1.3).foregroundStyle(.white.opacity(0.75))
                Text("Charge reminder").font(.system(size: 26, weight: .bold, design: .rounded))
            }
            Spacer()
            Text("\(target)%")
                .font(.system(size: 31, weight: .bold, design: .rounded)).monospacedDigit()
                .padding(.horizontal, 18).padding(.vertical, 7)
                .foregroundStyle(.black).background(Color(red: 1, green: 0.49, blue: 0.40), in: Capsule())
        }
        .foregroundStyle(.white)
        .padding(22)
        .background(DashboardStyle.ink)
    }

    @ViewBuilder private var permission: some View {
        if let error = reminders.storageError {
            Label(error, systemImage: "exclamationmark.triangle")
        }
        if reminders.preferences.enabled {
            if reminders.asking {
                Text("Checking notification access…")
            } else if demo && reminders.access != .denied {
                Label("Demo only · No notifications sent", systemImage: "sparkles")
            } else {
                switch reminders.access {
                case .authorized:
                    Label("Notifications allowed", systemImage: "checkmark.circle")
                case .undetermined:
                    Button("Allow notifications…") { Task { await reminders.setEnabled(true) } }
                case .denied:
                    Text(demo
                         ? "Simulated denial. In live mode, use System Settings → Notifications to allow reminders. Recording continues."
                         : "Allow mac-unplugged in System Settings → Notifications. Recording continues while alerts are off.")
                    HStack {
                        if !demo {
                            Button("Open System Settings") {
                                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
                            }
                        }
                        Button("Check again") { Task { await reminders.refreshAccess() } }
                    }
                case .unavailable:
                    Text("Notification access unavailable. Run the packaged app and check System Settings → Notifications.")
                }
            }
            if let message = reminders.message { Text(message).font(.callout) }
        }
    }

    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        // Use a fixed local day to avoid DST gaps on the day of editing.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let base = calendar.date(from: DateComponents(year: 2024, month: 1, day: 15)) ?? Date()
        return Binding(get: { base.addingTimeInterval(Double(minutes.wrappedValue * 60)) }, set: { date in
            minutes.wrappedValue = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        })
    }

    private var batteryGuidance: String {
        #if arch(arm64)
        if #available(macOS 26.4, *) {
            return "For Apple’s Charge Limit, open System Settings → Battery → Charging. macOS controls the limit."
        }
        #endif
        return "Manage Optimized Battery Charging in System Settings → Battery, where supported."
    }

    private func previewCrossing() {
        let target = reminders.preferences.target
        let notifier = PreviewNotifier(reminders.access)
        let model = ChargeReminders(notifier: notifier)
        model.preferences = reminders.preferences
        let now = Date()
        Task {
            for offset in [-1, 0] {
                let reading = BatteryReadingValue(charge: Double(target + offset), source: .external, charging: true)
                await model.observe(reading, at: now.addingTimeInterval(Double(offset * 30)))?.value
            }
            guard reminders.preferences == model.preferences else { return }
            if !model.preferences.enabled {
                preview = "Reminders are off. Enable them to preview a crossing."
            } else {
                preview = notifier.previewBody ?? model.message ?? "Notification access is off."
            }
        }
    }
}
