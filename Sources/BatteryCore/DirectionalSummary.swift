import Foundation

/// Clip each endpoint before trapezoid integration, as in the v1 CSV consumers.
struct PowerInterval {
    let chargeWh: Double
    let dischargeWh: Double

    init?(seconds: Double, start: Double?, end: Double?) {
        guard seconds > 0, seconds <= 90, let start, let end,
              start.isFinite, end.isFinite else { return nil }
        let weight = seconds / 7200
        chargeWh = max(0, start) * weight + max(0, end) * weight
        dischargeWh = max(0, -start) * weight + max(0, -end) * weight
    }
}

public struct DirectionalSummary: Sendable {
    public private(set) var measuredSeconds = 0.0
    public private(set) var chargeWh = 0.0
    public private(set) var dischargeWh = 0.0
    public private(set) var chargeMAh = 0.0
    public private(set) var dischargeMAh = 0.0
    public private(set) var currentSeconds = 0.0
    public private(set) var screenOnSeconds = 0.0
    public private(set) var screenOffSeconds = 0.0
    public private(set) var chargingSeconds = 0.0
    public private(set) var notChargingSeconds = 0.0
    public private(set) var uncertainSeconds = 0.0
    public private(set) var coveragePercent: Double?

    public var netWh: Double {
        let difference = chargeWh - dischargeWh
        // Opposite sums can differ by one representable step just from addition order.
        if chargeWh > 0, dischargeWh > 0, abs(difference) <= max(chargeWh.ulp, dischargeWh.ulp) {
            return 0
        }
        return difference
    }
    public var averageWatts: Double? { measuredSeconds > 0 ? netWh * 3600 / measuredSeconds : nil }

    public init(samples: [BatterySample]) {
        guard let start = samples.first?.date, let end = samples.last?.date,
              start.timeIntervalSince1970.isFinite, end.timeIntervalSince1970.isFinite,
              end > start else { return }
        accumulate([samples], in: DateInterval(start: start, end: end))
    }

    /// Segments may arrive newest first. Samples within each must remain in capture order.
    /// Only complete intervals inside the window contribute. Never bridge two segments.
    public init(segments: [[BatterySample]], window: DateInterval) {
        let ordered = segments.sorted {
            ($0.first?.date ?? .distantFuture) < ($1.first?.date ?? .distantFuture)
        }
        accumulate(ordered, in: window)
    }

    private mutating func accumulate(_ segments: [[BatterySample]], in window: DateInterval) {
        guard window.duration.isFinite, window.duration > 0 else { return }
        var previousEnd = window.start
        for samples in segments {
            for (start, end) in zip(samples, samples.dropFirst()) {
                let elapsed = end.date.timeIntervalSince(start.date)
                guard start.date >= previousEnd, end.date <= window.end,
                      elapsed > 0, elapsed <= 90 else { continue }
                previousEnd = end.date
                // Charging state and measured battery flow have independent coverage.
                switch (start.charging, end.charging) {
                case (true, true): chargingSeconds += elapsed
                case (false, false): notChargingSeconds += elapsed
                default: uncertainSeconds += elapsed
                }
                if let display = start.screenOn, display == end.screenOn {
                    if display { screenOnSeconds += elapsed } else { screenOffSeconds += elapsed }
                }
                if let current = PowerInterval(seconds: elapsed, start: start.currentMA, end: end.currentMA) {
                    currentSeconds += elapsed
                    chargeMAh += current.chargeWh
                    dischargeMAh += current.dischargeWh
                }
                guard let interval = PowerInterval(seconds: elapsed, start: start.watts,
                                                   end: end.watts) else { continue }
                measuredSeconds += elapsed
                chargeWh += interval.chargeWh
                dischargeWh += interval.dischargeWh
            }
        }
        coveragePercent = 100 * measuredSeconds / window.duration
    }
}
