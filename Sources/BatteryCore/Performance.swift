import Foundation

/// One prediction per completed session. Only the initial run is used to
/// estimate speed. The later target crossing or final level is held out.
public struct ForecastValidation: Sendable {
    public private(set) var attempts = 0
    public var predictions: Int { errors.count }
    public var medianErrorMinutes: Double? { median(errors) }
    private var errors: [Double] = []

    fileprivate mutating func include(_ rows: Run, target: Double?) {
        guard let first = rows.first, let last = rows.last else { return }
        let destination = target ?? last.reading.charge
        let charging = target != nil
        guard charging ? first.reading.charge < destination : first.reading.charge > destination else { return }
        attempts += 1
        var estimate: (time: Date, minutes: Double)?
        for (a, b) in zip(rows, rows.dropFirst()) {
            guard continuous(a, b), a.reading.charging == charging, b.reading.charging == charging else { return }
            if charging ? b.reading.charge >= destination : b.date == last.date {
                if let estimate {
                    let actual = b.date.timeIntervalSince(estimate.time) / 60
                    errors.append(abs(estimate.minutes - actual))
                }
                return
            }
            if estimate != nil { continue }
            let elapsed = b.date.timeIntervalSince(first.date)
            if elapsed > 1_800 { return }
            let change = b.reading.charge - first.reading.charge
            guard elapsed >= 600, charging ? change >= 2 : change <= -2 else { continue }
            let projected = (destination - b.reading.charge) * elapsed / (60 * change)
            guard projected > 0 else { return }
            estimate = (b.date, projected)
        }
    }
}

/// A scenario estimates battery-only use at a historical rate. A screen state
/// describes the display while the system was awake, not the user's attention.
public struct RuntimeScenario: Sendable {
    public let lossPPH: Double?
    public let remainingMinutes: Double?
    public let fullMinutes: Double?
    public let windows: Int
    public let attempts: Int
    public let predictions: Int
    public let medianErrorMinutes: Double?

    fileprivate init(_ history: DrainHistory, charge: Double?) {
        lossPPH = history.rate
        remainingMinutes = history.rate.flatMap { rate in charge.map { $0 * 60 / rate } }
        fullMinutes = history.rate.map { 6_000 / $0 }
        windows = history.windows
        attempts = history.attempts
        predictions = history.errors.count
        medianErrorMinutes = median(history.errors)
    }
}

/// Input is chronological, as returned by SessionStore. Never sort away clock
/// regressions, bridge different sessions or infer current from a power reading.
public struct PerformanceReport: Sendable {
    public let packBoundary: Date?
    public let ratePPH: Double?
    public let minutesToTarget: Double?
    public let minutesToEmpty: Double?
    public let minutesToFull: Double?
    public private(set) var targetValidation = ForecastValidation()
    public private(set) var drainValidation = ForecastValidation()
    public let mixed: RuntimeScenario
    public let screenOn: RuntimeScenario
    public let screenOff: RuntimeScenario
    public let active: RuntimeScenario
    public let idle: RuntimeScenario
    public let estimatedMAh: Double?
    public let relativeCapacityPercent: Double?
    public let dischargeEquivalents: Double?
    public let matchedChargeDeltaW: Double?
    public let matchedChargeBand: String?
    public let capacityEstimates: [Double]
    public let exclusions: [String: Int]

    public init(observations: [BatteryObservation], now: Date, target: Int, referenceMAh: Int?) {
        // A drop in cycle count or a changed design capacity may indicate a replacement.
        // Keep only the most recent coherent pack, without collecting serial numbers.
        let rows = currentPack(observations, now: now)
        packBoundary = rows.startIndex == 0 ? nil : rows.first?.date
        let latest = rows.last
        let live = latest.flatMap { point -> BatteryReadingValue? in
            guard (0...90).contains(now.timeIntervalSince(point.date)), point.reading.source != .unknown,
                  (0...100).contains(point.reading.charge) else { return nil }
            return point.reading
        }
        let rate = live.flatMap { liveRate(rows, current: $0) }
        ratePPH = rate
        minutesToEmpty = rate.flatMap { r in r < 0 ? live.map { 60 * $0.charge / -r } : nil }
        minutesToFull = rate.flatMap { r in r > 0 ? live.map { 60 * (100 - $0.charge) / r } : nil }
        if let rate, rate > 0, let live, (1...100).contains(target), Double(target) > live.charge {
            minutesToTarget = 60 * (Double(target) - live.charge) / rate
        } else {
            minutesToTarget = nil
        }

        let design = rows.reversed().lazy.compactMap { $0.reading.designMAh }.first
        let reference = referenceMAh.flatMap { value -> Double? in
            guard (500...30_000).contains(value) else { return nil }
            if let design, abs(Double(design - value)) > Double(value) * 0.05 { return nil }
            return Double(value)
        }
        relativeCapacityPercent = reference.flatMap { reference in
            guard let capacity = latest?.reading.capacityMAh, capacity > 0,
                  Double(capacity) <= reference * 1.3 else { return nil }
            return 100 * Double(capacity) / reference
        }

        var combined = DrainHistory(), on = DrainHistory(), off = DrainHistory()
        var activeUse = DrainHistory(), idleUse = DrainHistory()
        var charge = ChargeHistory()
        var measuredCurrent = Usage()
        var index = rows.startIndex
        while index < rows.endIndex {
            let first = rows[index]
            let start = index
            repeat { index += 1 } while index < rows.endIndex && rows[index].sessionID == first.sessionID
            let session = rows[start..<index]
            guard first.reading.source != .unknown else { continue }
            for (a, b) in zip(session, session.dropFirst()) where continuous(a, b) {
                measuredCurrent.add(a.reading, b.reading, b.date.timeIntervalSince(a.date))
            }
            // The final recent session might still be ongoing.
            guard index < rows.endIndex || live == nil else { continue }
            if first.reading.source == .battery {
                drainValidation.include(session, target: nil)
                combined.include(session, screen: nil)
                on.include(session, screen: true)
                off.include(session, screen: false)
                activeUse.include(session, screen: nil, idle: false)
                idleUse.include(session, screen: nil, idle: true)
            } else {
                if (1...100).contains(target) {
                    targetValidation.include(session, target: Double(target))
                }
                charge.include(session, reference: reference)
            }
        }
        mixed = RuntimeScenario(combined, charge: live?.charge)
        screenOn = RuntimeScenario(on, charge: live?.charge)
        screenOff = RuntimeScenario(off, charge: live?.charge)
        active = RuntimeScenario(activeUse, charge: live?.charge)
        idle = RuntimeScenario(idleUse, charge: live?.charge)
        dischargeEquivalents = measuredCurrent.currentSeconds > 0
            ? reference.map { measuredCurrent.drainMAh / $0 } : nil
        capacityEstimates = Array(charge.capacities.suffix(5))
        estimatedMAh = capacityEstimates.count == 5 ? median(capacityEstimates) : nil
        exclusions = charge.rejected
        matchedChargeDeltaW = charge.match?.delta
        matchedChargeBand = charge.match?.band.label
    }
}

private typealias Run = ArraySlice<BatteryObservation>

private func currentPack(_ observations: [BatteryObservation], now: Date) -> Run {
    var start = 0
    var cycles: Int?
    var design: Int?
    let rows = observations.prefix { $0.date <= now }
    for i in rows.indices {
        let reading = rows[i].reading
        if let count = reading.cycles, let cycles, count < cycles { start = i }
        if let size = reading.designMAh, let design, size != design { start = i }
        if start == i { cycles = nil; design = nil }
        cycles = reading.cycles ?? cycles
        design = reading.designMAh ?? design
    }
    return rows[start...]
}

private func continuous(_ a: BatteryObservation, _ b: BatteryObservation) -> Bool {
    let elapsed = b.date.timeIntervalSince(a.date)
    return a.sessionID == b.sessionID && a.reading.source == b.reading.source &&
        a.reading.source != .unknown && elapsed > 0 && elapsed <= 90 &&
        (0...100).contains(a.reading.charge) && (0...100).contains(b.reading.charge)
}

private func liveRate(_ rows: Run, current: BatteryReadingValue) -> Double? {
    guard let last = rows.last, let charging = current.charging,
          charging == (current.source == .external) else { return nil }
    var start = last
    for point in rows.dropLast().reversed() {
        guard continuous(point, start), point.reading.charging == charging,
              last.date.timeIntervalSince(point.date) <= 1_800 else { break }
        start = point
    }
    let elapsed = last.date.timeIntervalSince(start.date)
    let change = last.reading.charge - start.reading.charge
    guard elapsed >= 600, charging ? change >= 2 : change <= -2 else { return nil }
    return change * 3_600 / elapsed
}

private func median(_ values: [Double]) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    return (sorted[(values.count - 1) / 2] + sorted[values.count / 2]) / 2
}

private struct DrainHistory {
    var attempts = 0
    var windows = 0
    var errors = [Double]()
    private var seconds = 0.0
    private var loss = 0.0
    private var slowest = Double.infinity
    private var fastest = 0.0

    var rate: Double? {
        guard windows >= 3, fastest <= slowest * 3 else { return nil }
        return loss * 3_600 / seconds
    }

    /// Pool eligible runs within one session before counting it as independent.
    mutating func include(_ rows: Run, screen: Bool?, idle: Bool? = nil) {
        var first: BatteryObservation?
        var observed = false
        var duration = 0.0
        var drop = 0.0
        func finish(at end: BatteryObservation) {
            guard let start = first else { return }
            first = nil
            let span = end.date.timeIntervalSince(start.date)
            let change = start.reading.charge - end.reading.charge
            guard span >= 600, change >= 2 else { return }
            duration += span
            drop += change
        }
        for (a, b) in zip(rows, rows.dropFirst()) {
            guard continuous(a, b), a.reading.source == .battery,
                  a.reading.charging == false, b.reading.charging == false,
                  screen == nil || (a.context.screenOn == screen && b.context.screenOn == screen),
                  idle == nil || (a.context.idle == idle && b.context.idle == idle)
            else { finish(at: a); continue }
            observed = true
            if first == nil { first = a }
        }
        if let last = rows.last { finish(at: last) }
        if observed { attempts += 1 }
        guard duration > 0 else { return }
        // Walk forward: predict the duration of this session's actual drop using
        // earlier sessions only. This is not an error measured all the way to 0%.
        if let rate { errors.append(abs(drop * 60 / rate - duration / 60)) }
        let sampleRate = drop * 3_600 / duration
        slowest = min(slowest, sampleRate)
        fastest = max(fastest, sampleRate)
        windows += 1
        loss += drop
        seconds += duration
    }
}

private struct ChargeBand: Hashable {
    let start: Int
    let screen: Bool
    let idle: Bool
    var label: String {
        "\(start)–\(start + 10)% · Screen \(screen ? "on" : "off") · \(idle ? "Idle" : "Active")"
    }
}

private struct ChargeHistory {
    var capacities = [Double]()
    var rejected = [String: Int]()
    var match: (band: ChargeBand, delta: Double)?
    private var previous = [ChargeBand: Double]()

    mutating func include(_ rows: Run, reference: Double?) {
        compareSpeed(rows)
        guard let first = rows.first, let last = rows.last else { return }
        let gain = last.reading.charge - first.reading.charge
        guard gain >= 60 else { rejected["Under 60 pp gain", default: 0] += 1; return }
        guard let reference else { rejected["No matching reference", default: 0] += 1; return }
        var totals = Usage()
        var stalledMAh = 0.0
        for (a, b) in zip(rows, rows.dropFirst()) {
            guard continuous(a, b), a.reading.source == .external,
                  abs(a.reading.charge - b.reading.charge) <= 5 else {
                rejected["Interrupted or reset", default: 0] += 1
                return
            }
            guard let start = a.reading.currentMA, let end = b.reading.currentMA else {
                rejected["Missing current", default: 0] += 1
                return
            }
            let dt = b.date.timeIntervalSince(a.date)
            totals.add(a.reading, b.reading, dt)
            stalledMAh = a.reading.charge == b.reading.charge ? stalledMAh + (start + end) * dt / 7_200 : 0
            if abs(stalledMAh) > reference * 0.1 {
                rejected["Stalled charge gauge", default: 0] += 1
                return
            }
        }
        let capacity = (totals.chargeMAh - totals.drainMAh) * 100 / gain
        guard (0.3...1.2).contains(capacity / reference) else {
            rejected["Outside plausible range", default: 0] += 1
            return
        }
        capacities.append(capacity)
    }

    /// Compare only complete ten-point bands with directly observed endpoints,
    /// continuous positive charge power and matching display and idle states.
    private mutating func compareSpeed(_ rows: Run) {
        var band: ChargeBand?
        var energy = 0.0
        var elapsed = 0.0
        var intervals = 0
        var current = [ChargeBand: Double]()
        for (a, b) in zip(rows, rows.dropFirst()) {
            let dt = b.date.timeIntervalSince(a.date)
            guard continuous(a, b), a.reading.source == .external,
                  a.reading.charging == true, b.reading.charging == true,
                  let screen = a.context.screenOn, screen == b.context.screenOn,
                  let idle = a.context.idle, idle == b.context.idle,
                  let from = a.reading.watts, let to = b.reading.watts, from > 0, to > 0,
                  b.reading.charge >= a.reading.charge else { band = nil; continue }
            if band == nil {
                let lower = Int(a.reading.charge.rounded())
                guard lower.isMultiple(of: 10), abs(a.reading.charge - Double(lower)) < 0.0001 else { continue }
                band = ChargeBand(start: lower, screen: screen, idle: idle)
                energy = 0
                elapsed = 0
                intervals = 0
            }
            guard let active = band else { continue }
            energy += (from + to) * dt / 2
            elapsed += dt
            intervals += 1
            let difference = b.reading.charge - Double(active.start + 10)
            guard difference >= -0.0001 else { continue }
            band = nil
            guard abs(difference) < 0.0001, intervals >= 5 else { continue }
            let average = energy / elapsed
            if let prior = previous[active] { match = (active, average - prior) }
            current[active] = average
        }
        previous.merge(current) { _, latest in latest }
    }
}
