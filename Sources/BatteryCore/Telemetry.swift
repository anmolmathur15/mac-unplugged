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
              let source = sourceList.first(where: {
                  guard let description = IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] else { return false }
                  return description[kIOPSTypeKey as String] as? String == kIOPSInternalBatteryType
              }),
              let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
        else { return nil }

        let current = number(description[kIOPSCurrentCapacityKey as String])
        let maximum = number(description[kIOPSMaxCapacityKey as String])
        guard let current, let maximum, maximum > 0 else { return nil }
        let charge = min(100, max(0, current / maximum * 100))
        let registry = batteryProperties()
        let charging = registry["IsCharging"] as? Bool ?? description[kIOPSIsChargingKey] as? Bool ?? false
        let external = registry["ExternalConnected"] as? Bool ??
            ((description[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue)
        let amperage = signedAmperage(registry["InstantAmperage"] ?? registry["Amperage"])
        let voltage = number(registry["Voltage"])
        let watts = amperage.flatMap { amps in voltage.flatMap { $0 > 0 ? amps * $0 / 1_000_000 : nil } }
        let minutes = integer(description[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey])
            .flatMap { $0 < 65_535 ? $0 : nil }

        return BatteryReadingValue(
            charge: charge,
            external: external,
            charging: charging,
            watts: watts,
            minutes: minutes,
            cycles: integer(registry["CycleCount"]),
            capacityMAh: integer(registry["AppleRawMaxCapacity"]).flatMap { $0 > 0 ? $0 : nil },
            temperatureC: number(registry["Temperature"]).flatMap { $0 > 0 ? $0 / 100 : nil }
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
        guard let value else { return nil }
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }

    private func integer(_ value: Any?) -> Int? {
        guard let number = number(value), number >= 0, number < Double(Int.max) else { return nil }
        return Int(number.rounded())
    }

    private func signedAmperage(_ value: Any?) -> Double? {
        guard let current = value as? NSNumber else { return nil }
        let raw = current.int64Value
        // Some AppleSmartBattery firmware exports negative current as UInt32 two's-complement.
        if raw > Int64(Int32.max), raw <= Int64(UInt32.max) {
            return Double(Int32(bitPattern: UInt32(raw)))
        }
        return Double(raw)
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
