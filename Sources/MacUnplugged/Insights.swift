import AppKit
import BatteryCore
import SwiftUI

enum SectionPage: String, CaseIterable, Identifiable {
    case today = "Today", usage = "Usage", performance = "Performance", health = "Health"
    case sleep = "Sleep", history = "Sessions", settings = "Settings"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .today: "sun.max.fill"
        case .usage: "chart.bar.fill"
        case .performance: "bolt.fill"
        case .health: "heart.fill"
        case .sleep: "moon.fill"
        case .history: "clock.arrow.circlepath"
        case .settings: "gearshape.fill"
        }
    }
}

enum Appearance: String, CaseIterable {
    case system = "System", light = "Light", dark = "Dark", black = "Black"
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark, .black: .dark
        }
    }
}

@MainActor @Observable
final class Preferences {
    private let defaults: UserDefaults?
    var appearance: Appearance { didSet { defaults?.set(appearance.rawValue, forKey: "appearance") } }
    var foreground: Bool { didSet { defaults?.set(foreground, forKey: "foreground") } }
    var tips: Bool { didSet { defaults?.set(!tips, forKey: "tipsDismissed") } }
    var menuWatts: Bool { didSet { defaults?.set(menuWatts, forKey: "menuWatts") } }
    var showCPU: Bool { didSet { defaults?.set(showCPU, forKey: "showCPU") } }
    var showTaskCPU: Bool { didSet { defaults?.set(showTaskCPU, forKey: "showTaskCPU") } }
    var design: Int? { didSet { defaults?.set(design, forKey: "referenceMAh") } }

    init(live: Bool, demo: Bool) {
        let suite: UserDefaults? = live ? .standard : nil
        defaults = suite
        appearance = Appearance(rawValue: suite?.string(forKey: "appearance") ?? "") ?? .system
        foreground = suite?.bool(forKey: "foreground") ?? demo
        tips = !(suite?.bool(forKey: "tipsDismissed") ?? true)
        menuWatts = suite?.bool(forKey: "menuWatts") ?? false
        showCPU = suite?.bool(forKey: "showCPU") ?? demo
        showTaskCPU = suite?.bool(forKey: "showTaskCPU") ?? demo
        let capacity = suite?.integer(forKey: "referenceMAh") ?? (demo ? 5000 : 0)
        design = (500...30000).contains(capacity) ? capacity : nil
    }
}

struct ReportQuery: Equatable, Sendable {
    let period: Period
    let day: Date
    let now: Date
    let target: Int
    let design: Int?
    let revision: Int
}

struct ReportData: Sendable {
    let recent: [BatteryObservation]
    let usage: UsageReport
    let today: UsageReport
    let processes: [ProcessEnergy]
    let sleeps: [SleepRecord]
    let performance: PerformanceReport

    static func read(_ store: SessionStore, query: ReportQuery, cached: [BatteryObservation] = []) throws -> Self {
        let now = query.now
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: now) ?? now
        let end = now.addingTimeInterval(0.001)
        // Re-read the tail to avoid reloading a month of high-frequency telemetry on every tick.
        // A backward clock jump can put cached rows ahead of the live writer.
        // Rebuild in that case so even a short jump cannot mask a new observation.
        let last = cached.last?.date ?? cutoff
        let tail = last > now ? cutoff : max(cutoff, last.addingTimeInterval(-90))
        let recent = cached.filter { $0.date >= cutoff && $0.date < tail } +
            (try store.observations(from: tail, to: end))
        let range = query.period.interval(containing: query.day)
        let from = range.start.addingTimeInterval(-90)
        let periodEnd = min(range.end, end)
        let dayStart = Calendar.current.startOfDay(for: now).addingTimeInterval(-90)
        let today = UsageReport(observations: recent.filter { $0.date >= dayStart }, period: .day, date: now)
        let usage: UsageReport
        if query.period == .day && Calendar.current.isDate(now, inSameDayAs: query.day) {
            usage = today
        } else {
            // The chosen calendar month may begin just before the rolling 30-day cache.
            var samples = from < cutoff ? try store.observations(from: from, to: min(cutoff, periodEnd)) : []
            if periodEnd > cutoff {
                if samples.isEmpty && from <= cutoff {
                    samples = recent
                } else {
                    samples.append(contentsOf: recent.lazy.filter { $0.date >= from && $0.date < periodEnd })
                }
            }
            usage = UsageReport(observations: samples, period: query.period, date: query.day)
        }
        return ReportData(recent: recent, usage: usage, today: today,
                          processes: try store.processTotals(from: range.start, to: periodEnd),
                          sleeps: try store.sleeps(from: range.start, to: periodEnd),
                          performance: PerformanceReport(observations: recent, now: now, target: query.target,
                                                         referenceMAh: query.design))
    }
}

/// A single background reader never owns or changes the live writer's session.
actor ReportReader {
    private let path: String
    init(path: String) { self.path = path }

    func read(_ query: ReportQuery, cached: [BatteryObservation]) throws -> ReportData {
        try Task.checkCancellation()
        return try ReportData.read(SessionStore(readOnlyPath: path), query: query, cached: cached)
    }
}

extension Tracker {
    var referenceMAh: Int? {
        get { preferences.design }
        set { preferences.design = newValue.flatMap { (500...30000).contains($0) ? $0 : nil } }
    }

    var hasFreshReading: Bool {
        guard let live, live.source != .unknown, let observedAt, let last = recent.last,
              abs(last.date.timeIntervalSince(observedAt)) < 0.001 else { return false }
        return (-1...90).contains(now.timeIntervalSince(observedAt))
    }

    var recent: [BatteryObservation] { report?.recent ?? [] }
    var performance: PerformanceReport {
        report?.performance ?? PerformanceReport(observations: [], now: now, target: reminders.preferences.target,
                                                referenceMAh: referenceMAh)
    }

    var now: Date { demo ? demoTime : reportTime }
    var date: Date { selectedDay ?? now }
    var query: ReportQuery {
        ReportQuery(period: period, day: date, now: now, target: reminders.preferences.target,
                    design: referenceMAh, revision: reportRevision)
    }

    func shift(_ direction: Int) {
        let range = period.interval(containing: date)
        let next = Calendar.current.date(byAdding: period.component, value: direction, to: range.start) ?? date
        selectedDay = next >= period.interval(containing: now).start ? nil : next
    }

    func exportReport() throws {
        guard let report, report.usage.window == period.interval(containing: date) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "mac-unplugged-usage.csv"
        panel.message = "Includes bucket times, durations, level changes, energy, current totals and peak temperature. App names and IDs are excluded."
        if panel.runModal() == .OK, let url = panel.url {
            try report.usage.csv.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
