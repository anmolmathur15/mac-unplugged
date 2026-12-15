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

struct CaptureTime: Sendable {
    let date: Date
    let uptime: TimeInterval

    static func now() -> Self {
        Self(date: Date(), uptime: ProcessInfo.processInfo.systemUptime)
    }

    func continues(_ previous: Self) -> Bool {
        let wall = date.timeIntervalSince(previous.date)
        let elapsed = uptime - previous.uptime
        // Allow subsecond scheduling skew between the two clock reads.
        return wall > 0 && wall <= 90 && elapsed > 0 && elapsed <= 90 && abs(wall - elapsed) < 1
    }
}

@MainActor @Observable
final class Tracker {
    let reminders: ChargeReminders
    let preferences: Preferences
    let activity: (any ActivitySampling)?
    private let reader: ReportReader?
    var page = SectionPage.today
    private var dashboardVisible = false
    private var needsSessionDetail: Bool { reader == nil || (page == .history && dashboardVisible) }
    var period = Period.day
    var selectedDay: Date?
    private(set) var report: ReportData?
    private(set) var reportError: String?
    private(set) var reportRevision = 0
    private(set) var reportTime = Date()
    private(set) var historyLimit = 100
    private(set) var demoTime = Date()
    private var sleepEvent: SleepRecord?
    private var wakeEvent: SleepRecord?
    private var sleepClock: ContinuousClock.Instant?
    private let battery: any BatteryReading
    private let processes: any ProcessReading
    private var store: SessionStore?
    private var processDeltas = ProcessDeltas()
    private var working = false
    private var pendingWake = false
    private var generation = 0
    private var asleep = false
    private var previousCapture: CaptureTime?
    private let appNames: @MainActor () -> [Int32: String]
    private let clock: @Sendable () -> CaptureTime
    private var healthAttempt: Date?
    private(set) var demo: Bool
    private(set) var live: BatteryReadingValue?
    private(set) var observedAt: Date?
    private(set) var connectedSessions: [ConnectedSession] = []
    private(set) var connected: ConnectedSnapshot?
    private(set) var sessions: [UnpluggedSession] = []
    private(set) var samples: [BatterySample] = []
    private(set) var ranked: [ProcessEnergy] = []
    private(set) var health: [HealthReading] = []
    var selected: String? {
        didSet {
            guard selected != oldValue else { return }
            samples = []
            connected = nil
            selectedSampleID = nil
            if needsSessionDetail { reloadSession() }
        }
    }
    var selectedSampleID: Int64? { didSet { reloadRanking() } }
    private(set) var issue: String?
    var comparison: Comparison?
    var comparisonIssue: String?

    init(battery: any BatteryReading = BatteryMonitor(), processes: any ProcessReading = ProcessSampler(),
         demo: Bool = false, emptyDemo: Bool = false, store suppliedStore: SessionStore? = nil,
         reminders suppliedReminders: ChargeReminders? = nil,
         demoAccess: ReminderAuthorization = .authorized,
         activity suppliedActivity: (any ActivitySampling)? = nil,
         appNames: @escaping @MainActor () -> [Int32: String] = Tracker.runningApplications,
         clock: @escaping @Sendable () -> CaptureTime = CaptureTime.now) {
        self.battery = battery
        self.processes = processes
        self.appNames = appNames
        self.clock = clock
        let isolated = demo || emptyDemo
        self.demo = isolated
        let liveURL = !isolated && suppliedStore == nil ? Result { try SessionStore.defaultURL() } : nil
        preferences = Preferences(live: liveURL != nil, demo: isolated)
        activity = liveURL != nil ? ActivitySampler() : suppliedActivity
        if let liveURL, case let .success(url) = liveURL {
            reader = ReportReader(path: url.path)
        } else {
            reader = nil
        }
        if isolated {
            reminders = ChargeReminders(notifier: PreviewNotifier(demoAccess))
        } else if let suppliedReminders {
            reminders = suppliedReminders
        } else if let liveURL, case let .success(url) = liveURL, Bundle.main.bundleURL.pathExtension == "app" {
            reminders = ChargeReminders(notifier: LocalReminderNotifier(),
                                        file: url.appendingPathExtension("reminders.json"))
        } else {
            reminders = ChargeReminders(notifier: PreviewNotifier(.unavailable))
        }
        do {
            if isolated {
                let memory = try SessionStore(path: ":memory:")
                store = memory
                if !emptyDemo { try seed(memory) }
            } else {
                if let suppliedStore { store = suppliedStore }
                else if let liveURL { store = try SessionStore(path: liveURL.get().path) }
            }
            // Even desktops and temporarily unavailable batteries can browse history.
            try refresh()
            if isolated, !emptyDemo { selected = connectedSessions.first?.id }
        } catch { issue = error.localizedDescription }
    }

    private static func runningApplications() -> [Int32: String] {
        let apps = NSWorkspace.shared.runningApplications
        var outer = [String: String]()
        for app in apps where app.activationPolicy == .regular {
            if let path = app.bundleURL?.path, let name = app.localizedName { outer[path] = name }
        }
        // Only fold a helper into a running parent when nested inside its actual .app bundle.
        return apps.reduce(into: [:]) { names, app in
            var name = app.localizedName
            if let path = app.bundleURL?.path, let boundary = path.range(of: ".app/Contents/"),
               let owner = outer[String(path[..<boundary.lowerBound]) + ".app"] { name = owner }
            names[app.processIdentifier] = name
        }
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
        repeat {
            pendingWake = false
            await captureOnce()
            // A wake request during the detached read could not start another capture.
        } while pendingWake && !asleep && !Task.isCancelled
    }

    private func captureOnce() async {
        let ticket = generation
        let battery = battery
        let processes = processes
        let clock = clock
        let (reading, captured) = await Task.detached(priority: .utility) {
            (battery.read(), clock())
        }.value
        guard ticket == generation, !Task.isCancelled else { return }
        var context = activity?.sample(includeApp: preferences.foreground) ?? ActivityContext()
        let revision = reportRevision
        var counters: [ProcessCounter] = []
        if reading?.source == .battery {
            let names = appNames()
            counters = await Task.detached(priority: .utility) { processes.read(names: names) }.value
            guard ticket == generation, !Task.isCancelled else { return }
        }
        if captured.date.timeIntervalSince1970.isFinite { reportTime = captured.date }
        guard captured.date.timeIntervalSince1970.isFinite, captured.uptime.isFinite,
              let reading, (0...100).contains(reading.charge) else {
            live = nil
            observedAt = nil
            endSession()
            return
        }
        live = reading
        observedAt = captured.date
        guard reading.source != .unknown else {
            endSession()
            return
        }
        guard let store else { return }
        do {
            if let previousCapture, !captured.continues(previousCapture) {
                reminders.interrupt()
                try store.endSession()
                processDeltas.reset()
            }
            if reading.source != .battery { processDeltas.reset() }
            let deltas = processDeltas.update(counters)
            if !preferences.foreground || revision != reportRevision {
                context = ActivityContext(screenOn: context.screenOn, idle: context.idle)
            }
            try store.record(reading, on: captured.date, processes: deltas, context: context)
            previousCapture = captured
            reminders.observe(reading, at: captured.date)
        } catch {
            // No replay of a lost observation. Even a short failed disconnect splits history.
            endSession()
            issue = error.localizedDescription
            return
        }
        issue = nil
        if let event = wakeEvent, let end = event.end {
            wakeEvent = nil
            let lag = captured.date.timeIntervalSince(end)
            if (0...30).contains(lag) {
                saveSleep(SleepRecord(start: event.start, end: end, before: event.before, after: reading.charge))
            }
        }
        do { try refresh() }
        catch { issue = error.localizedDescription }
        updateHealthIfNeeded(on: captured.date, ticket: ticket)
    }

    private func updateHealthIfNeeded(on now: Date, ticket: Int) {
        let day = Self.dayKey(now)
        guard health.last?.day != day else { return }
        if let attempt = healthAttempt, Calendar.current.isDate(attempt, inSameDayAs: now),
           now.timeIntervalSince(attempt) <= 3600 { return }
        healthAttempt = now
        let battery = battery
        Task {
            let capacity = await Task.detached(priority: .utility) { battery.readHealth() }.value
            guard ticket == generation, let capacity, let store else { return }
            do {
                try store.recordHealth(capacity, day: day)
                health = try store.health(limit: 365)
            } catch { issue = error.localizedDescription }
        }
    }

    func willSleep(at date: Date = Date()) {
        guard !demo, !asleep else { return }
        let age = observedAt.map { date.timeIntervalSince($0) } ?? .infinity
        let record = SleepRecord(start: date, end: nil,
                                 before: (0...30).contains(age) ? live?.charge : nil, after: nil)
        sleepEvent = record
        sleepClock = .now
        saveSleep(record)
        sleep()
    }

    private func saveSleep(_ event: SleepRecord) {
        do { try store?.recordSleep(event) } catch { issue = error.localizedDescription }
    }

    func sleep() {
        guard !demo else { return }
        wakeEvent = nil
        asleep = true
        pendingWake = false
        live = nil
        observedAt = nil
        endSession()
    }

    func wake(at date: Date = Date()) {
        if let event = sleepEvent, let sleepClock, date > event.start {
            // ContinuousClock advances through system sleep. Reject discontinuous wall clocks.
            let parts = sleepClock.duration(to: .now).components
            let elapsed = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
            if abs(date.timeIntervalSince(event.start) - elapsed) < 2 {
                let ended = SleepRecord(start: event.start, end: date, before: event.before, after: nil)
                saveSleep(ended)
                wakeEvent = ended
            }
        }
        sleepEvent = nil
        sleepClock = nil
        asleep = false
        pendingWake = working
    }

    private func endSession() {
        generation += 1
        reminders.interrupt()
        processDeltas.reset()
        previousCapture = nil
        do {
            try store?.endSession()
            try refresh()
        } catch { issue = error.localizedDescription }
    }

    func loadReport(_ request: ReportQuery) async {
        guard let store else { return }
        do {
            let result: ReportData
            if let reader {
                result = try await reader.read(request, cached: recent)
            } else {
                result = try ReportData.read(store, query: request)
            }
            guard !Task.isCancelled, request == query else { return }
            report = result
            reportError = nil
        } catch {
            if !Task.isCancelled, request == query { reportError = error.localizedDescription }
        }
    }

    func dashboardChanged(visible: Bool) {
        dashboardVisible = visible
        if visible && !demo { reportTime = Date() }
        if visible && page == .history { reloadSession() }
    }

    func loadOlder() {
        historyLimit += 100
        do { try refresh() } catch { issue = error.localizedDescription }
    }

    func forgetActivity() throws {
        guard let store else { throw CocoaError(.fileWriteUnknown) }
        preferences.foreground = false
        try store.clearForeground()
        report = nil
        reportRevision += 1
    }

    func removeOldHistory(before cutoff: Date) throws {
        guard let store, cutoff <= now else { throw CocoaError(.fileWriteUnknown) }
        try store.deleteHistory(before: cutoff)
        report = nil
        reportRevision += 1
        selected = nil
        comparison = nil
        try refresh()
    }

    private func refresh() throws {
        guard let store else { return }
        let unplugged = try store.sessions(limit: historyLimit)
        let powered = try store.connectedSessions(limit: historyLimit)
        // A completed selection cannot gain samples. Reload on the tick that
        // closes it, then keep the immutable detail until selection changes.
        let wasOpen = connected.map { $0.session.end == nil }
            ?? sessions.contains { $0.id == selected && $0.end == nil }
        sessions = unplugged
        connectedSessions = powered
        health = try store.health(limit: 365)
        if selected == nil {
            switch (powered.first, unplugged.first) {
            case let (connection?, discharge?):
                let preferExternal = connection.end == nil ||
                    (discharge.end != nil && connection.start >= discharge.start)
                selected = preferExternal ? connection.id : discharge.id
            default:
                selected = powered.first?.id ?? unplugged.first?.id
            }
        } else if needsSessionDetail && (wasOpen || samples.isEmpty) {
            reloadSession()
        }
    }

    private func reloadSession() {
        guard let store, let selected else { ranked = []; return }
        do {
            if connectedSessions.contains(where: { $0.id == selected }) || connected?.session.id == selected {
                connected = try store.connectedSnapshot(in: selected)
                samples = connected?.samples ?? []
            } else {
                samples = try store.samples(in: selected)
            }
        } catch {
            issue = error.localizedDescription
            connected = nil
            samples = []
        }
        if let id = selectedSampleID, !samples.dropFirst().contains(where: { $0.id == id }) {
            selectedSampleID = nil
        }
        reloadRanking()
    }

    private func reloadRanking() {
        guard connected == nil, !samples.isEmpty, let selected else { ranked = []; return }
        let ids = selectedSampleID.map { [$0] } ?? samples.dropFirst().map(\.id)
        do { ranked = try store?.processes(in: selected, endingAt: ids) ?? [] }
        catch { issue = error.localizedDescription; ranked = [] }
    }

    var intervalSummary: DirectionalSummary? {
        guard let id = selectedSampleID, let index = samples.firstIndex(where: { $0.id == id }),
              index > 0 else { return nil }
        return DirectionalSummary(samples: [samples[index - 1], samples[index]])
    }

    func exportIntervals() throws {
        guard connected == nil, let selected, let store else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "mac-unplugged-intervals.csv"
        if panel.runModal() == .OK, let url = panel.url {
            try store.intervalCSV(for: selected).write(to: url, atomically: true, encoding: .utf8)
        }
    }

    func compare(_ left: String, _ right: String, viaService: Bool = false) async {
        comparison = nil
        comparisonIssue = nil
        guard left != right, let store, sessions.contains(where: { $0.id == left && $0.end != nil }),
              sessions.contains(where: { $0.id == right && $0.end != nil }) else { return }
        if !viaService || demo {
            func summary(_ id: String) throws -> Comparison.Summary {
                let readings = try store.samples(in: id)
                guard let first = readings.first, let last = readings.last else { throw CocoaError(.fileReadCorruptFile) }
                let totals = DirectionalSummary(samples: readings)
                return .init(id: id, durationSeconds: last.date.timeIntervalSince(first.date),
                             chargeLost: first.charge - last.charge,
                             averageDischargeWatts: totals.measuredSeconds > 0
                                 ? totals.dischargeWh * 3600 / totals.measuredSeconds : nil)
            }
            do { comparison = try Comparison(left: summary(left), right: summary(right)) }
            catch { comparisonIssue = error.localizedDescription }
            return
        }
        let revision = reportRevision
        guard var endpoint = URLComponents(string: "http://127.0.0.1:8787/v1/compare") else { return }
        endpoint.queryItems = [URLQueryItem(name: "left", value: left), URLQueryItem(name: "right", value: right)]
        guard let url = endpoint.url else { return }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 5
            let (data, response) = try await URLSession.shared.data(for: request)
            guard revision == reportRevision else { return }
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
        let now = Calendar.current.date(bySettingHour: 18, minute: 30, second: 0, of: Date()) ?? Date()
        demoTime = now
        try seedInsights(store, now: now)
        var fixtureDeltas = ProcessDeltas()
        for session in 0..<2 {
            fixtureDeltas.reset()
            let start = now.addingTimeInterval(Double(session - 1) * 86400 - 5 * 3600)
            for index in 0..<50 {
                let watts = Double(4 + session * 3) + sin(Double(index) / 3) +
                    (index >= 22 && index < 32 ? 7 : 0)
                let process = ProcessCounter(pid: 7, start: 1, name: "Example Editor",
                                             nanojoules: UInt64(index) * 10_000_000_000)
                let helper = ProcessCounter(pid: 8, start: 2, name: "Example Renderer",
                                            nanojoules: UInt64(index * index) * 500_000_000)
                try store.record(BatteryReadingValue(charge: 89 - Double(index) * 0.19, external: false,
                                                     charging: false, watts: -watts, temperatureC: 29 + watts / 3,
                                                     currentMA: -watts / 0.012, voltageV: 12),
                                 on: start.addingTimeInterval(Double(index * 30)),
                                 processes: fixtureDeltas.update([process, helper]),
                                 context: ActivityContext(screenOn: true, foreground: "Example Editor", idle: false))
            }
            try store.endSession()
        }
        for index in 0..<7 {
            let date = now.addingTimeInterval(Double(index - 6) * 86400)
            try store.recordHealth(index < 4 ? 91 : 90, day: Self.dayKey(date))
        }
        try seedConnections(store, now: now)
        live = try seedRecentDischarge(store, now: now)
        observedAt = now
    }
}
