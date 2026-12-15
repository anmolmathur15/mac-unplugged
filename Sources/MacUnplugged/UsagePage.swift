import BatteryCore
import Charts
import SwiftUI

struct PeriodPicker: View {
    @Bindable var tracker: Tracker

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack { mode; Spacer(); dates }
            VStack(alignment: .leading, spacing: 10) { mode; dates }
        }
    }

    private var mode: some View {
        Picker("Period", selection: $tracker.period) {
            ForEach(Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented).labelsHidden().frame(width: 215)
    }

    private var dates: some View {
        HStack(spacing: 8) {
            Button("Previous", systemImage: "chevron.left") { tracker.shift(-1) }.labelStyle(.iconOnly)
            DatePicker("Period containing", selection: Binding(get: { tracker.date }, set: {
                tracker.selectedDay = Calendar.current.isDate($0, inSameDayAs: tracker.now) ? nil : $0
            }), in: ...tracker.now, displayedComponents: .date)
            .datePickerStyle(.field).labelsHidden().fixedSize()
            Button("Next", systemImage: "chevron.right") { tracker.shift(1) }.labelStyle(.iconOnly)
                .disabled(tracker.period.interval(containing: tracker.date).end > tracker.now)
            Button("Today") { tracker.selectedDay = nil; tracker.period = .day }
        }
    }
}

struct UsagePage: View {
    let tracker: Tracker
    @State private var exportError: String?
    @State private var metric = UsageMetric.drain

    var body: some View {
        PeriodPicker(tracker: tracker)
        if let report = tracker.report, report.usage.window == tracker.period.interval(containing: tracker.date) {
            let stats = report.usage
            HStack(spacing: 10) {
                SummaryTile(title: "Battery used", icon: "battery.50percent", value: lossLabel(stats.total),
                            foot: "\(brief(stats.total.batterySeconds)) unplugged", tint: DashboardStyle.coral)
                SummaryTile(title: "Screen on", icon: "display", value: screenTime(stats),
                            foot: timeDetail(stats), tint: DashboardStyle.slate)
                SummaryTile(title: "Screen off", icon: "moon", value: stats.on.seconds + stats.off.seconds > 0 ? brief(stats.off.seconds) : "—",
                            foot: "While awake", tint: DashboardStyle.slate)
            }
            UsagePlot(report: stats, period: tracker.period, metric: $metric)
            if stats.total.seconds > 0 {
                displaySummary(stats)
                measured(stats)
                applications(report)
            }
            HStack {
                Text("Dates use \(TimeZone.current.identifier). Each interval belongs to its end time.")
                    .foregroundStyle(DashboardStyle.muted).font(.caption)
                Spacer()
                Button("Export totals…") {
                    do { try tracker.exportReport(); exportError = nil }
                    catch { exportError = error.localizedDescription }
                }.disabled(stats.total.seconds == 0)
            }
            if let exportError { Text(exportError).foregroundStyle(DashboardStyle.coral) }
        } else if tracker.reportError == nil {
            ProgressView("Calculating usage…")
        }
    }

    private func displaySummary(_ report: UsageReport) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Screen & activity").font(.headline)
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 9) {
                GridRow {
                    Text("State").gridColumnAlignment(.leading)
                    Text("Observed")
                    Text("Unplugged")
                    Text("Used")
                    Text("Drain")
                }.foregroundStyle(DashboardStyle.muted).font(.caption)
                stateRow("Screen on", report.on)
                stateRow("Screen off", report.off)
                if report.unknown.seconds > 0 { stateRow("Unknown", report.unknown) }
                Divider()
                stateRow("Active", report.active)
                stateRow("Idle", report.idle)
            }
            .font(.callout.monospacedDigit())
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("Used = net drop in percentage points (pp) while unplugged. Drain includes all measured outward flow. Idle starts after 5 minutes without input. Activity overlaps display time. Changing or missing states stay unassigned.")
                .insightNote()
        }.dashboardSurface(padding: 17)
    }

    private func stateRow(_ title: String, _ usage: Usage) -> some View {
        GridRow {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
            Text(usage.seconds > 0 ? brief(usage.seconds) : "—")
            Text(usage.seconds > 0 ? brief(usage.batterySeconds) : "—")
            Text(lossLabel(usage))
            Text(usage.powerSeconds > 0 ? "\(number(usage.dischargeWh)) Wh" : "—")
        }.accessibilityElement(children: .combine)
    }

    private func measured(_ report: UsageReport) -> some View {
        let t = report.total
        return VStack(alignment: .leading, spacing: 12) {
            Text("Battery flow").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 121), spacing: 10, alignment: .leading)], spacing: 15) {
                BatteryMetric(title: "Energy in", value: t.powerSeconds > 0 ? "\(number(t.chargeWh)) Wh" : "—")
                BatteryMetric(title: "Energy out", value: t.powerSeconds > 0 ? "\(number(t.dischargeWh)) Wh" : "—")
                BatteryMetric(title: "Mean drain", value: power(t.drainW))
                BatteryMetric(title: "Charge", value: t.currentSeconds > 0 ? "\(number(t.chargeMAh)) mAh" : "—")
                BatteryMetric(title: "Discharge", value: t.currentSeconds > 0 ? "\(number(t.drainMAh)) mAh" : "—")
                BatteryMetric(title: "Mean current", value: t.meanMA.map { "\(signed($0)) mA" } ?? "—")
                BatteryMetric(title: "Unplugged rate", value: t.drainRate.map { "\(number($0)) pp/h" } ?? "—")
                BatteryMetric(title: "Sessions started", value: String(report.starts))
                BatteryMetric(title: "Peak temperature", value: report.temperatures.map { "\(number($0.upperBound)) °C" } ?? "—")
            }
            Divider()
            Text("Observed \(brief(t.seconds)) • Power \(brief(t.powerSeconds)) (\(number(t.powerSeconds / t.seconds * 100))%) • Current \(brief(t.currentSeconds)) (\(number(t.currentSeconds / t.seconds * 100))%)")
                .insightNote()
        }.dashboardSurface(padding: 17)
    }

    private func applications(_ report: ReportData) -> some View {
        let apps = report.usage.foreground.sorted { $0.value.seconds > $1.value.seconds }
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("App activity").font(.headline)
                Spacer()
                Button("Privacy settings") { tracker.page = .settings }.buttonStyle(.link)
            }
            if apps.isEmpty {
                Text(tracker.preferences.foreground ? "No stable foreground samples in this period." : "Enable foreground time in Settings to see app usage.").insightNote()
            }
            ForEach(apps.prefix(12), id: \.key) { name, usage in
                HStack {
                    Text(name).lineLimit(1)
                    Spacer()
                    Text(brief(usage.seconds)).monospacedDigit()
                    Text(usage.drainRate.map { "\(number($0)) pp/h" } ?? "—").frame(minWidth: 88, alignment: .trailing)
                }
                ProgressView(value: usage.seconds, total: max(1, apps.first?.value.seconds ?? 1)).tint(DashboardStyle.slate)
            }
            Text("Foreground time is sampled with the screen on. The rate covers all system activity during at least 10 unplugged minutes with this app in front.").insightNote()
            Divider()
            Text("Estimated process energy").font(.headline)
            ForEach(report.processes) { process in
                LabeledContent(process.name, value: "\(number(process.joules)) J").monospacedDigit()
            }
            Text(report.processes.isEmpty ? "No readable process deltas in this period." :
                "Readable task counters on battery, grouped by display name. Helpers can appear separately. These values cannot account for total system drain.").insightNote()
        }.dashboardSurface(padding: 17)
    }
}

extension Text {
    func insightNote() -> some View {
        self.font(.caption).foregroundStyle(DashboardStyle.muted).fixedSize(horizontal: false, vertical: true)
    }
}

private enum UsageMetric: String, CaseIterable {
    case drain = "Drain", charge = "Charge", screen = "Screen on", heat = "Peak temperature"
    var unit: String {
        switch self {
        case .drain, .charge: "Wh"
        case .screen: "h"
        case .heat: "°C"
        }
    }

    func value(_ bucket: UsageBucket) -> Double? {
        let t = bucket.totals
        switch self {
        case .drain: return t.powerSeconds > 0 ? t.dischargeWh : nil
        case .charge: return t.powerSeconds > 0 ? t.chargeWh : nil
        case .screen: return bucket.displaySeconds > 0 ? bucket.screenSeconds / 3600 : nil
        case .heat: return bucket.peakTemperature
        }
    }
}

private struct UsagePlot: View {
    let report: UsageReport
    let period: Period
    @Binding var metric: UsageMetric
    @State private var selection: Date?

    var body: some View {
        let range = report.window
        let color = metric == .screen || metric == .charge ? DashboardStyle.slate : DashboardStyle.coral
        let hourly = period == .day
        let hasData = report.buckets.contains { metric.value($0) != nil }
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("\(metric.rawValue) (\(metric.unit))").font(.headline)
                Spacer()
                Picker("Chart", selection: $metric) {
                    ForEach(UsageMetric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().fixedSize()
            }
            if hasData {
                Chart {
                    ForEach(report.buckets) { bucket in
                        if let value = metric.value(bucket) {
                            BarMark(x: .value("Time", bucket.start, unit: hourly ? .hour : .day),
                                    y: .value(metric.unit, value))
                                .cornerRadius(3).foregroundStyle(color)
                        }
                    }
                    if let selection { RuleMark(x: .value("Selected", selection)).foregroundStyle(.secondary) }
                }
                .chartXScale(domain: range.start...range.end)
                .chartXAxis {
                    AxisMarks(values: .stride(by: hourly ? .hour : .day, count: hourly ? 4 : period == .week ? 1 : 5)) {
                        if hourly { AxisValueLabel(format: .dateTime.hour()) }
                        else if period == .week { AxisValueLabel(format: .dateTime.weekday(.abbreviated)) }
                        else { AxisValueLabel(format: .dateTime.day()) }
                    }
                }
                .chartXSelection(value: $selection)
                .frame(height: 152)
                .accessibilityLabel("\(metric.rawValue) by \(hourly ? "hour" : "day"), \(metric.unit)")
                .onChange(of: range) { selection = nil }
            } else {
                ContentUnavailableView("No measurements", systemImage: "chart.bar",
                                       description: Text("Try a different period or metric.")).frame(height: 140)
            }
            if let selection, let bucket = report.buckets.last(where: { $0.start <= selection }) {
                Text("\(bucket.start.formatted(date: .abbreviated, time: hourly ? .shortened : .omitted)) · \(metric.value(bucket).map { "\(number($0)) \(metric.unit)" } ?? "No reading")").insightNote()
            } else {
                let start = range.start.formatted(date: .abbreviated, time: .omitted)
                let end = range.end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted)
                Text("\(hourly ? start : start + " – " + end) · \(brief(report.total.seconds)) observed").insightNote()
            }
        }.dashboardSurface(padding: 17)
    }
}
