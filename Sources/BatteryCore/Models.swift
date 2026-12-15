import Foundation

public enum PowerSource: Sendable {
    case battery, external, unknown
}

public struct BatteryReadingValue: Sendable {
    public let charge: Double
    public let source: PowerSource
    public let charging: Bool?
    public let watts: Double?
    public let minutes: Int?
    public let cycles: Int?
    public let capacityMAh: Int?
    public let temperatureC: Double?
    public let currentMA: Double?
    public let voltageV: Double?
    public let designMAh: Int?
    public let adapterWatts: Double?

    public init(charge: Double, source: PowerSource, charging: Bool?, watts: Double? = nil,
                minutes: Int? = nil, cycles: Int? = nil, capacityMAh: Int? = nil,
                temperatureC: Double? = nil, currentMA: Double? = nil, voltageV: Double? = nil,
                designMAh: Int? = nil, adapterWatts: Double? = nil) {
        self.charge = charge
        self.source = source
        self.charging = charging
        self.watts = watts.flatMap { $0.isFinite ? $0 : nil }
        self.minutes = minutes
        self.cycles = cycles
        self.capacityMAh = capacityMAh
        self.temperatureC = temperatureC.flatMap { $0.isFinite ? $0 : nil }
        self.currentMA = currentMA.flatMap { abs($0) <= 50_000 ? $0 : nil }
        self.voltageV = voltageV.flatMap { (3...30).contains($0) ? $0 : nil }
        self.designMAh = designMAh.flatMap { (500...30_000).contains($0) ? $0 : nil }
        self.adapterWatts = source == .external ? adapterWatts.flatMap { (1...300).contains($0) ? $0 : nil } : nil
    }

    public init(charge: Double, external: Bool, charging: Bool, watts: Double? = nil,
                minutes: Int? = nil, cycles: Int? = nil, capacityMAh: Int? = nil,
                temperatureC: Double? = nil, currentMA: Double? = nil, voltageV: Double? = nil,
                designMAh: Int? = nil, adapterWatts: Double? = nil) {
        self.init(charge: charge, source: external ? .external : .battery, charging: charging,
                  watts: watts, minutes: minutes, cycles: cycles, capacityMAh: capacityMAh,
                  temperatureC: temperatureC, currentMA: currentMA, voltageV: voltageV,
                  designMAh: designMAh, adapterWatts: adapterWatts)
    }
}

public struct ProcessCounter: Sendable {
    public let pid: Int32
    public let start: UInt64
    public let name: String
    public let nanojoules: UInt64

    public init(pid: Int32, start: UInt64, name: String, nanojoules: UInt64) {
        self.pid = pid
        self.start = start
        self.name = name
        self.nanojoules = nanojoules
    }

    fileprivate var identity: ProcessIdentity { ProcessIdentity(pid: pid, start: start) }
}

private struct ProcessIdentity: Hashable {
    let pid: Int32
    let start: UInt64
}

public struct ProcessEnergy: Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let joules: Double
}

public struct ProcessDeltas {
    private var previous: [ProcessIdentity: UInt64] = [:]

    public init() {}

    public mutating func update(_ counters: [ProcessCounter]) -> [ProcessEnergy] {
        var next: [ProcessIdentity: UInt64] = [:]
        var totals: [String: Double] = [:]
        for counter in counters {
            let key = counter.identity
            guard next.updateValue(counter.nanojoules, forKey: key) == nil,
                  let before = previous[key], counter.nanojoules > before else { continue }
            totals[counter.name, default: 0] += Double(counter.nanojoules - before) / 1e9
        }
        previous = next
        return totals.map { ProcessEnergy(name: $0.key, joules: $0.value) }
            .sorted { ($0.joules, $1.name) > ($1.joules, $0.name) }
    }

    public mutating func reset() { previous.removeAll() }
}

public struct BatterySample: Identifiable, Sendable {
    public let id: Int64
    public let date: Date
    public let charge: Double
    public let watts: Double?
    public let charging: Bool?

    public let currentMA: Double?
    public let screenOn: Bool?

    public init(id: Int64, date: Date, charge: Double, watts: Double?, charging: Bool? = nil,
                currentMA: Double? = nil, screenOn: Bool? = nil) {
        self.id = id
        self.date = date
        self.charge = charge
        self.watts = watts.flatMap { $0.isFinite ? $0 : nil }
        self.charging = charging
        self.currentMA = currentMA.flatMap { abs($0) <= 50_000 ? $0 : nil }
        self.screenOn = screenOn
    }
}

public struct UnpluggedSession: Identifiable {
    public let id: String
    public let start: Date
    public let end: Date?
}

public struct HealthReading: Identifiable {
    public var id: String { day }
    public let day: String
    public let capacity: Double
}

public struct EnergySummary {
    public private(set) var seconds = 0.0
    public private(set) var wattHours = 0.0
    public var averageWatts: Double? { seconds > 0 ? wattHours * 3600 / seconds : nil }

    public init() {}

    public mutating func include(seconds elapsed: Double, start: Double?, end: Double?) {
        guard let interval = PowerInterval(seconds: elapsed, start: start, end: end) else { return }
        seconds += elapsed
        wattHours += interval.dischargeWh
    }
}
