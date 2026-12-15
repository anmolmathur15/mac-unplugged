import AppKit
import BatteryCore
import CBatteryProcess
import SwiftUI

struct FloatingMonitor: View {
    let tracker: Tracker
    @State private var visible = false
    @State private var meter = CPUMeter()
    @State private var now = Date()
    @State private var sleeping = false

    private struct Options: Equatable {
        let active: Bool
        let cores: Bool
        let task: Bool
    }

    private var options: Options {
        Options(active: visible && !sleeping && !tracker.demo,
                cores: tracker.preferences.showCPU, task: tracker.preferences.showTaskCPU)
    }

    private var reading: BatteryReadingValue? {
        guard let date = tracker.observedAt, tracker.demo || (-1...90).contains(now.timeIntervalSince(date)) else {
            return nil
        }
        return tracker.live
    }

    var body: some View {
        let config = options
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                current
                if config.cores { processorGrid }
                if config.task { taskRow }
            }
            .padding(12)
        }
        .background(DashboardStyle.canvas)
        .frame(minWidth: 280, minHeight: 220)
        .background(WindowVisibility(visible: $visible))
        .onChange(of: tracker.observedAt) { now = Date() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
            sleeping = true
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            sleeping = false
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)) { _ in
            // Even A → B → A between two samples invalidates the foreground interval.
            if config.active && config.task { meter.resetTask() }
        }
        .task(id: config) {
            meter = CPUMeter()
            guard config.active else { return }
            while !Task.isCancelled {
                now = Date()
                if config.cores || config.task {
                    meter.refresh(cores: config.cores, task: config.task)
                }
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
    }

    private var current: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Battery current", systemImage: "bolt.fill")
                Spacer()
                if tracker.demo { Text("Demo data").foregroundStyle(DashboardStyle.signal) }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(DashboardStyle.mist)
            Text(reading?.currentMA.map { "\(signed($0)) mA" } ?? "Unavailable")
                .font(.system(.title, design: .rounded).weight(.semibold))
            HStack {
                Text(power(reading?.watts))
                Spacer()
                Text(reading?.voltageV.map { "\(number($0)) V" } ?? "Voltage unavailable")
            }
            .font(.callout)
            .foregroundStyle(DashboardStyle.mist)
        }
        .monospacedDigit()
        .foregroundStyle(DashboardStyle.ivory)
        .padding(12)
        .background(DashboardStyle.ink, in: RoundedRectangle(cornerRadius: 13))
    }

    private var processorGrid: some View {
        let percentages: [Double?] = tracker.demo ? [18, 35, 29, 11, 42, 64, 28, 12] : meter.perCore
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Logical CPUs", systemImage: "cpu")
                Spacer()
                Text("30 s sample").foregroundStyle(DashboardStyle.muted)
            }
            .font(.caption.weight(.semibold))
            if percentages.isEmpty {
                Text(meter.waitingForCores ? "Collecting the first interval…" : "CPU readings unavailable")
                    .font(.caption).foregroundStyle(DashboardStyle.muted)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 6)], spacing: 6) {
                ForEach(percentages.indices, id: \.self) { index in
                    let percent = percentages[index]
                    let text = percent.map { "\(Int($0.rounded()))%" } ?? "—"
                    Text(text)
                        .font(.caption.monospacedDigit().weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 22)
                        .background(alignment: .leading) {
                            GeometryReader { proxy in
                                Rectangle().fill(DashboardStyle.slate.opacity(0.35))
                                    .frame(width: proxy.size.width * (percent ?? 0) / 100)
                            }
                        }
                        .background(DashboardStyle.panel)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .accessibilityLabel("Logical CPU \(index + 1)")
                        .accessibilityValue(percent == nil ? "Unavailable" : text)
                        .help("Logical CPU \(index + 1) · \(text)")
                }
            }
        }
    }

    private var taskRow: some View {
        let name = tracker.demo ? "Example Editor" : meter.taskName
        let value = tracker.demo ? 24.7 : meter.taskPercent
        return VStack(alignment: .leading, spacing: 4) {
            Divider()
            HStack {
                Text(name ?? "Foreground process").lineLimit(1)
                Spacer()
                Text(value.map { "\(number($0))%" } ?? (meter.waitingForTask ? "Sampling…" : "Unavailable"))
                    .monospacedDigit()
            }
            .font(.callout.weight(.medium))
            Text("Foreground CPU · 100% equals one logical CPU")
                .font(.caption).foregroundStyle(DashboardStyle.muted)
        }
    }
}

private struct CPUMeter {
    private var ticks: [MonitorCoreTicks] = []
    private var task: (pid: pid_t, ticks: MonitorTaskTicks)?
    private var lastDate: Date?
    private(set) var perCore: [Double?] = []
    private(set) var taskName: String?
    private(set) var taskPercent: Double?
    var waitingForCores: Bool { !ticks.isEmpty && perCore.isEmpty }
    var waitingForTask: Bool { task != nil && taskPercent == nil }

    mutating func resetTask() {
        task = nil
        taskPercent = nil
        taskName = nil
    }

    @MainActor mutating func refresh(cores: Bool, task includeTask: Bool) {
        let date = Date()
        if let lastDate, !(1...90).contains(date.timeIntervalSince(lastDate)) { self = CPUMeter() }
        lastDate = date
        if cores {
            var next = [MonitorCoreTicks](repeating: MonitorCoreTicks(), count: 256)
            let count = next.withUnsafeMutableBufferPointer { monitor_core_ticks($0.baseAddress, $0.count) }
            next.removeLast(next.count - count)
            perCore = ticks.count == count ? zip(ticks, next).map(Self.busyPercent) : []
            ticks = next
        }
        guard includeTask else { return }
        var sample = MonitorTaskTicks()
        guard let app = NSWorkspace.shared.frontmostApplication,
              monitor_task_ticks(app.processIdentifier, &sample) != 0,
              !app.isTerminated else { resetTask(); return }
        let previous = task
        taskName = app.localizedName
        task = (app.processIdentifier, sample)
        taskPercent = nil
        guard let previous, previous.pid == app.processIdentifier,
              previous.ticks.start == sample.start, sample.total >= previous.ticks.total,
              sample.time > previous.ticks.time else { return }
        let elapsed = Double(sample.time - previous.ticks.time)
        taskPercent = Double(sample.total - previous.ticks.total) / elapsed * 100
    }

    static func busyPercent(_ a: MonitorCoreTicks, _ b: MonitorCoreTicks) -> Double? {
        guard a.user <= b.user, a.system <= b.system, a.nice <= b.nice, a.idle <= b.idle else { return nil }
        let busy = Double(b.user - a.user) + Double(b.system - a.system) + Double(b.nice - a.nice)
        let total = busy + Double(b.idle - a.idle)
        return total > 0 ? 100 * busy / total : nil
    }
}

/// A SwiftUI window can stay mounted when closed, minimized or fully covered.
struct WindowVisibility: NSViewRepresentable {
    @Binding var visible: Bool

    func makeNSView(context: Context) -> Observer {
        let view = Observer()
        view.publish = { visible = $0 }
        return view
    }

    func updateNSView(_ view: Observer, context: Context) {}

    final class Observer: NSView {
        var publish: ((Bool) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            if let window {
                center.addObserver(self, selector: #selector(update), name: NSWindow.didChangeOcclusionStateNotification,
                                   object: window)
            }
            update()
        }

        @objc private func update() {
            Task { @MainActor [weak self] in
                guard let self else { return }
                publish?(window?.occlusionState.contains(.visible) == true)
            }
        }
    }
}
