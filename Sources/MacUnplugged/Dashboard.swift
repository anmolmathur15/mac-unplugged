import BatteryCore
import SwiftUI

struct Dashboard: View {
    @Bindable var tracker: Tracker
    @State private var visible = false
    @State private var visibility = NavigationSplitViewVisibility.all

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 18, weight: .bold)).foregroundStyle(DashboardStyle.signal)
                        .frame(width: 34, height: 34).background(DashboardStyle.ink, in: RoundedRectangle(cornerRadius: 10))
                    Text("Unplugged").font(.title2.bold()).tracking(-0.4)
                }
                .padding(.horizontal, 17).padding(.top, 14)
                List(selection: $tracker.page) {
                    Section {
                        ForEach([SectionPage.today, .usage, .performance, .health, .sleep]) { item in
                            destination(item)
                        }
                    }
                    Section {
                        destination(.history)
                        destination(.settings)
                    }
                }
                .listStyle(.sidebar)
                .accessibilityLabel("Battery navigation")
                if let health = tracker.health.last {
                    VStack(alignment: .leading, spacing: 7) {
                        Label("Maximum capacity", systemImage: "heart.fill")
                            .font(.caption).foregroundStyle(DashboardStyle.muted)
                        HStack(spacing: 10) {
                            GeometryReader { geo in
                                Capsule().fill(DashboardStyle.border)
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(DashboardStyle.slate)
                                            .frame(width: geo.size.width * min(1, max(0, health.capacity / 100)))
                                    }
                            }.frame(height: 6).accessibilityHidden(true)
                            Text("\(number(health.capacity))%").font(.headline.monospacedDigit())
                        }
                        Text(health.day).font(.caption2).foregroundStyle(DashboardStyle.muted)
                    }.padding(17)
                }
            }
            .background(tracker.preferences.appearance == .black ? Color.black : Color.clear)
            .navigationSplitViewColumnWidth(min: 177, ideal: 198, max: 228)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    header
                    if let issue = tracker.issue ?? tracker.reportError {
                        Label(issue, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(DashboardStyle.coral)
                    }
                    switch tracker.page {
                    case .today: TodayPage(tracker: tracker)
                    case .usage: UsagePage(tracker: tracker)
                    case .performance: PerformancePage(tracker: tracker)
                    case .health: HealthPage(tracker: tracker)
                    case .sleep: SleepPage(tracker: tracker)
                    case .history: HistoryPage(tracker: tracker)
                    case .settings: SettingsPage(tracker: tracker)
                    }
                }
                .frame(maxWidth: 930, alignment: .leading)
                .padding(.horizontal, 23).padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .id(tracker.page)
            .background(tracker.preferences.appearance == .black ? Color.black : DashboardStyle.canvas)
        }
        .background(WindowVisibility(visible: $visible))
        .onChange(of: visible) { tracker.dashboardChanged(visible: visible) }
        .onChange(of: tracker.page) { tracker.dashboardChanged(visible: visible) }
        .onDisappear { tracker.dashboardChanged(visible: false) }
        .task(id: visible || tracker.demo ? tracker.query : nil) {
            guard visible || tracker.demo else { return }
            await tracker.loadReport(tracker.query)
        }
    }

    private func destination(_ item: SectionPage) -> some View {
        Label {
            Text(item.rawValue).font(.body.weight(.medium))
        } icon: {
            Image(systemName: item.symbol)
                .foregroundStyle(item == tracker.page ? DashboardStyle.coral : DashboardStyle.slate)
        }
            .padding(.vertical, 6)
            .tag(item)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(tracker.page.rawValue)
                .font(.system(size: 32, weight: .bold)).tracking(-1)
                .accessibilityAddTraits(.isHeader)
            if tracker.demo {
                Label("Demo data", systemImage: "sparkles")
                    .font(.caption.weight(.medium)).foregroundStyle(DashboardStyle.coral)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(DashboardStyle.coral.opacity(0.10), in: Capsule())
            }
            Spacer()
            if tracker.page == .today {
                Text(tracker.now, format: .dateTime.weekday(.wide).month(.wide).day())
                    .foregroundStyle(DashboardStyle.muted).lineLimit(1).minimumScaleFactor(0.8)
            }
            ReminderButton(tracker: tracker)
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .controlSize(.large)
        }
    }
}

private struct HistoryPage: View {
    @Bindable var tracker: Tracker
    @State private var left = ""
    @State private var right = ""
    @State private var comparing = false
    @State private var viaService = false
    @State private var search = ""
    @State private var exportIssue: String?

    private var completed: [UnpluggedSession] { tracker.sessions.filter { $0.end != nil } }
    private struct Entry: Identifiable {
        let id: String
        let date: Date
        let end: Date?
        let kind: String
        var label: String {
            let time = end.map { duration($0.timeIntervalSince(date)) } ?? "In progress"
            return "\(kind) · \(stamp(date)) · \(time)"
        }
    }

    private var entries: [Entry] {
        let plugged = tracker.connectedSessions.map { Entry(id: $0.id, date: $0.start, end: $0.end, kind: "Connected") }
        let battery = tracker.sessions.map { Entry(id: $0.id, date: $0.start, end: $0.end, kind: "Unplugged") }
        return (plugged + battery).sorted { $0.date > $1.date }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if !entries.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(DashboardStyle.muted)
                        TextField("Filter loaded sessions by date, time or power source", text: $search)
                            .textFieldStyle(.plain)
                        if !search.isEmpty {
                            Button("Clear", systemImage: "xmark.circle.fill") { search = "" }.labelStyle(.iconOnly).buttonStyle(.plain)
                        }
                        if max(tracker.connectedSessions.count, tracker.sessions.count) >= tracker.historyLimit {
                            Button("Load older") { tracker.loadOlder() }
                        }
                    }
                    let matches = entries.filter { search.isEmpty || $0.label.localizedCaseInsensitiveContains(search) }
                    if matches.isEmpty {
                        Text("No matching sessions. Try a different date or load older history.")
                    } else {
                        Picker("Session", selection: $tracker.selected) {
                            if !matches.contains(where: { $0.id == tracker.selected }) {
                                Text("Choose a match").tag(String?.none)
                            }
                            ForEach(matches) { entry in
                                Text(entry.label).tag(Optional(entry.id))
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }
                .dashboardSurface()
            }
            if let exportIssue { Text(exportIssue).foregroundStyle(DashboardStyle.coral) }
            if search.isEmpty || entries.contains(where: { $0.id == tracker.selected && $0.label.localizedCaseInsensitiveContains(search) }) {
                SessionDetail(tracker: tracker, export: export)
            }
            if completed.count >= 2 && tracker.connected == nil {
                comparisonSection
            }
        }
        .onChange(of: tracker.selected) { exportIssue = nil }
        .onDisappear { tracker.comparison = nil; tracker.comparisonIssue = nil }
    }

    private func export() {
        exportIssue = nil
        do { try tracker.exportIntervals() }
        catch { exportIssue = error.localizedDescription }
    }

    private var comparisonSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Compare completed sessions")
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    sessionPicker("First", selection: $left)
                    sessionPicker("Second", selection: $right)
                    compareButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    sessionPicker("First", selection: $left)
                    sessionPicker("Second", selection: $right)
                    compareButton
                }
            }
            if !tracker.demo {
                Toggle("Use optional local Node service", isOn: $viaService)
                    .disabled(comparing)
                    .font(.callout)
            }
            if comparing {
                ProgressView("Comparing sessions")
                    .controlSize(.small)
            }
            if let result = tracker.comparison {
                Divider()
                HStack(alignment: .top, spacing: 24) {
                    comparisonSummary("First session", result.left)
                    comparisonSummary("Second session", result.right)
                }
            }
            if let error = tracker.comparisonIssue {
                Text(error).foregroundStyle(DashboardStyle.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardSurface()
        .onChange(of: left) { tracker.comparison = nil; tracker.comparisonIssue = nil }
        .onChange(of: right) { tracker.comparison = nil; tracker.comparisonIssue = nil }
    }

    private var compareButton: some View {
        Button("Compare") {
            comparing = true
            Task {
                await tracker.compare(left, right, viaService: viaService)
                comparing = false
            }
        }
        .disabled(comparing || left.isEmpty || right.isEmpty || left == right)
    }

    private func sessionPicker(_ title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            Text("Choose a session").tag("")
            ForEach(completed) { session in
                Text(session.start, format: .dateTime.month().day().hour().minute()).tag(session.id)
            }
        }
        .disabled(comparing)
    }

    private func comparisonSummary(_ title: String, _ summary: Comparison.Summary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(duration(summary.durationSeconds))
            Text("\(number(summary.chargeLost)) percentage points lost")
            Text(summary.averageDischargeWatts.map { "\(number($0)) W average discharge" } ?? "Power unavailable")
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
