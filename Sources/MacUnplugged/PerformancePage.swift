import BatteryCore
import Charts
import SwiftUI

struct PerformancePage: View {
    let tracker: Tracker

    var body: some View {
        let report = tracker.performance
        let aligned = tracker.hasFreshReading
        VStack(alignment: .leading, spacing: 14) {
            PowerInstrument(reading: tracker.live, observedAt: tracker.observedAt, history: tracker.recent)
            if let reading = tracker.live {
                readings
                if aligned {
                    ProjectionPanel(report: report, reading: reading, target: tracker.reminders.preferences.target)
                } else {
                    Text("Waiting for a fresh reading from a known power source to project battery life.")
                        .font(.callout).foregroundStyle(DashboardStyle.muted)
                }
            }
            RuntimePanel(report: report, aligned: aligned)
            comparison(report)
        }
    }

    private var readings: some View {
        let reading = tracker.live
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                BatteryMetric(title: "Battery current", value: reading?.currentMA.map { "\(signed($0)) mA" } ?? "Unavailable", emphasized: true)
                BatteryMetric(title: "Voltage", value: reading?.voltageV.map { "\(number($0)) V" } ?? "Unavailable", emphasized: true)
                BatteryMetric(title: "Temperature", value: reading?.temperatureC.map { "\(number($0)) °C" } ?? "Unavailable", emphasized: true)
                if reading?.source == .external {
                    BatteryMetric(title: "Adapter rating", value: reading?.adapterWatts.map { "\(number($0)) W" } ?? "Unavailable", emphasized: true)
                }
            }
            Text(reading?.source == .external
                 ? "Adapter rating describes its capability. Signed watts measure power entering (+) or leaving (−) the battery."
                 : "Negative current and power indicate energy leaving the battery. Available sensors vary by Mac.")
                .font(.caption).foregroundStyle(DashboardStyle.muted)
        }
        .dashboardSurface()
    }

    private func comparison(_ report: PerformanceReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Charging speed", systemImage: "bolt.horizontal.circle")
                .font(.headline).accessibilityAddTraits(.isHeader)
            if let delta = report.matchedChargeDeltaW, let band = report.matchedChargeBand {
                Text("\(signed(delta)) W  ·  \(band)")
                    .font(.title3.bold()).monospacedDigit().foregroundStyle(DashboardStyle.coral)
                Text("Mean charging power compared with the previous run in the same range and display state. Load and temperature can affect this difference.")
            } else {
                Text("Two charging sessions covering the same battery range at a similar load are needed to compare speed.")
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardSurface()
    }
}

private struct PowerInstrument: View {
    let reading: BatteryReadingValue?
    let observedAt: Date?
    let history: [BatteryObservation]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 22) {
                summary.frame(minWidth: 200, maxWidth: .infinity, alignment: .leading)
                trace.frame(minWidth: 228, maxWidth: .infinity)
            }
            VStack(alignment: .leading, spacing: 16) {
                summary
                trace
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(DashboardStyle.ivory)
        .padding(20)
        .background(DashboardStyle.ink, in: RoundedRectangle(cornerRadius: 17))
        .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(DashboardStyle.metal) }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("BATTERY POWER")
                .font(.caption.bold()).tracking(1.25)
                .foregroundStyle(DashboardStyle.mist)
            Text(power(reading?.watts))
                .font(.system(size: reading?.watts == nil ? 26 : 44, weight: .semibold))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            if let reading {
                Label("\(number(reading.charge))% · \(sourceName(reading.source))", systemImage: reading.source == .external ? "powerplug.fill" : "battery.50percent")
                    .font(.headline).foregroundStyle(DashboardStyle.signal)
                Text(chargingState(reading.charging)).font(.callout)
            }
            if reading == nil {
                Text("macOS has not supplied a usable internal battery reading.")
                    .font(.callout).foregroundStyle(DashboardStyle.mist)
            }
            if let observedAt {
                Text("Observed \(stamp(observedAt))").font(.caption).foregroundStyle(DashboardStyle.mist)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var trace: some View {
        if let observedAt {
            RecentPowerTrace(samples: history, end: observedAt)
        }
    }
}

private struct RecentPowerTrace: View {
    let samples: [BatteryObservation]
    let end: Date

    private struct Point: Identifiable {
        let id: Int
        let date: Date
        let watts: Double
        let segment: Int
    }

    private var points: [Point] {
        let start = end.addingTimeInterval(-3600)
        var points = [Point]()
        var previous: BatteryObservation?
        var segment = 0
        for sample in samples.reversed().prefix(while: { $0.date >= start }).reversed() where sample.date <= end {
            guard let watts = sample.reading.watts else { previous = nil; continue }
            let elapsed = previous.map { sample.date.timeIntervalSince($0.date) } ?? 0
            if previous?.sessionID != sample.sessionID || elapsed <= 0 || elapsed > 90 { segment += 1 }
            points.append(Point(id: points.count, date: sample.date, watts: watts, segment: segment))
            previous = sample
        }
        return points
    }

    var body: some View {
        let values = points
        VStack(alignment: .leading, spacing: 6) {
            Text("Last hour · W").font(.caption.weight(.medium)).foregroundStyle(DashboardStyle.mist)
            if let high = values.map(\.watts).max(), let low = values.map(\.watts).min() {
                Chart {
                    RuleMark(y: .value("Zero power", 0))
                        .foregroundStyle(DashboardStyle.mist.opacity(0.6))
                    ForEach(values) { point in
                        LineMark(x: .value("Time", point.date), y: .value("Battery power", point.watts),
                                 series: .value("Segment", point.segment))
                            .foregroundStyle(DashboardStyle.signal)
                            .lineStyle(StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                        PointMark(x: .value("Time", point.date), y: .value("Battery power", point.watts))
                            .symbolSize(point.id == values.last?.id ? 26 : 4)
                            .foregroundStyle(DashboardStyle.signal)
                    }
                }
                .chartXScale(domain: end.addingTimeInterval(-3600)...end)
                .chartYScale(domain: min(-0.5, low - 0.5)...max(0.5, high + 0.5))
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) {
                        AxisGridLine().foregroundStyle(DashboardStyle.metal)
                        AxisValueLabel().foregroundStyle(DashboardStyle.mist)
                    }
                }
                .frame(height: 76)
                .accessibilityLabel("Battery power over the last hour, in watts")
                .accessibilityValue("Minimum \(signed(low)), maximum \(signed(high))")
                HStack {
                    Text(end.addingTimeInterval(-3600), format: .dateTime.hour().minute())
                    Spacer()
                    Text(end, format: .dateTime.hour().minute())
                }
                .font(.caption.monospacedDigit()).foregroundStyle(DashboardStyle.mist)
            } else {
                Text("No power readings in the last hour.").font(.callout)
            }
        }
    }
}

private func projectedTime(_ minutes: Double?) -> String {
    guard let minutes, minutes.isFinite, minutes >= 0 else { return "Unavailable" }
    if minutes > 0 && minutes < 1 { return "<1 min" }
    return Duration.seconds(minutes.rounded() * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
}

private struct ProjectionPanel: View {
    let report: PerformanceReport
    let reading: BatteryReadingValue
    let target: Int

    private var rateExplanation: String {
        if reading.source == .external && reading.charging != true {
            return "Charging projections need a confirmed active charge."
        }
        if report.ratePPH == nil {
            return "Projections need at least 10 uninterrupted minutes and a change of 2 percentage points in one mode."
        }
        return "Uses up to 30 minutes at a steady rate in percentage points per hour. Changes in load or charging speed affect this estimate."
    }

    var body: some View {
        let connected = reading.source == .external
        VStack(alignment: .leading, spacing: 11) {
            Label("At the current rate", systemImage: "clock")
                .font(.headline).accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 10) {
                BatteryMetric(title: connected ? "Projected to full" : "Projected to empty",
                              value: projectedTime(connected ? report.minutesToFull : report.minutesToEmpty), emphasized: true)
                if connected {
                    BatteryMetric(title: "To \(target)% target", value: reading.charge >= Double(target) ? "Reached" : projectedTime(report.minutesToTarget), emphasized: true)
                }
                BatteryMetric(title: "Level change", value: report.ratePPH.map { "\(signed($0)) pp/h" } ?? "Unavailable", emphasized: true)
                BatteryMetric(title: "macOS estimate", value: reading.estimate?.value ?? "Unavailable", emphasized: true)
            }
            Text(rateExplanation).font(.caption).foregroundStyle(DashboardStyle.muted)
            let validation = connected ? report.targetValidation : report.drainValidation
            if let error = validation.medianErrorMinutes, validation.predictions > 0 {
                let endpoint = connected ? "to \(target)%" : "to the last observed level"
                Text("Past projections \(endpoint) · Median absolute error \(projectedTime(error)) over \(validation.predictions) of \(validation.attempts) sessions.")
                    .font(.caption).foregroundStyle(DashboardStyle.muted)
            }
        }
        .dashboardSurface()
    }
}

private struct RuntimePanel: View {
    let report: PerformanceReport
    let aligned: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Projected battery life", systemImage: "hourglass")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Last 30 days").font(.caption).foregroundStyle(DashboardStyle.muted)
            }
            if report.mixed.attempts == 0 {
                Text("After three qualifying unplugged sessions, compare battery life for mixed use, screen on and screen off. Each needs 10 minutes and a drop of 2 percentage points.")
                    .font(.callout).foregroundStyle(DashboardStyle.muted)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                    GridRow {
                        Text("Usage").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Remaining").frame(maxWidth: .infinity, alignment: .leading)
                        Text("From full").frame(maxWidth: .infinity, alignment: .leading)
                        Text("Drain (pp/h)").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.caption).foregroundStyle(DashboardStyle.muted)
                    scenario("Mixed use", icon: "square.stack", report.mixed)
                    scenario("Screen on", icon: "display", report.screenOn)
                    scenario("Screen off", icon: "moon", report.screenOff)
                    scenario("Active", icon: "keyboard", report.active)
                    scenario("Idle", icon: "pause.circle", report.idle)
                }
                .font(.callout.monospacedDigit())
            }
            Divider()
            DisclosureGroup("How reliable are these estimates?") {
                VStack(alignment: .leading, spacing: 7) {
                    Text("These estimates assume a repeat of your unplugged use. Each requires three qualifying sessions. Screen off counts only awake time.")
                    evidence("Mixed use", report.mixed)
                    evidence("Screen on", report.screenOn)
                    evidence("Screen off", report.screenOff)
                    evidence("Active", report.active)
                    evidence("Idle", report.idle)
                    Text("Idle starts after five minutes without input. Activity overlaps screen time. Each row is a separate scenario.")
                    Text("Median absolute error compares time to a recorded end level with a forecast using only earlier sessions.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 5)
            }
            .font(.callout).foregroundStyle(DashboardStyle.muted)
        }
        .dashboardSurface()
    }

    private func scenario(_ name: String, icon: String, _ reading: RuntimeScenario) -> some View {
        GridRow {
            Label(name, systemImage: icon)
            Text(projectedTime(aligned ? reading.remainingMinutes : nil)).fontWeight(.semibold)
            Text(projectedTime(reading.fullMinutes))
            Text(reading.lossPPH.map(number) ?? "Unavailable")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name). \(projectedTime(aligned ? reading.remainingMinutes : nil)) remaining. \(projectedTime(reading.fullMinutes)) from full. Drain, \(reading.lossPPH.map(number) ?? "unavailable") percentage points per hour.")
    }

    private func evidence(_ name: String, _ scenario: RuntimeScenario) -> some View {
        let error = scenario.medianErrorMinutes.map { " · Median error \(projectedTime($0)) over \(scenario.predictions) predictions" } ?? ""
        return Text("\(name) · \(scenario.windows) of \(scenario.attempts) sessions eligible\(error)")
    }
}
