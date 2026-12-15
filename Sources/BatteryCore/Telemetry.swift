import Foundation
import IOKit
import IOKit.ps
import CBatteryProcess

public protocol BatteryReading: Sendable {
    func read() -> BatteryReadingValue?
    func readHealth() -> Double?
}

public struct BatteryMonitor: BatteryReading, Sendable {
    public init() {}

    public func read() -> BatteryReadingValue? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sourceList = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
              let description = sourceList.lazy.compactMap({
                  IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any]
              }).first(where: Self.isInternalBattery)
        else { return nil }
        return reading(description: description, registry: batteryProperties(), adapterWatts: adapterRating())
    }

    private func adapterRating() -> Double? {
        guard let details = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any]
        else { return nil }
        return number(details[kIOPSPowerAdapterWattsKey])
    }

    private static func isInternalBattery(_ description: [String: Any]) -> Bool {
        description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType &&
            description[kIOPSIsPresentKey] as? Bool != false
    }

    func reading(description: [String: Any], registry: [String: Any],
                 adapterWatts: @autoclosure () -> Double? = nil) -> BatteryReadingValue? {
        guard Self.isInternalBattery(description) else { return nil }
        let current = number(description[kIOPSCurrentCapacityKey as String])
        let maximum = number(description[kIOPSMaxCapacityKey as String])
        guard let current, current >= 0, let maximum, maximum > 0 else { return nil }
        let charge = min(100, max(0, current / maximum * 100))
        let charging = registry["IsCharging"] as? Bool ?? description[kIOPSIsChargingKey] as? Bool
        let source: PowerSource
        if let connected = registry["ExternalConnected"] as? Bool {
            source = connected ? .external : .battery
        } else {
            switch description[kIOPSPowerSourceStateKey] as? String {
            case kIOPSACPowerValue: source = .external
            case kIOPSBatteryPowerValue: source = .battery
            default: source = .unknown
            }
        }
        let amperage = signedAmperage(registry["InstantAmperage"]) ?? signedAmperage(registry["Amperage"])
        // Reject values plainly in the wrong units before multiplying. The envelopes
        // are sanity checks, not a calibration of a particular pack or controller.
        let voltage = number(registry["Voltage"]).flatMap { (3_000...30_000).contains($0) ? $0 / 1_000 : nil }
        let watts = amperage.flatMap { amps in voltage.map { amps * $0 / 1_000 } }
        let estimate: Int?
        switch (source, charging) {
        case (.external, true): estimate = integer(description[kIOPSTimeToFullChargeKey])
        case (.battery, false): estimate = integer(description[kIOPSTimeToEmptyKey])
        default: estimate = nil
        }

        return BatteryReadingValue(
            charge: charge,
            source: source,
            charging: charging,
            watts: watts,
            minutes: estimate.flatMap { $0 < 65_535 ? $0 : nil },
            cycles: integer(registry["CycleCount"]),
            capacityMAh: integer(registry["AppleRawMaxCapacity"]).flatMap { (1...30_000).contains($0) ? $0 : nil },
            temperatureC: number(registry["Temperature"]).flatMap { (1...9_000).contains($0) ? $0 / 100 : nil },
            currentMA: amperage, voltageV: voltage, designMAh: integer(registry["DesignCapacity"]),
            adapterWatts: source == .external ? adapterWatts() : nil
        )
    }

    public func readHealth() -> Double? { Self.readHealthWithSystemProfiler() }

    /// Reads the system profiler's battery health percentage. Call from a background task.
    public static func readHealthWithSystemProfiler() -> Double? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPPowerDataType", "-json"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let sources = object["SPPowerDataType"] as? [[String: Any]]
            else { return nil }
            for source in sources {
                guard let health = source["sppower_battery_health_info"] as? [String: Any],
                      let raw = health["sppower_battery_health_maximum_capacity"] as? String,
                      let value = Double(raw.trimmingCharacters(in: CharacterSet(charactersIn: "% "))),
                      (0...100).contains(value) else { continue }
                return value
            }
        } catch { return nil }
        return nil
    }

    private func batteryProperties() -> [String: Any] {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return [:] }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS
        else { return [:] }
        return properties?.takeRetainedValue() as? [String: Any] ?? [:]
    }

    private func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
           number.doubleValue.isFinite { return number.doubleValue }
        guard let string = value as? String, let number = Double(string), number.isFinite else { return nil }
        return number
    }

    private func integer(_ value: Any?) -> Int? {
        guard let number = number(value), number >= 0, number < Double(Int.max) else { return nil }
        return Int(number.rounded())
    }

    private func signedAmperage(_ value: Any?) -> Double? {
        guard let current = value as? NSNumber, number(current) != nil else { return nil }
        let raw = current.int64Value
        // Some AppleSmartBattery firmware exports negative current as UInt32 two's-complement.
        let signed = raw > Int64(Int32.max) && raw <= Int64(UInt32.max)
            ? Double(Int32(bitPattern: UInt32(raw))) : Double(raw)
        return abs(signed) <= 50_000 ? signed : nil
    }
}

public protocol ProcessReading: Sendable {
    func read(names: [Int32: String]) -> [ProcessCounter]
}

public struct ProcessSampler: ProcessReading, Sendable {
    public init() {}

    public func read(names: [Int32: String] = [:]) -> [ProcessCounter] {
        let capacity = 8192
        let records = UnsafeMutablePointer<BatteryProcessRecord>.allocate(capacity: capacity)
        defer { records.deallocate() }
        let count = min(capacity, battery_process_sample(records, capacity))
        return (0..<count).compactMap { index in
            let record = records[index]
            guard record.pid > 0 else { return nil }
            let fallback = withUnsafePointer(to: record.name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: record.name)) {
                    String(cString: $0)
                }
            }
            let name = names[record.pid] ?? fallback
            guard !name.isEmpty else { return nil }
            return ProcessCounter(pid: record.pid, start: record.start, name: name, nanojoules: record.nanojoules)
        }
    }
}
