import BatteryCore
import Charts
import SwiftUI

struct TodayPage: View {
    let tracker: Tracker

    var body: some View {
        ChargeCard(reading: tracker.live, observedAt: tracker.observedAt)
        if let report = tracker.report {
            let today = report.today
            let estimate = tracker.hasFreshReading && tracker.live?.source == .battery ? report.performance.minutesToEmpty : nil
            let modeled = tracker.hasFreshReading ? report.performance.mixed.remainingMinutes : nil
            let os = tracker.live?.source == .battery && tracker.live?.charging == false ? tracker.live?.minutes.map(Double.init) : nil
            let remaining = estimate ?? modeled ?? os
            let source = estimate != nil ? "At recent drain rate" : modeled != nil ? "At typical battery use" : os != nil ? "macOS estimate" : tracker.live == nil ? "No current reading" : "Learning your usage"
            HStack(spacing: 11) {
                SummaryTile(title: "Screen on", icon: "display", value: screenTime(today),
                            foot: timeDetail(today), tint: DashboardStyle.slate)
                SummaryTile(title: "Battery used", icon: "battery.50percent",
                            value: today.total.batterySeconds > 0 ? "\(number(today.total.loss)) pp" : "—",
                            foot: today.total.batterySeconds > 0 ? "\(brief(today.total.batterySeconds)) unplugged" : "No discharge history",
                            tint: DashboardStyle.coral)
                SummaryTile(title: "Projected life", icon: "hourglass",
                            value: remaining.map { brief($0 * 60) } ?? "—", foot: source, tint: DashboardStyle.slate)
            }
            DayPlot(points: report.recent, report: today)
            HStack(alignment: .center, spacing: 18) {
                BatteryMetric(title: "Screen-on drain", value: lossLabel(today.on))
                BatteryMetric(title: "Screen-off drain", value: lossLabel(today.off))
                BatteryMetric(title: "Charge added", value: today.total.seconds > today.total.batterySeconds ? "\(signed(today.total.gain)) pp" : "—")
                Button("View usage") {
                    tracker.period = .day
                    tracker.selectedDay = nil
                    tracker.page = .usage
                }
            }
            .dashboardSurface()
        } else if tracker.reportError == nil {
            ProgressView("Reading history…")
        }
        if tracker.preferences.tips {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lightbulb.fill").foregroundStyle(DashboardStyle.coral)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your battery journal").font(.headline)
                    Text("Keep the menu bar app running to build a local history. Usage tracks awake displays. Projected life updates as you discharge. Enable optional app tracking in Settings.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Button("Explore settings") { tracker.page = .settings }.buttonStyle(.link)
                }
                Spacer()
                Button("Dismiss", systemImage: "xmark") { tracker.preferences.tips = false }.labelStyle(.iconOnly)
            }.dashboardSurface()
        }
    }
}

func brief(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "—" }
    if seconds < 60 { return duration(seconds) }
    return Duration.seconds((seconds / 60).rounded() * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
}

func screenTime(_ report: UsageReport) -> String {
    report.on.seconds + report.off.seconds > 0 ? brief(report.on.seconds) : "—"
}

func timeDetail(_ report: UsageReport) -> String {
    report.on.seconds + report.off.seconds > 0 ? "\(brief(report.on.batterySeconds)) on battery" : "No display data"
}

func lossLabel(_ usage: Usage) -> String {
    usage.batterySeconds > 0 ? "\(number(usage.loss)) pp" : "—"
}

struct SummaryTile: View {
    let title: String
    let icon: String
    let value: String
    let foot: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: icon).foregroundStyle(tint).font(.callout.weight(.semibold))
            Text(value).font(.system(size: 26, weight: .semibold)).tracking(-0.6)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
            Text(foot).foregroundStyle(DashboardStyle.muted).font(.caption)
                .lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardSurface()
        .accessibilityElement(children: .combine)
    }
}

private struct DayPlot: View {
    let points: [BatteryObservation]
    let report: UsageReport
    @State private var cursor: Date?

    struct Point: Identifiable {
        let id: Int
        let date: Date
        let charge: Double
        let series: Int
        let connected: Bool
    }

    private var data: [Point] {
        var series = 0
        var previous: BatteryObservation?
        var values: [Point] = []
        for sample in points.reversed() {
            if sample.date < report.window.start { break }
            let elapsed = previous.map { $0.date.timeIntervalSince(sample.date) } ?? 0
            if previous?.sessionID != sample.sessionID || elapsed > 90 || elapsed <= 0 { series += 1 }
            values.append(Point(id: values.count, date: sample.date, charge: sample.reading.charge,
                                series: series, connected: sample.reading.source == .external))
            previous = sample
        }
        return values.reversed()
    }

    var body: some View {
        let values = data
        let chosen = cursor.flatMap { time in
            values.min { abs($0.date.timeIntervalSince(time)) < abs($1.date.timeIntervalSince(time)) }
        }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Battery level").font(.headline)
                Spacer()
                if let chosen {
                    Text("\(chosen.date.formatted(date: .omitted, time: .shortened)) · \(number(chosen.charge))%")
                        .font(.callout.monospacedDigit())
                    Button("Clear selection", systemImage: "xmark.circle.fill") { cursor = nil }
                        .buttonStyle(.plain).labelStyle(.iconOnly)
                } else {
                    Label("Battery", systemImage: "circle.fill").foregroundStyle(DashboardStyle.slate)
                    Label("Connected", systemImage: "circle.fill").foregroundStyle(DashboardStyle.coral)
                }
            }.font(.caption)
            if values.isEmpty {
                ContentUnavailableView("Waiting for readings", systemImage: "chart.xyaxis.line",
                    description: Text("The chart starts with your first recorded battery level.")).frame(height: 145)
            } else {
                Chart {
                    ForEach(values) { point in
                        let color = point.connected ? DashboardStyle.coral : DashboardStyle.slate
                        AreaMark(x: .value("Time", point.date), yStart: .value("Zero", 0), yEnd: .value("Charge", point.charge),
                                 series: .value("Session", point.series))
                            .foregroundStyle(LinearGradient(colors: [color.opacity(0.30), color.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                            .accessibilityHidden(true)
                        LineMark(x: .value("Time", point.date), y: .value("Charge", point.charge), series: .value("Session", point.series))
                            .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 2.4, lineCap: .round))
                        if point.id == 0 || values.count == 1 || chosen?.id == point.id {
                            PointMark(x: .value("Time", point.date), y: .value("Charge", point.charge)).foregroundStyle(color)
                        }
                    }
                    if report.on.seconds + report.off.seconds > 0 {
                        ForEach(report.buckets) { bucket in
                            let start = bucket.start.addingTimeInterval(130)
                            let end = bucket.start.addingTimeInterval(3470)
                            RectangleMark(xStart: .value("Hour", start), xEnd: .value("End", end),
                                          yStart: .value("Base", -18.0), yEnd: .value("Top", -5.0))
                                .cornerRadius(2)
                                .foregroundStyle(bucket.displaySeconds > 0 ? DashboardStyle.slate.opacity(0.18) : DashboardStyle.border.opacity(0.4))
                                .accessibilityHidden(true)
                            if bucket.screenSeconds > 0 {
                                let height = max(1.5, 13 * min(1, bucket.screenSeconds / 3600))
                                RectangleMark(xStart: .value("Hour", start), xEnd: .value("End", end),
                                              yStart: .value("Base", -18.0), yEnd: .value("Top", -18.0 + height))
                                    .cornerRadius(2).foregroundStyle(DashboardStyle.slate)
                                    .accessibilityLabel("Display on at \(bucket.start.formatted(date: .omitted, time: .shortened))")
                                    .accessibilityValue(brief(bucket.screenSeconds))
                            }
                        }
                    }
                    if let chosen {
                        RuleMark(x: .value("Selected", chosen.date)).foregroundStyle(.secondary)
                    }
                }
                .chartXScale(domain: report.window.start...report.window.end)
                .chartYScale(domain: (report.on.seconds + report.off.seconds > 0 ? -20.0 : 0.0)...100)
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { value in
                        AxisGridLine().foregroundStyle(DashboardStyle.border)
                        AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%") }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 4)) {
                        AxisValueLabel(format: .dateTime.hour())
                    }
                }
                .chartXSelection(value: $cursor)
                .frame(height: 176)
                .accessibilityLabel("Battery percentage today")
                .accessibilityValue(report.levelRange.map { "\(number($0.lowerBound)) to \(number($0.upperBound)) percent" } ?? "Unavailable")
            }
            if report.on.seconds + report.off.seconds > 0 {
                Label("Hourly bars show time with the display on. A full bar represents 60 minutes.", systemImage: "display")
                    .font(.caption).foregroundStyle(DashboardStyle.slate)
            }
            Text("Gaps have no readings. Battery used is the net drop while unplugged, in percentage points (pp).")
                .font(.caption).foregroundStyle(DashboardStyle.muted)
        }.dashboardSurface(padding: 17)
    }
}
