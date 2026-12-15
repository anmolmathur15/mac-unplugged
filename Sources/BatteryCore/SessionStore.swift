import CSQLite
import Foundation

private enum SQLValue {
    case number(Double), integer(Int64), text(String), null
    static func optional(_ value: Double?) -> Self {
        guard let value, value.isFinite else { return .null }
        return .number(value)
    }
    static func optional(_ value: Int?) -> Self { value.map { .integer(Int64($0)) } ?? .null }
    static func optional(_ value: Bool?) -> Self { value.map { .integer($0 ? 1 : 0) } ?? .null }
}

public struct StoreError: LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}

public final class SessionStore {
    private let database: OpaquePointer
    private struct Active {
        let id: String
        let source: PowerSource
        let lastDate: Date
    }

    private enum Continuity {
        case normal
        case retry(Date)
        case interrupted

        func permits(_ date: Date) -> Bool {
            switch self {
            case .normal: true
            case .retry(let failed): failed == date
            case .interrupted: false
            }
        }
    }

    private var active: Active?
    private var continuity = Continuity.normal

    public static func defaultURL() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        return historyURL(in: support, environment: ProcessInfo.processInfo.environment)
    }

    static func historyURL(in support: URL, environment: [String: String]) -> URL {
        for key in ["MAC_UNPLUGGED_DB", "BATTERY_SESSION_DB"] {
            if let configured = environment[key], !configured.isEmpty {
                return URL(fileURLWithPath: configured)
            }
        }
        let current = support.appendingPathComponent("mac-unplugged/history.sqlite")
        let legacy = support.appendingPathComponent("Battery Session/history.sqlite")
        if FileManager.default.fileExists(atPath: current.path) { return current }
        return FileManager.default.fileExists(atPath: legacy.path) ? legacy : current
    }

    public convenience init(path: String) throws {
        try self.init(path: path, readOnly: false)
    }

    /// Dedicated report reader. Keep this connection confined to its owning actor.
    public convenience init(readOnlyPath path: String) throws {
        try self.init(path: path, readOnly: true)
    }

    private init(path: String, readOnly: Bool) throws {
        if !readOnly && path != ":memory:" {
            try FileManager.default.createDirectory(at: URL(fileURLWithPath: path).deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
        }
        var handle: OpaquePointer?
        let flags = readOnly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        let status = sqlite3_open_v2(path, &handle, flags, nil)
        guard status == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            throw StoreError(message: "Could not open battery history.")
        }
        database = handle
        sqlite3_busy_timeout(database, 2000)
        let version = try query("PRAGMA user_version") { sqlite3_column_int($0, 0) }.first
        guard version == 0 || version == 1 else {
            throw StoreError(message: "The battery history uses a newer database format.")
        }
        if readOnly {
            guard version == 1, sqlite3_db_readonly(database, "main") == 1 else {
                throw StoreError(message: "Battery history is not ready for reports.")
            }
            return
        }
        try execute("PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON")
        try transaction {
            if version == 0 {
                try execute("""
                    CREATE TABLE sessions(id TEXT PRIMARY KEY, started_at REAL NOT NULL, ended_at REAL);
                    CREATE TABLE samples(
                        id INTEGER PRIMARY KEY, session_id TEXT REFERENCES sessions(id),
                        recorded_at REAL NOT NULL, charge REAL NOT NULL, watts REAL,
                        external INTEGER NOT NULL, charging INTEGER NOT NULL, minutes INTEGER,
                        cycles INTEGER, capacity_mah INTEGER, temperature_c REAL
                    );
                    CREATE INDEX samples_by_session ON samples(session_id, recorded_at, id);
                    CREATE TABLE process_deltas(
                        sample_id INTEGER NOT NULL REFERENCES samples(id), name TEXT NOT NULL,
                        joules REAL NOT NULL, PRIMARY KEY(sample_id, name)
                    );
                    CREATE TABLE health(day TEXT PRIMARY KEY, capacity REAL NOT NULL);
                    PRAGMA user_version = 1;
                    """)
            }
            // Extend v1 without moving or guessing the boundaries of old unlinked readings.
            try execute("""
                CREATE TABLE IF NOT EXISTS connected_sessions(
                    id TEXT PRIMARY KEY, started_at REAL NOT NULL, ended_at REAL
                );
                CREATE TABLE IF NOT EXISTS connected_samples(
                    id INTEGER PRIMARY KEY, session_id TEXT NOT NULL REFERENCES connected_sessions(id),
                    recorded_at REAL NOT NULL, charge REAL NOT NULL, watts REAL,
                    charging INTEGER CHECK(charging IN (0, 1)), minutes INTEGER,
                    cycles INTEGER, capacity_mah INTEGER, temperature_c REAL
                );
                CREATE INDEX IF NOT EXISTS connected_samples_by_session
                    ON connected_samples(session_id, recorded_at, id);
                CREATE INDEX IF NOT EXISTS connected_sessions_by_start
                    ON connected_sessions((ended_at IS NULL), started_at);
                CREATE INDEX IF NOT EXISTS sessions_by_start ON sessions((ended_at IS NULL), started_at);
                CREATE TABLE IF NOT EXISTS sleep_records(
                    started_at REAL PRIMARY KEY NOT NULL, ended_at REAL CHECK(ended_at > started_at),
                    before_charge REAL CHECK(before_charge BETWEEN 0 AND 100),
                    after_charge REAL CHECK(after_charge BETWEEN 0 AND 100)
                );
                SELECT started_at, ended_at, before_charge, after_charge FROM sleep_records LIMIT 0;
                UPDATE sessions SET ended_at = COALESCE(
                    (SELECT MAX(recorded_at) FROM samples WHERE session_id = sessions.id), started_at
                ) WHERE ended_at IS NULL;
                UPDATE connected_sessions SET ended_at = COALESCE(
                    (SELECT MAX(recorded_at) FROM connected_samples WHERE session_id = connected_sessions.id),
                    started_at
                ) WHERE ended_at IS NULL;
                """)
            // Separate foreign keys keep overlapping row IDs in the two v1 tables distinct.
            // A left join returns unknown context for samples from earlier versions.
            for prefix in ["", "connected_"] {
                try execute("""
                    CREATE INDEX IF NOT EXISTS \(prefix)samples_by_time ON \(prefix)samples(recorded_at);
                    CREATE TABLE IF NOT EXISTS \(prefix)sample_context(
                        sample_id INTEGER PRIMARY KEY REFERENCES \(prefix)samples(id) ON DELETE CASCADE,
                        current_ma REAL, voltage_v REAL, design_mah INTEGER, adapter_watts REAL,
                        screen_on INTEGER CHECK(screen_on IN (0, 1)), foreground TEXT,
                        idle INTEGER CHECK(idle IN (0, 1))
                    );
                    SELECT sample_id, current_ma, voltage_v, design_mah, adapter_watts, screen_on, foreground, idle
                        FROM \(prefix)sample_context LIMIT 0;
                    """)
            }
        }
    }

    deinit { sqlite3_close(database) }

    public func record(_ reading: BatteryReadingValue, on date: Date, processes: [ProcessEnergy],
                       context: ActivityContext = .init()) throws {
        let timestamp = date.timeIntervalSince1970
        guard reading.source != .unknown, timestamp.isFinite, (0...100).contains(reading.charge) else {
            try endSession()
            return
        }
        let continuing = active.flatMap { previous -> String? in
            let elapsed = date.timeIntervalSince(previous.lastDate)
            guard previous.source == reading.source, continuity.permits(date),
                  elapsed > 0, elapsed <= 90 else { return nil }
            return previous.id
        }
        let connected = reading.source == .external
        let id = continuing ?? UUID().uuidString.lowercased()
        do {
            try transaction {
                if continuing == nil {
                    try closeActive()
                    let table = connected ? "connected_sessions" : "sessions"
                    try statement("INSERT INTO \(table)(id, started_at) VALUES (?, ?)", [.text(id), .number(timestamp)])
                }
                // V1 samples.charging is NOT NULL. Reserve -1 for an unknown flag there.
                let charging = reading.charging.map { SQLValue.integer($0 ? 1 : 0) }
                let values: [SQLValue] = [
                    .text(id), .number(timestamp), .number(reading.charge), .optional(reading.watts),
                    charging ?? (connected ? .null : .integer(-1)), .optional(reading.minutes),
                    .optional(reading.cycles), .optional(reading.capacityMAh), .optional(reading.temperatureC)
                ]
                if connected {
                    try statement("""
                        INSERT INTO connected_samples(session_id, recorded_at, charge, watts, charging, minutes,
                                                      cycles, capacity_mah, temperature_c)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                        """, values)
                } else {
                    try statement("""
                        INSERT INTO samples(session_id, recorded_at, charge, watts, charging, minutes,
                                            cycles, capacity_mah, temperature_c, external)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 0)
                        """, values)
                }
                let sampleID = sqlite3_last_insert_rowid(database)
                let table = connected ? "connected_sample_context" : "sample_context"
                try statement("""
                    INSERT INTO \(table)(sample_id, current_ma, voltage_v, design_mah, adapter_watts,
                                         screen_on, foreground, idle) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    """, [.integer(sampleID), .optional(reading.currentMA), .optional(reading.voltageV),
                          .optional(reading.designMAh), .optional(reading.adapterWatts), .optional(context.screenOn),
                          context.foreground.map(SQLValue.text) ?? .null, .optional(context.idle)])
                if !connected && continuing != nil {
                    for process in processes {
                        try statement("INSERT INTO process_deltas VALUES (?, ?, ?)",
                                      [.integer(sampleID), .text(process.name), .number(process.joules)])
                    }
                }
            }
        } catch {
            // Permit an exact retry of a rolled-back discharge interval only. Never bridge a lost
            // observation or forget a source transition when the database becomes writable again.
            continuity = !connected && continuing != nil ? .retry(date) : .interrupted
            throw error
        }
        active = Active(id: id, source: reading.source, lastDate: date)
        continuity = .normal
    }

    public func endSession() throws {
        continuity = .interrupted
        try closeActive()
        active = nil
        continuity = .normal
    }

    private func closeActive() throws {
        guard let active else { return }
        let table = active.source == .external ? "connected_sessions" : "sessions"
        try statement("UPDATE \(table) SET ended_at = ? WHERE id = ?",
                      [.number(active.lastDate.timeIntervalSince1970), .text(active.id)])
    }

    public func sessions(limit: Int = 100) throws -> [UnpluggedSession] {
        try query("""
            SELECT id, started_at, ended_at FROM sessions
            ORDER BY (ended_at IS NULL) DESC, started_at DESC, rowid DESC LIMIT ?
            """, [.integer(Int64(max(0, limit)))]) {
            UnpluggedSession(id: text($0, 0), start: Date(timeIntervalSince1970: sqlite3_column_double($0, 1)),
                             end: number($0, 2).map(Date.init(timeIntervalSince1970:)))
        }
    }

    public func samples(in session: String) throws -> [BatterySample] {
        try query("""
            SELECT s.id, s.recorded_at, s.charge, s.watts, s.charging, c.current_ma, c.screen_on
            FROM samples s LEFT JOIN sample_context c ON c.sample_id = s.id
            WHERE s.session_id = ? ORDER BY s.recorded_at, s.id
            """, [.text(session)], row: sample)
    }

    private static let connectedQuery = """
        SELECT id, started_at, ended_at, COALESCE(ended_at,
            (SELECT MAX(recorded_at) FROM connected_samples WHERE session_id = connected_sessions.id), started_at)
        FROM connected_sessions
        """

    public func connectedSessions(limit: Int = 100) throws -> [ConnectedSession] {
        try query(Self.connectedQuery + " ORDER BY (ended_at IS NULL) DESC, started_at DESC, rowid DESC LIMIT ?",
                  [.integer(Int64(max(0, limit)))], row: connectedSession)
    }

    public func connectedSnapshot(in id: String) throws -> ConnectedSnapshot? {
        guard let session = try query(Self.connectedQuery + " WHERE id = ?", [.text(id)],
                                      row: connectedSession).first else { return nil }
        let samples = try query("""
            SELECT s.id, s.recorded_at, s.charge, s.watts, s.charging, c.current_ma, c.screen_on
            FROM connected_samples s LEFT JOIN connected_sample_context c ON c.sample_id = s.id
            WHERE s.session_id = ? ORDER BY s.recorded_at, s.id
            """, [.text(id)], row: sample)
        return ConnectedSnapshot(session: session, samples: samples)
    }

    private func connectedSession(_ row: OpaquePointer) -> ConnectedSession {
        ConnectedSession(id: text(row, 0), start: Date(timeIntervalSince1970: sqlite3_column_double(row, 1)),
                         end: number(row, 2).map(Date.init(timeIntervalSince1970:)),
                         lastObservation: Date(timeIntervalSince1970: sqlite3_column_double(row, 3)))
    }

    private func sample(_ row: OpaquePointer) -> BatterySample {
        let flag = number(row, 4)
        let screen = number(row, 6)
        return BatterySample(id: sqlite3_column_int64(row, 0),
                             date: Date(timeIntervalSince1970: sqlite3_column_double(row, 1)),
                             charge: sqlite3_column_double(row, 2), watts: number(row, 3),
                             charging: flag == 1 ? true : flag == 0 ? false : nil,
                             currentMA: number(row, 5), screenOn: screen == 1 ? true : screen == 0 ? false : nil)
    }

    public func processes(in session: String, endingAt sampleIDs: [Int64]) throws -> [ProcessEnergy] {
        guard let first = sampleIDs.first, let last = sampleIDs.last else { return [] }
        return try query("""
            SELECT p.name, SUM(p.joules) AS energy FROM process_deltas p
            JOIN samples s ON s.id = p.sample_id
            WHERE s.session_id = ? AND s.id BETWEEN ? AND ?
            GROUP BY p.name ORDER BY energy DESC, p.name LIMIT 10
            """, [.text(session), .integer(first), .integer(last)]) {
            ProcessEnergy(name: text($0, 0), joules: sqlite3_column_double($0, 1))
        }
    }

    public func recordHealth(_ capacity: Double, day: String) throws {
        try statement("INSERT INTO health VALUES (?, ?) ON CONFLICT(day) DO UPDATE SET capacity = excluded.capacity",
                      [.text(day), .number(capacity)])
    }

    public func health(limit: Int = 90) throws -> [HealthReading] {
        try query("SELECT day, capacity FROM (SELECT day, capacity FROM health ORDER BY day DESC LIMIT ?) ORDER BY day",
                  [.integer(Int64(max(0, limit)))]) {
            HealthReading(day: text($0, 0), capacity: sqlite3_column_double($0, 1))
        }
    }

    /// Half-open range. Request an extra 90 s at the start for intervals attributed by end date.
    public func observations(from: Date, to: Date) throws -> [BatteryObservation] {
        guard from < to else { return [] }
        func select(connected: Bool) -> String {
            let prefix = connected ? "connected_" : ""
            return """
                SELECT s.recorded_at, s.session_id, \(connected ? 1 : 0), s.charge, s.charging,
                       s.watts, s.minutes, s.cycles, s.capacity_mah, s.temperature_c,
                       c.current_ma, c.voltage_v, c.design_mah, c.adapter_watts,
                       c.screen_on, c.foreground, c.idle
                FROM \(prefix)samples AS s
                LEFT JOIN \(prefix)sample_context AS c ON c.sample_id = s.id
                WHERE s.recorded_at >= ?1 AND s.recorded_at < ?2 AND s.session_id IS NOT NULL
                """
        }
        let sql = select(connected: false) + " UNION ALL " + select(connected: true) + " ORDER BY 1"
        return try query(sql, [.number(from.timeIntervalSince1970), .number(to.timeIntervalSince1970)]) { row in
            func integer(_ index: Int32) -> Int? { number(row, index).flatMap(Int.init(exactly:)) }
            func flag(_ index: Int32) -> Bool? {
                let raw = integer(index)
                return raw == 1 ? true : raw == 0 ? false : nil
            }
            let reading = BatteryReadingValue(
                charge: sqlite3_column_double(row, 3), source: sqlite3_column_int(row, 2) == 1 ? .external : .battery,
                charging: flag(4), watts: number(row, 5), minutes: integer(6), cycles: integer(7),
                capacityMAh: integer(8), temperatureC: number(row, 9), currentMA: number(row, 10),
                voltageV: number(row, 11), designMAh: integer(12), adapterWatts: number(row, 13)
            )
            let foreground = sqlite3_column_type(row, 15) == SQLITE_NULL ? nil : text(row, 15)
            let context = ActivityContext(screenOn: flag(14), foreground: foreground, idle: flag(16))
            return BatteryObservation(sessionID: text(row, 1), date: Date(timeIntervalSince1970: sqlite3_column_double(row, 0)),
                               reading: reading, context: context)
        }
    }

    public func processTotals(from: Date, to: Date) throws -> [ProcessEnergy] {
        try query("""
            SELECT p.name, SUM(p.joules) AS energy FROM samples AS s
            JOIN process_deltas AS p ON p.sample_id = s.id
            WHERE s.recorded_at >= ? AND s.recorded_at < ? AND s.session_id IS NOT NULL
            GROUP BY p.name ORDER BY energy DESC, p.name LIMIT 12
            """, [.number(from.timeIntervalSince1970), .number(to.timeIntervalSince1970)]) {
            ProcessEnergy(name: text($0, 0), joules: sqlite3_column_double($0, 1))
        }
    }

    public func recordSleep(_ record: SleepRecord) throws {
        guard record.start.timeIntervalSince1970.isFinite,
              record.end.map({ $0 > record.start && $0.timeIntervalSince1970.isFinite }) ?? (record.after == nil)
        else { throw StoreError(message: "Invalid sleep boundaries.") }
        try statement("""
            INSERT INTO sleep_records(started_at, ended_at, before_charge, after_charge) VALUES (?, ?, ?, ?)
            ON CONFLICT(started_at) DO UPDATE SET ended_at = excluded.ended_at,
                before_charge = excluded.before_charge, after_charge = excluded.after_charge
            """, [.number(record.start.timeIntervalSince1970), .optional(record.end?.timeIntervalSince1970),
                  .optional(record.before), .optional(record.after)])
    }

    public func sleeps(from: Date, to: Date) throws -> [SleepRecord] {
        guard from < to else { return [] }
        // A missing wake is an event only. Never extend an unresolved sleep across future days.
        return try query("""
            SELECT started_at, ended_at, before_charge, after_charge FROM sleep_records
            WHERE started_at < ?1 AND (ended_at >= ?2 OR (ended_at IS NULL AND started_at >= ?2))
            ORDER BY started_at
            """, [.number(to.timeIntervalSince1970), .number(from.timeIntervalSince1970)]) {
            SleepRecord(start: Date(timeIntervalSince1970: sqlite3_column_double($0, 0)),
                        end: number($0, 1).map(Date.init(timeIntervalSince1970:)),
                        before: number($0, 2), after: number($0, 3))
        }
    }

    public func clearForeground() throws {
        try transaction {
            try execute("""
                UPDATE sample_context SET foreground = NULL WHERE foreground IS NOT NULL;
                UPDATE connected_sample_context SET foreground = NULL WHERE foreground IS NOT NULL;
                """)
        }
    }

    /// Explicit retention action. Keep open, boundary-spanning and ungrouped legacy data.
    public func deleteHistory(before cutoff: Date) throws {
        guard cutoff.timeIntervalSince1970.isFinite else { throw StoreError(message: "Invalid history cutoff.") }
        let day = DateFormatter()
        day.calendar = Calendar(identifier: .gregorian)
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let bound = [SQLValue.number(cutoff.timeIntervalSince1970)]
        try transaction {
            try statement("""
                DELETE FROM process_deltas WHERE sample_id IN (
                    SELECT s.id FROM samples s JOIN sessions a ON a.id = s.session_id WHERE a.ended_at < ?
                )
                """, bound)
            for prefix in ["", "connected_"] {
                // Context rows cascade from each sample. Legacy FKs require deleting children first.
                try statement("""
                    DELETE FROM \(prefix)samples WHERE session_id IN (SELECT id FROM \(prefix)sessions WHERE ended_at < ?)
                    """, bound)
                try statement("DELETE FROM \(prefix)sessions WHERE ended_at < ?", bound)
            }
            try statement("DELETE FROM sleep_records WHERE COALESCE(ended_at, started_at) < ?", bound)
            try statement("DELETE FROM health WHERE day < ?", [.text(day.string(from: cutoff))])
        }
    }

    public func intervalCSV(for session: String) throws -> String {
        let samples = try samples(in: session)
        var rows = ["session_id,elapsed_seconds,start_watts,end_watts"]
        for (start, end) in zip(samples, samples.dropFirst()) {
            let from = start.watts.map { String($0) } ?? ""
            let to = end.watts.map { String($0) } ?? ""
            rows.append("\(session),\(end.date.timeIntervalSince(start.date)),\(from),\(to)")
        }
        return rows.joined(separator: "\n") + "\n"
    }

    private func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    private func statement(_ sql: String, _ values: [SQLValue]) throws {
        _ = try query(sql, values) { _ in () }
    }

    private func query<T>(_ sql: String, _ values: [SQLValue] = [], row: (OpaquePointer) -> T) throws -> [T] {
        var handle: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &handle, nil) == SQLITE_OK, let handle else { throw failure() }
        defer { sqlite3_finalize(handle) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32
            switch value {
            case .number(let value): result = sqlite3_bind_double(handle, index, value)
            case .integer(let value): result = sqlite3_bind_int64(handle, index, value)
            case .text(let value): result = sqlite3_bind_text(handle, index, value, -1, transient)
            case .null: result = sqlite3_bind_null(handle, index)
            }
            guard result == SQLITE_OK else { throw failure() }
        }
        var rows: [T] = []
        var result = sqlite3_step(handle)
        while result == SQLITE_ROW {
            rows.append(row(handle))
            result = sqlite3_step(handle)
        }
        guard result == SQLITE_DONE else { throw failure() }
        return rows
    }

    private func failure() -> StoreError {
        StoreError(message: String(cString: sqlite3_errmsg(database)))
    }

    private func text(_ statement: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
    }

    private func number(_ statement: OpaquePointer, _ column: Int32) -> Double? {
        sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : sqlite3_column_double(statement, column)
    }
}
