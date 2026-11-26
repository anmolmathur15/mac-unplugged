import Foundation

public struct BatteryReadingValue: Sendable {
    public let charge: Double
    public let external: Bool
    public let charging: Bool
    public let watts: Double?
    public let minutes: Int?
    public let cycles: Int?
    public let capacityMAh: Int?
    public let temperatureC: Double?

    public init(charge: Double, external: Bool, charging: Bool, watts: Double? = nil,
                minutes: Int? = nil, cycles: Int? = nil, capacityMAh: Int? = nil,
                temperatureC: Double? = nil) {
        self.charge = charge
        self.external = external
        self.charging = charging
        self.watts = watts
        self.minutes = minutes
        self.cycles = cycles
        self.capacityMAh = capacityMAh
        self.temperatureC = temperatureC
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

public struct BatterySample: Identifiable {
    public let id: Int64
    public let date: Date
    public let charge: Double
    public let watts: Double?
}

public struct BatterySessionRecord: Identifiable {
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
        guard elapsed > 0, elapsed <= 90, let start, let end, start.isFinite, end.isFinite else { return }
        seconds += elapsed
        wattHours += (max(0, -start) + max(0, -end)) / 2 * elapsed / 3600
    }
}
