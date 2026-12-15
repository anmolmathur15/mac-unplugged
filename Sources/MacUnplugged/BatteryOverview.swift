import BatteryCore
import Charts
import SwiftUI

struct LiveStatus: View {
    let reading: BatteryReadingValue?
    let observedAt: Date?

    var body: some View {
        if let reading {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(number(reading.charge))%")
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                Text("\(sourceName(reading.source)) · \(chargingState(reading.charging))")
                Text("Battery power  \(power(reading.watts))")
                if let estimate = reading.estimate {
                    Text("\(estimate.title)  \(estimate.value)")
                }
                if let observedAt {
                    Text("Observed \(stamp(observedAt))").font(.caption).foregroundStyle(DashboardStyle.muted)
                }
            }
            .monospacedDigit()
        } else {
            Text("No battery reading available").foregroundStyle(DashboardStyle.muted)
        }
    }
}

struct BatteryOverview: View {
    let tracker: Tracker

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ChargeCard(reading: tracker.live, observedAt: tracker.observedAt)
            if !tracker.health.isEmpty || tracker.live?.cycles != nil ||
                tracker.live?.capacityMAh != nil || tracker.live?.temperatureC != nil {
                healthCard(tracker.health.last)
            }
        }
    }

    private func healthCard(_ latest: HealthReading?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) {
                healthMetrics(latest)
                    .frame(minWidth: 245, maxWidth: .infinity, alignment: .leading)
                if tracker.health.count > 1 {
                    Divider()
                    healthChart.frame(minWidth: 140, idealWidth: 171, maxWidth: 192)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                healthMetrics(latest)
                if tracker.health.count > 1 {
                    Divider()
                    healthChart
                }
            }
        }
        .dashboardSurface()
    }

    private func healthMetrics(_ latest: HealthReading?) -> some View {
        HStack(alignment: .top, spacing: 16) {
            BatteryMetric(title: "Maximum capacity",
                          value: latest.map { "\(number($0.capacity))%" } ?? "Unavailable",
                          emphasized: true)
                .frame(minWidth: 86)
            if let cycles = tracker.live?.cycles {
                BatteryMetric(title: "Cycle count", value: cycles.formatted(), emphasized: true)
                    .frame(minWidth: 72)
            }
            if let capacity = tracker.live?.capacityMAh {
                BatteryMetric(title: "Full charge capacity", value: "\(capacity.formatted()) mAh", emphasized: true)
                    .frame(minWidth: 86)
            }
            if let temperature = tracker.live?.temperatureC {
                BatteryMetric(title: "Temperature", value: "\(number(temperature)) °C", emphasized: true)
                    .frame(minWidth: 78)
            }
        }
    }

    private var healthChart: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text("Capacity history")
                Spacer(minLength: 0)
                Text(healthRangeLabel)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(DashboardStyle.muted)
            .accessibilityHidden(true)
            Chart(tracker.health) { entry in
                LineMark(x: .value("Day", entry.day), y: .value("Maximum capacity (%)", entry.capacity))
                    .foregroundStyle(DashboardStyle.slate)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                PointMark(x: .value("Day", entry.day), y: .value("Maximum capacity (%)", entry.capacity))
                    .foregroundStyle(DashboardStyle.slate)
                    .symbolSize(entry.id == tracker.health.last?.id ? 24 : 9)
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartYScale(domain: healthDomain)
            .frame(height: 27)
            .padding(.horizontal, 3)
            .accessibilityLabel("Maximum capacity history, percent")
            .accessibilityValue(healthRangeLabel)
        }
    }

    private var healthDomain: ClosedRange<Double> {
        let (low, high) = healthRange
        return (low - 1)...(high + 1)
    }

    private var healthRange: (Double, Double) {
        let capacities = tracker.health.map(\.capacity)
        return (capacities.min() ?? 0, capacities.max() ?? 0)
    }

    private var healthRangeLabel: String {
        let (low, high) = healthRange
        return low == high ? "\(number(low))%" : "\(number(low))–\(number(high))%"
    }
}

func sourceName(_ source: PowerSource) -> String {
    switch source {
    case .external: "External power"
    case .battery: "On battery"
    case .unknown: "Source unknown"
    }
}

extension BatteryReadingValue {
    var estimate: (title: String, value: String)? {
        guard let minutes else { return nil }
        if source == .external && charging == true {
            return ("Time to full", duration(Double(minutes) * 60))
        }
        if source == .battery && charging == false {
            return ("Time remaining", duration(Double(minutes) * 60))
        }
        return nil
    }
}

func number(_ value: Double) -> String {
    if value != 0 && abs(value) < 0.01 {
        return value.formatted(.number.precision(.significantDigits(1...2)))
    }
    return value.formatted(.number.precision(.fractionLength(0...2)))
}

func signed(_ value: Double) -> String {
    let style = FloatingPointFormatStyle<Double>.number.sign(strategy: .always(includingZero: false))
    if value != 0 && abs(value) < 0.01 {
        return value.formatted(style.precision(.significantDigits(1...2)))
    }
    return value.formatted(style.precision(.fractionLength(0...2)))
}

func power(_ value: Double?) -> String {
    value.map { "\(signed($0)) W" } ?? "Unavailable"
}

func chargingState(_ flag: Bool?) -> String {
    flag.map { $0 ? "Charging" : "Not charging" } ?? "Charging status unknown"
}

func duration(_ seconds: Double) -> String {
    Duration.seconds(max(0, seconds.rounded())).formatted(
        .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)
    )
}

func stamp(_ date: Date) -> String {
    date.formatted(date: .abbreviated, time: .standard)
}
