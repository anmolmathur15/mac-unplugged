import AppKit
import BatteryCore
import Foundation
import Observation

struct Comparison: Decodable {
    let left: Summary
    let right: Summary

    struct Summary: Decodable {
        let id: String
        let durationSeconds: Double
        let chargeLost: Double
        let averageDischargeWatts: Double?
    }
}

@MainActor @Observable
final class Tracker {
    private let battery: any BatteryReading
    private let processes: any ProcessReading
    private var store: SessionStore?
    private var processDeltas = ProcessDeltas()
    private var working = false
    private var generation = 0
    private var asleep = false
    private var lastCapturedAt: Date?
    private var healthAttempt: Date?
    private(set) var demo: Bool
    private(set) var live: BatteryReadingValue?
    private(set) var sessions: [UnpluggedSession] = []
    private(set) var samples: [BatterySample] = []
    private(set) var ranked: [ProcessEnergy] = []
    private(set) var health: [HealthReading] = []
    var selected: String? { didSet { if selected != oldValue { reloadSession() } } }
    var selectedSampleID: Int64? { didSet { reloadRanking() } }
    private(set) var issue: String?
    var comparison: Comparison?
    var comparisonIssue: String?

    init(battery: any BatteryReading = BatteryMonitor(), processes: any ProcessReading = ProcessSampler(),
         demo: Bool = false) {
        self.battery = battery
        self.processes = processes
        self.demo = demo
        do {
            let path = demo ? ":memory:" : try SessionStore.defaultURL().path
            let store = try SessionStore(path: path)
            self.store = store
            if demo {
                try seed(store)
                try refresh()
            }
        } catch { issue = error.localizedDescription }
    }

    var symbol: String {
        if live?.charging == true { return "battery.100percent.bolt" }
        switch live?.charge ?? 0 {
        case 75...: return "battery.100percent"
        case 50...: return "battery.75percent"
        case 25...: return "battery.50percent"
        case 1...: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    func capture() async {
        guard !demo, !asleep, !working else { return }
        working = true
        defer { working = false }
        let ticket = generation
        let battery = battery
        let processes = processes
        let names = NSWorkspace.shared.runningApplications.reduce(into: [Int32: String]()) { names, app in
            if let name = app.localizedName { names[app.processIdentifier] = name }
        }
        let calendar = Calendar.current
        let now = Date()
        let day = Self.dayKey(now)
        let needsHealth = health.last?.day != day &&
            (healthAttempt.map { !calendar.isDate($0, inSameDayAs: now) || now.timeIntervalSince($0) > 3600 } ?? true)
        let (reading, counters) = await Task.detached(priority: .utility) {
            let reading = battery.read()
            return (reading, reading?.external == false ? processes.read(names: names) : [])
        }.value
        guard ticket == generation, !Task.isCancelled else { return }
        let captured = Date()
        live = reading
        guard let reading else {
            endSession()
            return
        }
        if reading.external || lastCapturedAt.map({ captured.timeIntervalSince($0) > 90 }) != false {
            processDeltas.reset()
        }
        let deltas = processDeltas.update(counters)
        lastCapturedAt = captured
        do {
            if let store {
                try store.record(reading, on: captured, processes: deltas)
                try refresh()
                issue = nil
            }
        } catch {
            processDeltas.reset()
            issue = error.localizedDescription
        }
        if needsHealth {
            healthAttempt = now
            Task {
                let capacity = await Task.detached(priority: .utility) { battery.readHealth() }.value
                guard let capacity, let store else { return }
                do {
                    try store.recordHealth(capacity, day: day)
                    health = try store.health()
                } catch { issue = error.localizedDescription }
            }
        }
    }

    func sleep() {
        asleep = true
        endSession()
    }

    func wake() { asleep = false }

    private func endSession() {
        generation += 1
        processDeltas.reset()
        lastCapturedAt = nil
        do {
            try store?.endSession()
            try refresh()
        } catch { issue = error.localizedDescription }
    }

    private func refresh() throws {
        sessions = try store?.sessions() ?? []
        health = try store?.health() ?? []
        if selected == nil { selected = sessions.first?.id }
        else { reloadSession() }
    }

    private func reloadSession() {
        do { samples = try selected.flatMap { try store?.samples(in: $0) } ?? [] }
        catch { issue = error.localizedDescription; samples = [] }
        if selectedSampleID.map({ id in !samples.dropFirst().contains(where: { $0.id == id }) }) == true {
            selectedSampleID = nil
        }
        reloadRanking()
    }

    private func reloadRanking() {
        guard let selected else { ranked = []; return }
        var range = samples.dropFirst()
        if let selectedSampleID, let sample = range.first(where: { $0.id == selectedSampleID }) {
            range = [sample][...]
        }
        do { ranked = try store?.processes(in: selected, endingAt: range.map(\.id)) ?? [] }
        catch { issue = error.localizedDescription; ranked = [] }
    }

    var energy: EnergySummary {
        var result = EnergySummary()
        for (start, end) in zip(samples, samples.dropFirst()) {
            result.include(seconds: end.date.timeIntervalSince(start.date), start: start.watts, end: end.watts)
        }
        return result
    }

    func exportIntervals() throws {
        guard let selected, let store else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "mac-unplugged-intervals.csv"
        if panel.runModal() == .OK, let url = panel.url {
            try store.intervalCSV(for: selected).write(to: url, atomically: true, encoding: .utf8)
        }
    }

    func compare(_ left: String, _ right: String) async {
        comparison = nil
        comparisonIssue = nil
        guard left != right, !left.isEmpty, !right.isEmpty,
              var endpoint = URLComponents(string: "http://127.0.0.1:8787/v1/compare") else { return }
        endpoint.queryItems = [URLQueryItem(name: "left", value: left), URLQueryItem(name: "right", value: right)]
        guard let url = endpoint.url else { return }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 5
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                comparisonIssue = "The reporting service could not compare these sessions."
                return
            }
            comparison = try JSONDecoder().decode(Comparison.self, from: data)
        } catch {
            comparisonIssue = "Start the optional reporting service to compare sessions."
        }
    }

    private static func dayKey(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private func seed(_ store: SessionStore) throws {
        let now = Date()
        var fixtureDeltas = ProcessDeltas()
        for session in 0..<2 {
            fixtureDeltas.reset()
            let start = now.addingTimeInterval(Double(session - 2) * 86400)
            for index in 0..<50 {
                let watts = Double(4 + session * 3) + sin(Double(index) / 3) +
                    (index >= 22 && index < 32 ? 7 : 0)
                let process = ProcessCounter(pid: 7, start: 1, name: "Example Editor",
                                             nanojoules: UInt64(index) * 10_000_000_000)
                let helper = ProcessCounter(pid: 8, start: 2, name: "Example Renderer",
                                            nanojoules: UInt64(index * index) * 500_000_000)
                try store.record(BatteryReadingValue(charge: 89 - Double(index) * 0.19, external: false,
                                                     charging: false, watts: -watts),
                                 on: start.addingTimeInterval(Double(index * 30)),
                                 processes: fixtureDeltas.update([process, helper]))
            }
            try store.endSession()
        }
        for index in 0..<7 {
            let date = now.addingTimeInterval(Double(index - 6) * 86400)
            try store.recordHealth(index < 4 ? 91 : 90, day: Self.dayKey(date))
        }
        live = BatteryReadingValue(charge: 73, external: false, charging: false, watts: -8.4,
                                   minutes: 248, cycles: 280)
    }
}
