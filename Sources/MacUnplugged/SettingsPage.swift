import BatteryCore
import SwiftUI

struct SettingsPage: View {
    let tracker: Tracker
    @Environment(\.openWindow) private var openWindow
    @State private var deletion: Removal?
    @State private var cutoff = Calendar.current.date(byAdding: .month, value: -3, to: Date()) ?? Date()
    @State private var feedback: String?

    private enum Removal: String, Identifiable {
        case sessions = "Delete older history"
        case names = "Clear foreground history"
        var id: String { rawValue }
    }

    var body: some View {
        @Bindable var preferences = tracker.preferences
        VStack(alignment: .leading, spacing: 16) {
            group("Appearance", "circle.lefthalf.filled") {
                Picker("Theme", selection: $preferences.appearance) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Toggle("Show introduction on Today", isOn: $preferences.tips)
            }
            group("Menu bar & reminders", "bell") {
                Toggle("Include battery power in the menu bar", isOn: $preferences.menuWatts)
                HStack {
                    Text("Charge target and percentage display")
                    Spacer()
                    ReminderButton(tracker: tracker)
                }
                Text("A charge reminder can notify you to unplug. Charging stays under macOS control.").insightNote()
            }
            group("Floating monitor", "rectangle.on.rectangle") {
                Toggle("Show CPU activity per core", isOn: $preferences.showCPU)
                Toggle("Show CPU use of the frontmost app", isOn: $preferences.showTaskCPU)
                Text("The panel updates while visible. CPU readings stay in memory and reset on sleep.").insightNote()
                Button("Open floating monitor") { openWindow(id: "monitor") }
            }
            group("Activity & privacy", "hand.raised") {
                Toggle("Record foreground app time", isOn: $preferences.foreground)
                Text("Save the frontmost app name with screen-on samples. Turning this off stops future collection. No window titles or input are saved. Unplugged task energy is recorded separately by process name.").insightNote()
                Button("Clear foreground history…") { deletion = .names }
                Divider()
                Text("History stays on this Mac until you remove it. Exports include time data. Comparisons run in the app unless you select the local service.").insightNote()
                HStack {
                    DatePicker("Remove history before", selection: $cutoff, in: ...tracker.now, displayedComponents: .date)
                    Spacer()
                    Button("Review deletion…") { deletion = .sessions }
                }
                if let feedback { Text(feedback).font(.callout).textSelection(.enabled) }
            }
        }
        .toggleStyle(.switch)
        .alert(item: $deletion) { kind in
            let day = Calendar.current.startOfDay(for: cutoff)
            let message = kind == .names ?
                "This removes saved foreground names and turns off foreground tracking. Process energy remains." :
                "Permanently remove closed sessions, health days and sleep records ending before \(day.formatted(date: .long, time: .omitted)). Active and boundary-spanning sessions stay intact."
            return Alert(title: Text(kind.rawValue + "?"), message: Text(message),
                         primaryButton: .destructive(Text(kind.rawValue)) {
                do {
                    if kind == .names { try tracker.forgetActivity() }
                    else { try tracker.removeOldHistory(before: day) }
                    feedback = kind == .names ? "Foreground history cleared." : "Older history removed."
                } catch { feedback = error.localizedDescription }
            }, secondaryButton: .cancel())
        }
    }

    private func group<Content: View>(_ title: String, _ symbol: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: symbol).font(.headline).foregroundStyle(DashboardStyle.slate)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading).dashboardSurface(padding: 17)
    }
}
