import BatteryCore
import Foundation

/// Synthetic observations only. The caller supplies the demo's in-memory store.
func seedConnections(_ store: SessionStore, now: Date) throws {
    try store.record(BatteryReadingValue(charge: 82, source: .external, charging: nil),
                     on: now.addingTimeInterval(-11 * 3600), processes: [])
    try store.endSession()

    let start = now.addingTimeInterval(-91 * 60)
    for minute in 0...30 {
        let charging = minute < 8 || (15...28).contains(minute)
        let watts: Double?
        switch minute {
        case 11...12: watts = -3
        case 19: watts = nil
        case 25...28: watts = Double(29 - minute) * 2
        default: watts = charging ? 12 : 0
        }
        let activeMinutes = min(minute, 8) + max(0, min(minute, 29) - 15)
        let level = 93 + 7 * Double(activeMinutes) / 22
        let reading = BatteryReadingValue(charge: level, source: .external, charging: charging, watts: watts, temperatureC: 32, currentMA: watts.map { $0 / 0.012 }, voltageV: 12)
        try store.record(reading, on: start.addingTimeInterval(Double(minute * 60)), processes: [], context: ActivityContext(screenOn: true, idle: false))
    }
    try store.endSession()
}

func seedInsights(_ store: SessionStore, now: Date) throws {
    // Relative local days keep the gallery useful at any time of day.
    let calendar = Calendar.current
    for offset in (-7)...0 {
        let day = calendar.date(byAdding: .day, value: offset, to: now) ?? now
        let sleep = day.addingTimeInterval(-19 * 3600)
        try store.recordSleep(SleepRecord(start: sleep, end: sleep.addingTimeInterval(7.5 * 3600),
                                          before: 86, after: 84))
        let start = day.addingTimeInterval(-10.5 * 3600)
        let active = 100 + (offset + 7) * 8
        for minute in 0...(active + 61) {
            let on = minute <= active
            let rate = Double(12 + abs(offset) % 4)
            let loss = Double(min(minute, active)) * rate / 60 + Double(max(0, minute - active)) / 20
            let watts = on ? -(rate * 0.54 + 1.8 * sin(Double(minute) / 9)) : -1.62
            let app = minute < 60 ? "Example Browser" : "Example Studio"
            let reading = BatteryReadingValue(charge: 84 - loss, source: .battery, charging: false, watts: watts,
                temperatureC: on ? 31 + sin(Double(minute) / 5) : 26, currentMA: watts / 0.012, voltageV: 12)
            try store.record(reading, on: start.addingTimeInterval(Double(minute * 60)), processes: [],
                             context: ActivityContext(screenOn: on, foreground: on ? app : nil, idle: !on))
        }
        try store.endSession()
        guard offset < 0 else { continue }
        let current = 2700.0 + 34 * sin(Double(offset))
        for minute in 0...60 {
            let reading = BatteryReadingValue(charge: Double(20 + minute), source: .external, charging: true,
                watts: current * 0.012, temperatureC: 33.5, currentMA: current, voltageV: 12, designMAh: 5000,
                adapterWatts: 67)
            try store.record(reading, on: day.addingTimeInterval(Double(minute * 60)), processes: [],
                             context: ActivityContext(screenOn: true, foreground: "Example Studio", idle: false))
        }
        try store.endSession()
    }
}

func seedRecentDischarge(_ store: SessionStore, now: Date) throws -> BatteryReadingValue {
    var deltas = ProcessDeltas()
    var latest: BatteryReadingValue?
    for minute in 0...60 {
        let watts = 7.5 + cos(Double(minute) / 5) + ((22...31).contains(minute) ? 5 : 0)
        let reading = BatteryReadingValue(charge: 88 - Double(minute) / 4, source: .battery, charging: false,
            watts: -watts, minutes: 298, cycles: 280, capacityMAh: 4512, temperatureC: 31 + watts / 4,
            currentMA: -watts / 0.012, voltageV: 12, designMAh: 5000)
        let editor = ProcessCounter(pid: 7, start: 1, name: "Example Editor", nanojoules: UInt64(minute) * 10_000_000_000)
        let helper = ProcessCounter(pid: 8, start: 2, name: "Example Renderer", nanojoules: UInt64(minute * minute) * 500_000_000)
        try store.record(reading, on: now.addingTimeInterval(Double(minute - 60) * 60),
                         processes: deltas.update([editor, helper]),
                         context: ActivityContext(screenOn: true, foreground: "Example Editor", idle: false))
        latest = reading
    }
    guard let latest else { throw CocoaError(.fileReadCorruptFile) }
    return latest
}
