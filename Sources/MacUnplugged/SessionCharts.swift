import BatteryCore
import Charts
import SwiftUI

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
            let elapsed = last.map { sample.date.timeIntervalSince($0) } ?? 0
            if elapsed <= 0 || elapsed > 90 { segment += 1 }
            points.append(Self(sample: sample, value: reading, segment: segment))
            last = sample.date
        }
        return points
    }
}

struct SessionCharts: View {
    let samples: [BatterySample]
    let selectedID: Int64?

    var body: some View {
        if let first = samples.first, let last = samples.last, first.date < last.date {
            let time = first.date...last.date
            let charge = SessionPlot(trace: .charge, samples: samples, time: time, selectedID: selectedID)
            if samples.contains(where: { $0.watts != nil }) {
                let power = SessionPlot(trace: .power, samples: samples, time: time, selectedID: selectedID)
                VStack(alignment: .leading, spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 10) {
                            charge.frame(minWidth: 218)
                            power.frame(minWidth: 218)
                        }
                        VStack(spacing: 10) {
                            charge
                            power
                        }
                    }
                    Text("Positive power enters the battery. Negative power leaves it. Gaps indicate missing readings.")
                        .font(.caption).foregroundStyle(DashboardStyle.muted)
                }
            } else {
                charge
                Text("Battery power unavailable").font(.callout).foregroundStyle(DashboardStyle.muted)
            }
        }
    }
}

private enum SessionTrace {
    case charge, power

    var title: String {
        switch self {
        case .charge: "Charge (%)"
        case .power: "Battery power (W)"
        }
    }

    var tint: Color { self == .charge ? DashboardStyle.slate : DashboardStyle.coral }

    func value(in sample: BatterySample) -> Double? {
        switch self {
        case .charge: sample.charge
        case .power: sample.watts
        }
    }
}

private struct SessionPlot: View {
    let trace: SessionTrace
    let samples: [BatterySample]
    let time: ClosedRange<Date>
    let selectedID: Int64?

    var body: some View {
        let points = PlotPoint.make(from: samples, value: trace.value)
        let lower = points.map(\.value).min() ?? -1
        let upper = points.map(\.value).max() ?? 1
        let yDomain = trace == .charge ? 0...100 : min(-1, lower - 0.1)...max(1, upper + 0.1)
        let yTicks = trace == .charge ? [0.0, 50.0, 100.0] : powerTicks(lower, upper)
        let selected = samples.first { $0.id == selectedID }
        let span = time.upperBound.timeIntervalSince(time.lowerBound)
        let ticks = [0.24, 0.76].map { time.lowerBound.addingTimeInterval(span * $0) }
        return VStack(alignment: .leading, spacing: 8) {
            Label(trace.title, systemImage: trace == .charge ? "battery.50percent" : "waveform.path")
                .font(.caption.weight(.semibold))
                .foregroundStyle(trace.tint)
                .accessibilityHidden(true)
            Chart {
                if trace == .power {
                    RuleMark(y: .value("Zero power", 0))
                        .foregroundStyle(Color.secondary.opacity(0.65))
                }
                if let selected {
                    RuleMark(x: .value("Selected interval end", selected.date))
                        .foregroundStyle(Color.primary.opacity(0.65))
                        .lineStyle(StrokeStyle(dash: [4, 3]))
                }
                ForEach(points) { point in
                    if trace == .charge {
                        AreaMark(x: .value("Time", point.sample.date), yStart: .value("Empty battery", 0),
                                 yEnd: .value(trace.title, point.value), series: .value("Segment", point.segment))
                            .foregroundStyle(
                                LinearGradient(colors: [trace.tint.opacity(0.17), trace.tint.opacity(0.02)],
                                               startPoint: .top, endPoint: .bottom)
                            )
                            .accessibilityHidden(true)
                    }
                    LineMark(x: .value("Time", point.sample.date), y: .value(trace.title, point.value),
                             series: .value("Segment", point.segment))
                        .foregroundStyle(trace.tint)
                        .lineStyle(StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round))
                    PointMark(x: .value("Time", point.sample.date), y: .value(trace.title, point.value))
                        .foregroundStyle(trace.tint)
                        .symbolSize(point.sample.id == selectedID ? 48 : 9)
                }
            }
            .chartXScale(domain: time)
            .chartXAxis {
                AxisMarks(values: ticks) { mark in
                    AxisGridLine().foregroundStyle(DashboardStyle.border)
                    AxisValueLabel(anchor: .top) {
                        if let date = mark.as(Date.self) {
                            timeLabel(date, span: span)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(DashboardStyle.muted)
                        }
                    }
                }
            }
            .chartYScale(domain: yDomain)
            .chartYAxis {
                AxisMarks(position: .leading, values: yTicks) { mark in
                    AxisGridLine().foregroundStyle(DashboardStyle.border)
                    AxisValueLabel {
                        if let value = mark.as(Double.self) {
                            Text(trace == .charge ? number(value) : signed(value))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(DashboardStyle.muted)
                        }
                    }
                }
            }
            .frame(height: 102)
            .accessibilityLabel(trace.title)
            .accessibilityValue(chartSpokenSummary(lower, upper, selected: selected))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardSurface(padding: 12)
    }

    private func powerTicks(_ lower: Double, _ upper: Double) -> [Double] {
        if lower < 0 && upper > 0 { return [lower, 0, upper] }
        if lower < 0 { return [lower, lower / 2, 0] }
        if upper > 0 { return [0, upper / 2, upper] }
        return [0]
    }

    private func timeLabel(_ date: Date, span: TimeInterval) -> Text {
        if span >= 86400 {
            Text(date, format: .dateTime.month(.abbreviated).day().hour().minute())
        } else {
            Text(date, format: span < 300 ? .dateTime.hour().minute().second() : .dateTime.hour().minute())
        }
    }

    private func chartSpokenSummary(_ lower: Double, _ upper: Double, selected: BatterySample?) -> String {
        let unit = trace == .charge ? "percent" : "watts"
        let range = "Minimum \(number(lower)) \(unit), maximum \(number(upper)) \(unit)"
        guard let selected else { return range }
        let reading = trace.value(in: selected).map { "\(number($0)) \(unit)" } ?? "unavailable"
        return "\(range). Selected interval end \(reading)"
    }
}
