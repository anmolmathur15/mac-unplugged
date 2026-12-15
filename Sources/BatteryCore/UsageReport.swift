import Foundation

public enum Period: String, CaseIterable, Sendable {
    case day = "Day", week = "Week", month = "Month"

    public var component: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
    }

    public func interval(containing date: Date, calendar: Calendar = .current) -> DateInterval {
        calendar.dateInterval(of: component, for: date) ?? DateInterval(start: date, duration: 0)
    }
}

/// Seconds indicate known charge-level intervals. Power and current have independent coverage.
public struct Usage: Sendable {
    public private(set) var seconds = 0.0
    public private(set) var batterySeconds = 0.0
    public private(set) var loss = 0.0
    public private(set) var gain = 0.0
    public private(set) var chargeWh = 0.0
    public private(set) var dischargeWh = 0.0
    public private(set) var powerSeconds = 0.0
    public private(set) var chargeMAh = 0.0
    public private(set) var drainMAh = 0.0
    public private(set) var currentSeconds = 0.0
    public var meanMA: Double? { currentSeconds > 0 ? (chargeMAh - drainMAh) * 3600 / currentSeconds : nil }
    public var drainW: Double? { powerSeconds > 0 ? dischargeWh * 3600 / powerSeconds : nil }
    public var drainRate: Double? { batterySeconds >= 600 ? loss * 3600 / batterySeconds : nil }
    public init() {}

    mutating func add(_ a: BatteryReadingValue, _ b: BatteryReadingValue, _ seconds: Double) {
        self.seconds += seconds
        if b.source == .battery {
            batterySeconds += seconds
            loss += a.charge - b.charge
        } else {
            gain += b.charge - a.charge
        }
        if let power = PowerInterval(seconds: seconds, start: a.watts, end: b.watts) {
            powerSeconds += seconds
            chargeWh += power.chargeWh
            dischargeWh += power.dischargeWh
        }
        if let current = PowerInterval(seconds: seconds, start: a.currentMA, end: b.currentMA) {
            currentSeconds += seconds
            chargeMAh += current.chargeWh
            drainMAh += current.dischargeWh
        }
    }
}

public struct UsageBucket: Identifiable, Sendable {
    public var id: Date { start }
    public let start: Date
    public var totals = Usage()
    public var screenSeconds = 0.0
    public var displaySeconds = 0.0
    public var peakTemperature: Double?
}

public struct UsageReport: Sendable {
    public let window: DateInterval
    public private(set) var total = Usage()
    public private(set) var on = Usage()
    public private(set) var off = Usage()
    public private(set) var unknown = Usage()
    public private(set) var active = Usage()
    public private(set) var idle = Usage()
    public private(set) var foreground: [String: Usage] = [:]
    public private(set) var buckets: [UsageBucket] = []
    public private(set) var starts = 0
    public private(set) var levelRange: ClosedRange<Double>?
    public private(set) var temperatures: ClosedRange<Double>?

    public init(observations: [BatteryObservation], period: Period, date: Date, calendar: Calendar = .current) {
        window = period.interval(containing: date, calendar: calendar)
        let unit: Calendar.Component = period == .day ? .hour : .day
        var cursor = window.start
        while cursor < window.end, buckets.count < 32 {
            buckets.append(UsageBucket(start: cursor))
            guard let next = calendar.date(byAdding: unit, value: 1, to: cursor), next > cursor else { break }
            cursor = next
        }
        guard !buckets.isEmpty else { return }
        var previous: BatteryObservation?
        var index = 0
        var seen = Set<String>()
        for item in observations where item.date < window.end {
            defer { previous = item }
            let b = item.reading
            let first = seen.insert(item.sessionID).inserted
            guard item.date >= window.start else { continue }
            if first { starts += 1 }
            while index + 1 < buckets.count, buckets[index + 1].start <= item.date { index += 1 }
            if let t = b.temperatureC, t.isFinite {
                buckets[index].peakTemperature = max(t, buckets[index].peakTemperature ?? t)
                temperatures = min(t, temperatures?.lowerBound ?? t)...max(t, temperatures?.upperBound ?? t)
            }
            guard (0...100).contains(b.charge) else { continue }
            levelRange = min(b.charge, levelRange?.lowerBound ?? b.charge)...max(b.charge, levelRange?.upperBound ?? b.charge)
            guard let prior = previous, prior.sessionID == item.sessionID,
                  prior.reading.source == b.source, b.source != .unknown,
                  (0...100).contains(prior.reading.charge) else { continue }
            let a = prior.reading
            let dt = item.date.timeIntervalSince(prior.date)
            guard dt > 0, dt <= 90 else { continue }
            total.add(a, b, dt)
            buckets[index].totals.add(a, b, dt)
            switch (prior.context.screenOn, item.context.screenOn) {
            case (true, true):
                buckets[index].displaySeconds += dt
                on.add(a, b, dt)
                buckets[index].screenSeconds += dt
                if let name = item.context.foreground, name == prior.context.foreground {
                    foreground[name, default: Usage()].add(a, b, dt)
                }
            case (false, false):
                buckets[index].displaySeconds += dt
                off.add(a, b, dt)
            default: unknown.add(a, b, dt)
            }
            switch (prior.context.idle, item.context.idle) {
            case (true, true): idle.add(a, b, dt)
            case (false, false): active.add(a, b, dt)
            default: break
            }
        }
    }

    /// Numeric aggregate data only. No process or foreground names, session IDs or raw observations.
    public var csv: String {
        var rows = ["start_utc,observed_s,on_battery_s,screen_on_s,battery_loss_pp,connected_gain_pp,measured_power_s,charge_wh,discharge_wh,measured_current_s,charge_mah,drain_mah,peak_c"]
        for bucket in buckets where bucket.totals.seconds > 0 || bucket.peakTemperature != nil {
            let t = bucket.totals
            let values: [Double?] = [
                t.seconds, t.batterySeconds, bucket.displaySeconds > 0 ? bucket.screenSeconds : nil,
                t.batterySeconds > 0 ? t.loss : nil, t.seconds > t.batterySeconds ? t.gain : nil,
                t.powerSeconds, t.powerSeconds > 0 ? t.chargeWh : nil, t.powerSeconds > 0 ? t.dischargeWh : nil,
                t.currentSeconds, t.currentSeconds > 0 ? t.chargeMAh : nil, t.currentSeconds > 0 ? t.drainMAh : nil,
                bucket.peakTemperature
            ]
            rows.append(bucket.start.ISO8601Format() + "," + values.map { $0.map { String($0) } ?? "" }.joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }
}
