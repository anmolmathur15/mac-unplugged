import CSQLite
import Foundation

private enum SQLValue {
    case number(Double), integer(Int64), text(String), null
    static func optional(_ value: Double?) -> Self { value.map(Self.number) ?? .null }
    static func optional(_ value: Int?) -> Self { value.map { .integer(Int64($0)) } ?? .null }
}

public struct StoreError: LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}

public final class SessionStore {
    private let database: OpaquePointer
    private var activeID: String?
    private var lastDate: Date?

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

    public init(path: String) throws {
        if path != ":memory:" {
            try FileManager.default.createDirectory(at: URL(fileURLWithPath: path).deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
        }
        var handle: OpaquePointer?
        let status = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        guard status == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            throw StoreError(message: "Could not open battery history.")
        }
        database = handle
        sqlite3_busy_timeout(database, 2000)
        do {
            try execute("PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON")
            let version = try query("PRAGMA user_version") { sqlite3_column_int($0, 0) }.first
            guard version == 0 || version == 1 else {
                throw StoreError(message: "The battery history uses a newer database format.")
            }
            if version == 0 {
                try transaction {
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
            }
            try execute("""
                UPDATE sessions SET ended_at = COALESCE(
                    (SELECT MAX(recorded_at) FROM samples WHERE session_id = sessions.id), started_at
                ) WHERE ended_at IS NULL
                """)
        }
    }

    deinit { sqlite3_close(database) }

    public func record(_ reading: BatteryReadingValue, on date: Date, processes: [ProcessEnergy]) throws {
        let contiguous = lastDate.map { let delta = date.timeIntervalSince($0); return delta > 0 && delta <= 90 } ?? false
        let existing = !reading.external && contiguous ? activeID : nil
        let nextID = reading.external ? nil : existing ?? UUID().uuidString.lowercased()
        try transaction {
            if existing == nil { try closeActive() }
            if let nextID, existing == nil {
                try statement("INSERT INTO sessions(id, started_at) VALUES (?, ?)",
                              [.text(nextID), .number(date.timeIntervalSince1970)])
            }
            try statement("""
                INSERT INTO samples(session_id, recorded_at, charge, watts, external, charging, minutes,
                                    cycles, capacity_mah, temperature_c)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, [
                    nextID.map(SQLValue.text) ?? .null, .number(date.timeIntervalSince1970), .number(reading.charge),
                    .optional(reading.watts), .integer(reading.external ? 1 : 0), .integer(reading.charging ? 1 : 0),
                    .optional(reading.minutes), .optional(reading.cycles), .optional(reading.capacityMAh),
                    .optional(reading.temperatureC)
                ])
            let sampleID = sqlite3_last_insert_rowid(database)
            if existing != nil {
                for process in processes {
                    try statement("INSERT INTO process_deltas VALUES (?, ?, ?)",
                                  [.integer(sampleID), .text(process.name), .number(process.joules)])
                }
            }
        }
        activeID = nextID
        lastDate = date
    }

    public func endSession() throws {
        try closeActive()
        activeID = nil
        lastDate = nil
    }

    private func closeActive() throws {
        guard let activeID, let lastDate else { return }
        try statement("UPDATE sessions SET ended_at = ? WHERE id = ?",
                      [.number(lastDate.timeIntervalSince1970), .text(activeID)])
    }

    public func sessions() throws -> [UnpluggedSession] {
        try query("SELECT id, started_at, ended_at FROM sessions ORDER BY started_at DESC LIMIT 100") {
            UnpluggedSession(id: text($0, 0), start: Date(timeIntervalSince1970: sqlite3_column_double($0, 1)),
                                 end: number($0, 2).map(Date.init(timeIntervalSince1970:)))
        }
    }

    public func samples(in session: String) throws -> [BatterySample] {
        try query("""
            SELECT id, recorded_at, charge, watts FROM samples WHERE session_id = ? ORDER BY recorded_at, id
            """, [.text(session)]) {
            BatterySample(id: sqlite3_column_int64($0, 0), date: Date(timeIntervalSince1970: sqlite3_column_double($0, 1)),
                          charge: sqlite3_column_double($0, 2), watts: number($0, 3))
        }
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

    public func health() throws -> [HealthReading] {
        try query("SELECT day, capacity FROM (SELECT * FROM health ORDER BY day DESC LIMIT 90) ORDER BY day") {
            HealthReading(day: text($0, 0), capacity: sqlite3_column_double($0, 1))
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
