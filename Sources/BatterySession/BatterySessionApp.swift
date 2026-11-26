import AppKit
import BatteryCore
import Charts
import SwiftUI

@main
enum Entry {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--probe") {
            let monitor = BatteryMonitor()
            if let value = monitor.read() {
                print("Charge: \(value.charge)% · External power: \(value.external) · Charging: \(value.charging)")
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
                print("Probe registered process work: \(processes.contains { $0.name == "BatterySession" })")
            } else {
                print("No internal battery detected.")
            }
            return
        }
        BatterySessionApp.main()
    }
}

@MainActor
final class TrackingLifecycle: NSObject, NSApplicationDelegate {
    let tracker = Tracker(demo: CommandLine.arguments.contains("--demo") || CommandLine.arguments.contains("--demo-screenshot"))
    private var sampling: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        guard !tracker.demo else { return }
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

    @objc private func sleep(_ notification: Notification) { tracker.sleep() }

    @objc private func wake(_ notification: Notification) {
        tracker.wake()
        Task { await tracker.capture() }
    }
}

struct BatterySessionApp: App {
    @NSApplicationDelegateAdaptor(TrackingLifecycle.self) private var lifecycle
    private var tracker: Tracker { lifecycle.tracker }

    var body: some Scene {
        MenuBarExtra {
            MenuPanel(tracker: tracker)
        } label: {
            Label(tracker.live.map { "\(Int($0.charge.rounded()))%" } ?? "Battery",
                  systemImage: tracker.symbol)
        }
        .menuBarExtraStyle(.window)

        Window("Battery Session", id: "history") {
            Dashboard(tracker: tracker)
                .frame(minWidth: 720, minHeight: 540)
                .task { await captureDemoIfRequested() }
        }
        .defaultSize(width: 940, height: 840)
        .defaultLaunchBehavior(tracker.demo ? .presented : .suppressed)
    }

    @MainActor private func captureDemoIfRequested() async {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--demo-screenshot"), arguments.indices.contains(flag + 1)
        else { return }
        do {
            try await Task.sleep(for: .milliseconds(750))
            guard let view = NSApp.windows.first(where: { $0.title == "Battery Session" })?.contentView,
                  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            else { throw CocoaError(.fileWriteUnknown) }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:])
            else { throw CocoaError(.fileWriteUnknown) }
            try png.write(to: URL(fileURLWithPath: arguments[flag + 1]), options: .atomic)
            NSApp.terminate(nil)
        } catch {
            if !Task.isCancelled {
                FileHandle.standardError.write(Data("Demo screenshot failed: \(error)\n".utf8))
                exit(1)
            }
        }
    }

}

private struct MenuPanel: View {
    let tracker: Tracker
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LiveStatus(reading: tracker.live)
            Divider()
            Button("Open Battery History") {
                openWindow(id: "history")
                NSApp.activate()
            }
            .keyboardShortcut("h")
            Button("Quit Battery Session") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(18)
        .frame(width: 285)
    }
}

private struct LiveStatus: View {
    let reading: BatteryReadingValue?

    var body: some View {
        if let reading {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(reading.charge.formatted(.number.precision(.fractionLength(0))))%")
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                Text(reading.external ? "External power" : "On battery")
                    + Text(" · " + (reading.charging ? "Charging" : reading.external ? "Not charging" : "Discharging"))
                if let watts = reading.watts {
                    Text("Battery power: \(watts.formatted(.number.sign(strategy: .always()).precision(.fractionLength(1)))) W")
                        .foregroundStyle(.secondary)
                }
                if reading.charging || !reading.external || (reading.watts ?? 0) < 0 {
                    let label = reading.charging ? "Time to full" : "Time remaining"
                    Text("\(label): \(reading.minutes.map { duration(Double($0) * 60) } ?? "Calculating")")
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            Text("No battery reading available")
                .foregroundStyle(.secondary)
        }
    }
}

private struct Dashboard: View {
    @Bindable var tracker: Tracker
    @State private var left = ""
    @State private var right = ""
    @State private var comparing = false
    @State private var exportIssue: String?

    private var completed: [BatterySessionRecord] { tracker.sessions.filter { $0.end != nil } }

    var body: some View {
        NavigationSplitView {
            List(selection: $tracker.selected) {
                Section("Unplugged sessions") {
                    ForEach(tracker.sessions) { session in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(session.start, format: .dateTime.month().day().hour().minute())
                            Text(session.end.map { duration($0.timeIntervalSince(session.start)) } ?? "In progress")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .tag(session.id)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 155, ideal: 190)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if tracker.demo { Label("Demo data", systemImage: "sparkles").foregroundStyle(.secondary) }
                    liveSection
                    Divider()
                    sessionSection
                    if completed.count >= 2 && !tracker.demo {
                        Divider()
                        comparisonSection
                    }
                    if let issue = tracker.issue ?? exportIssue {
                        Label(issue, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
                .frame(maxWidth: 900, alignment: .leading)
                .padding(24)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private var liveSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Battery overview").font(.title2.bold())
            HStack(alignment: .top, spacing: 28) {
                LiveStatus(reading: tracker.live)
                VStack(alignment: .leading, spacing: 6) {
                    if let latest = tracker.health.last {
                        Text("Maximum capacity: \(latest.capacity.formatted())%")
                    }
                    if let live = tracker.live {
                        if let cycles = live.cycles { Text("Cycle count: \(cycles)") }
                        if let capacity = live.capacityMAh { Text("Full charge capacity: \(capacity) mAh") }
                        if let temperature = live.temperatureC {
                            Text("Temperature: \(temperature.formatted(.number.precision(.fractionLength(1)))) °C")
                        }
                    }
                }
            }
            if tracker.health.count > 1 {
                Chart(tracker.health) { entry in
                    LineMark(x: .value("Day", entry.day), y: .value("Maximum capacity", entry.capacity))
                    PointMark(x: .value("Day", entry.day), y: .value("Maximum capacity", entry.capacity))
                }
                .chartXAxis(.hidden)
                .chartYScale(domain: healthDomain)
                .frame(height: 55)
                .accessibilityLabel("Maximum capacity history")
            }
        }
    }

    private var healthDomain: ClosedRange<Double> {
        let low = tracker.health.map(\.capacity).min() ?? 90
        let high = tracker.health.map(\.capacity).max() ?? 100
        return (low - 1)...(high + 1)
    }

    private var sessionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Session activity").font(.title2.bold())
                Spacer()
                if tracker.selected != nil {
                    Button("Export intervals…") {
                        exportIssue = nil
                        do { try tracker.exportIntervals() }
                        catch { exportIssue = error.localizedDescription }
                    }
                }
            }
            if tracker.samples.isEmpty {
                Text("Unplug your Mac to start a session.").foregroundStyle(.secondary)
            } else {
                if let average = tracker.energy.averageWatts {
                    Text("\(number(average)) W average discharge · \(number(tracker.energy.wattHours)) Wh measured")
                        .foregroundStyle(.secondary)
                }
                chart("Charge (%)", color: .green, domain: 0...100, value: { $0.charge })
                chart("Battery power (W)", color: .blue, domain: nil, value: { $0.watts })
                Text("Estimated process energy").font(.headline)
                Picker("Interval", selection: $tracker.selectedSampleID) {
                    Text("Entire session").tag(Int64?.none)
                    ForEach(tracker.samples.dropFirst()) { sample in
                        Text(sample.date, format: .dateTime.hour().minute().second()).tag(Optional(sample.id))
                    }
                }
                .frame(maxWidth: 300, alignment: .leading)
                if let id = tracker.selectedSampleID, let sample = tracker.samples.first(where: { $0.id == id }),
                   let watts = sample.watts {
                    Text("Battery power at interval end: \(number(watts)) W").foregroundStyle(.secondary)
                }
                if tracker.ranked.isEmpty {
                    Text("Process estimates appear after two readable samples.").foregroundStyle(.secondary)
                }
                ForEach(tracker.ranked) { entry in
                    LabeledContent(entry.name, value: "\(number(entry.joules)) J")
                }
                Text("Process estimates cover readable tasks and include CPU activity. Display and other system draw are reflected in battery power.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func chart(_ label: String, color: Color, domain: ClosedRange<Double>?,
                       value: (BatterySample) -> Double?) -> some View {
        let points = PlotPoint.make(from: tracker.samples, value: value)
        let lower = points.map(\.value).min() ?? -1
        let upper = points.map(\.value).max() ?? 1
        let yDomain = domain ?? (min(-1, lower - 0.1)...max(1, upper + 0.1))
        let selectedDate = tracker.samples.first { $0.id == tracker.selectedSampleID }?.date
        return Chart {
            ForEach(points) { point in
                LineMark(x: .value("Time", point.sample.date), y: .value(label, point.value),
                     series: .value("Segment", point.segment))
                .foregroundStyle(color)
            PointMark(x: .value("Time", point.sample.date), y: .value(label, point.value))
                .foregroundStyle(color)
                    .symbolSize(9)
            }
            if let selectedDate {
                RuleMark(x: .value("Selected interval", selectedDate))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(dash: [4, 3]))
            }
        }
        .chartYScale(domain: yDomain)
        .chartYAxisLabel(label)
        .frame(height: 88)
        .accessibilityLabel(label)
    }

    private var comparisonSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Compare completed sessions").font(.title2.bold())
            HStack {
                sessionPicker("First", selection: $left)
                sessionPicker("Second", selection: $right)
                Button("Compare") {
                    comparing = true
                    Task {
                        await tracker.compare(left, right)
                        comparing = false
                    }
                }
                .disabled(comparing || left.isEmpty || right.isEmpty || left == right)
            }
            if comparing { ProgressView().controlSize(.small) }
            if let result = tracker.comparison {
                HStack(alignment: .top, spacing: 24) {
                    comparisonSummary("First session", result.left)
                    comparisonSummary("Second session", result.right)
                }
            }
            if let error = tracker.comparisonIssue { Text(error).foregroundStyle(.secondary) }
        }
        .onChange(of: left) { tracker.comparison = nil; tracker.comparisonIssue = nil }
        .onChange(of: right) { tracker.comparison = nil; tracker.comparisonIssue = nil }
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
    }
}

private struct PlotPoint: Identifiable {
    var id: Int64 { sample.id }
    let sample: BatterySample
    let value: Double
    let segment: Int

    static func make(from samples: [BatterySample], value: (BatterySample) -> Double?) -> [Self] {
        var segment = 0
        var last: Date?
        var points: [Self] = []
        for sample in samples {
            guard let reading = value(sample) else { last = nil; continue }
            if last.map({ sample.date.timeIntervalSince($0) > 90 }) != false { segment += 1 }
            points.append(Self(sample: sample, value: reading, segment: segment))
            last = sample.date
        }
        return points
    }
}

private func number(_ number: Double) -> String {
    number.formatted(.number.precision(.fractionLength(0...2)))
}

private func duration(_ seconds: Double) -> String {
    Duration.seconds(max(0, seconds)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
}
