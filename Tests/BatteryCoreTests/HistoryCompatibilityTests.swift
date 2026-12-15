import CSQLite
import Foundation
import XCTest
@testable import BatteryCore

final class HistoryCompatibilityTests: XCTestCase {
    private let completed = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    private let interrupted = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"

    func testExactGapClockChangesAndExplicitEnd() throws {
        let store = try SessionStore(path: ":memory:")
        let reading = BatteryReadingValue(charge: 50, external: false, charging: false, watts: -4)
        func record(_ time: Double) throws {
            try store.record(reading, on: Date(timeIntervalSince1970: time), processes: [])
        }
        try record(1000)
        try record(1090)
        XCTAssertEqual(try store.sessions().count, 1)
        try record(1090)
        try record(1080)
        try store.endSession()
        try record(1081)
        let sessions = try store.sessions()
        XCTAssertEqual(sessions.count, 4)
        XCTAssertEqual(sessions.compactMap { $0.end?.timeIntervalSince1970 }.sorted(), [1080, 1090, 1090])
        let active = try XCTUnwrap(sessions.first { $0.end == nil })
        XCTAssertEqual(active.start.timeIntervalSince1970, 1081)
    }

    func testFailedProcessInsertRollsBackSampleAndAllowsRetry() throws {
        let path = try temporaryHistory()
        let store = try SessionStore(path: path)
        let reading = BatteryReadingValue(charge: 50, external: false, charging: false, watts: -4)
        let start = Date(timeIntervalSince1970: 1000)
        let process = ProcessEnergy(name: "SyntheticRenderer", joules: 1)
        try store.record(reading, on: start, processes: [])
        let id = try XCTUnwrap(store.sessions().first?.id)
        let next = start.addingTimeInterval(30)
        // Duplicate process keys fail after the sample insert in the same transaction.
        XCTAssertThrowsError(try store.record(reading, on: next, processes: [process, process]))
        XCTAssertEqual(try store.samples(in: id).count, 1)
        XCTAssertEqual(try values("SELECT count(*) FROM process_deltas", at: path), ["0"])
        try store.record(reading, on: next, processes: [process])
        XCTAssertEqual(try store.samples(in: id).count, 2)
        try checkIntegrity(at: path)
    }

    func testVersionOneHistorySurvivesRecoveryAndSecondOpen() throws {
        let path = try temporaryHistory()
        try execute(versionOneSQL(), at: path)
        for _ in 0..<2 {
            let store = try SessionStore(path: path)
            XCTAssertTrue(try store.connectedSessions().isEmpty)
            let sessions = try store.sessions()
            XCTAssertEqual(sessions.map(\.id), [interrupted, completed])
            XCTAssertEqual(sessions.map { $0.end?.timeIntervalSince1970 }, [2030, 1030])
            XCTAssertEqual(try store.samples(in: interrupted).map(\.watts), [-9, nil])
            XCTAssertEqual(try store.samples(in: completed).map(\.charge), [70, 69])
            let processes = try store.processes(in: completed, endingAt: [2])
            XCTAssertEqual(processes.map(\.name), ["SyntheticRenderer"])
            XCTAssertEqual(processes.map(\.joules), [3.25])
            XCTAssertEqual(try store.health().map(\.capacity), [91])
            let csv = try store.intervalCSV(for: completed)
            XCTAssertTrue(csv.contains("\(completed),30.0,-8.0,-4.0\n"))
            XCTAssertFalse(csv.contains("SyntheticRenderer"))
        }
        XCTAssertEqual(try values("""
            SELECT id FROM samples WHERE session_id IS NULL AND external = 1
                AND charging = 1 AND watts = 12 AND capacity_mah = 5000
            """, at: path), ["3"])
        try checkIntegrity(at: path)
    }

    func testFutureVersionRejectedBeforeRecoveringOpenSessions() throws {
        let path = try temporaryHistory()
        try execute(versionOneSQL() + "\nPRAGMA user_version = 999;", at: path)
        XCTAssertThrowsError(try SessionStore(path: path)) { error in
            XCTAssertTrue(error is StoreError)
        }
        XCTAssertEqual(try values("PRAGMA journal_mode", at: path), ["delete"])
        XCTAssertEqual(try values("PRAGMA user_version", at: path), ["999"])
        XCTAssertEqual(try values("SELECT id FROM sessions WHERE ended_at IS NULL", at: path), [interrupted])
        XCTAssertEqual(try values("SELECT count(*) FROM samples", at: path), ["5"])
        try checkIntegrity(at: path)
    }

    func testFailedSchemaCreationRollsBackWithoutLosingExistingTable() throws {
        let path = try temporaryHistory()
        // The last CREATE TABLE in v1 will collide after earlier DDL has succeeded.
        try execute("CREATE TABLE health(marker TEXT); INSERT INTO health VALUES ('keep');", at: path)
        XCTAssertThrowsError(try SessionStore(path: path))
        XCTAssertEqual(try values("PRAGMA user_version", at: path), ["0"])
        XCTAssertEqual(try values("SELECT name FROM sqlite_master WHERE type = 'table'", at: path), ["health"])
        XCTAssertEqual(try values("SELECT marker FROM health", at: path), ["keep"])
        try checkIntegrity(at: path)
    }

    func testFailedV1ExtensionRollsBackBeforeRecoveryAndCanRetry() throws {
        let path = try temporaryHistory()
        // A conflicting structure causes index creation to fail after creating connected_sessions.
        try execute(versionOneSQL() + "\nCREATE TABLE connected_samples(marker TEXT);", at: path)
        XCTAssertThrowsError(try SessionStore(path: path))
        XCTAssertEqual(try values("PRAGMA user_version", at: path), ["1"])
        XCTAssertTrue(try values("SELECT name FROM sqlite_master WHERE name='connected_sessions'", at: path).isEmpty)
        XCTAssertEqual(try values("SELECT id FROM sessions WHERE ended_at IS NULL", at: path), [interrupted])
        try checkIntegrity(at: path)

        try execute("ALTER TABLE connected_samples RENAME TO synthetic_collision", at: path)
        let store = try SessionStore(path: path)
        XCTAssertEqual(try store.sessions().first?.end?.timeIntervalSince1970, 2030)
        XCTAssertTrue(try store.connectedSessions().isEmpty)
        try checkIntegrity(at: path)
    }

    func testConnectedHistoryRecoversOnceAndKeepsV1ReadersIsolated() throws {
        let path = try temporaryHistory()
        try execute(versionOneSQL(), at: path)
        let start = Date(timeIntervalSince1970: 3000)
        let reading = BatteryReadingValue(charge: 70, source: .external, charging: true, watts: 12)
        let id: String
        do {
            let store = try SessionStore(path: path)
            try store.record(reading, on: start, processes: [])
            id = try XCTUnwrap(store.connectedSessions().first?.id)
            let unknown = BatteryReadingValue(charge: 71, source: .external, charging: nil, watts: .infinity)
            try store.record(unknown, on: start.addingTimeInterval(30),
                             processes: [ProcessEnergy(name: "IgnoredOnAC", joules: 1)])
            let live = try XCTUnwrap(store.connectedSnapshot(in: id))
            XCTAssertNil(live.session.end)
            XCTAssertEqual(live.session.lastObservation, start.addingTimeInterval(30))
        }
        for _ in 0..<2 {
            let store = try SessionStore(path: path)
            XCTAssertEqual(try store.connectedSessions().map(\.id), [id])
            let snapshot = try XCTUnwrap(store.connectedSnapshot(in: id))
            XCTAssertEqual(snapshot.session.end, start.addingTimeInterval(30))
            XCTAssertEqual(snapshot.session.lastObservation, snapshot.session.end)
            XCTAssertEqual(snapshot.samples.map(\.charging), [true, nil])
            XCTAssertEqual(snapshot.samples.map(\.watts), [12, nil])
            XCTAssertTrue(try store.samples(in: id).isEmpty)
            XCTAssertNil(try store.connectedSnapshot(in: completed))
            XCTAssertEqual(try values("PRAGMA user_version", at: path), ["1"])
            XCTAssertEqual(try values("SELECT count(*) FROM samples", at: path), ["5"])
            XCTAssertEqual(try values("SELECT count(*) FROM process_deltas", at: path), ["1"])
            try checkIntegrity(at: path)
        }
        let store = try SessionStore(path: path)
        try store.record(reading, on: start.addingTimeInterval(60), processes: [])
        XCTAssertEqual(try store.connectedSessions().count, 2)
        XCTAssertNotEqual(try store.connectedSessions().first?.id, id)
        try checkIntegrity(at: path)
    }

    func testFailedDisconnectCannotJoinLaterExternalReading() throws {
        let path = try temporaryHistory()
        let store = try SessionStore(path: path)
        let start = Date(timeIntervalSince1970: 3000)
        let connected = BatteryReadingValue(charge: 60, source: .external, charging: true, watts: 10)
        let unplugged = BatteryReadingValue(charge: 60, source: .battery, charging: nil, watts: -4)
        try store.record(connected, on: start, processes: [])
        let id = try XCTUnwrap(store.connectedSessions().first?.id)
        try execute("""
            CREATE TRIGGER reject_sample BEFORE INSERT ON samples
            BEGIN SELECT RAISE(ABORT, 'no room'); END;
            """, at: path)
        XCTAssertThrowsError(try store.record(unplugged, on: start.addingTimeInterval(30), processes: []))
        XCTAssertTrue(try store.sessions().isEmpty)
        XCTAssertNil(try store.connectedSnapshot(in: id)?.session.end)
        try execute("DROP TRIGGER reject_sample", at: path)
        try store.record(connected, on: start.addingTimeInterval(60), processes: [])
        XCTAssertEqual(try store.connectedSessions().count, 2)
        XCTAssertEqual(try store.connectedSnapshot(in: id)?.session.end, start)
        try store.record(unplugged, on: start.addingTimeInterval(90), processes: [])
        let dischargeID = try XCTUnwrap(store.sessions().first?.id)
        XCTAssertEqual(try store.samples(in: dischargeID).map(\.charging), [nil])
        try checkIntegrity(at: path)
    }

    func testLostWriteAndFailedEndBothInterruptConnectedContinuity() throws {
        let path = try temporaryHistory()
        let store = try SessionStore(path: path)
        let start = Date(timeIntervalSince1970: 3000)
        let reading = BatteryReadingValue(charge: 60, source: .external, charging: false, watts: 0)
        func record(_ seconds: Double) throws {
            try store.record(reading, on: start.addingTimeInterval(seconds), processes: [])
        }
        try record(0)
        try execute("""
            CREATE TRIGGER reject_sample BEFORE INSERT ON connected_samples
            BEGIN SELECT RAISE(ABORT, 'no room'); END;
            """, at: path)
        XCTAssertThrowsError(try record(30))
        try execute("DROP TRIGGER reject_sample", at: path)
        try record(60)
        try execute("""
            CREATE TRIGGER reject_close BEFORE UPDATE ON connected_sessions
            BEGIN SELECT RAISE(ABORT, 'no room'); END;
            """, at: path)
        XCTAssertThrowsError(try store.endSession())
        try execute("DROP TRIGGER reject_close", at: path)
        try record(90)
        let sessions = try store.connectedSessions()
        XCTAssertEqual(sessions.map(\.end), [nil, start.addingTimeInterval(60), start])
        XCTAssertEqual(try values("SELECT count(*) FROM connected_samples", at: path), ["3"])
        try checkIntegrity(at: path)
    }

    func testLostDischargeSampleSplitsUnlessRetriedAtSameTime() throws {
        let store = try SessionStore(path: ":memory:")
        let reading = BatteryReadingValue(charge: 50, external: false, charging: false, watts: -4)
        let start = Date(timeIntervalSince1970: 1000)
        let process = ProcessEnergy(name: "SyntheticRenderer", joules: 1)
        try store.record(reading, on: start, processes: [])
        XCTAssertThrowsError(try store.record(reading, on: start.addingTimeInterval(30), processes: [process, process]))
        try store.record(reading, on: start.addingTimeInterval(60), processes: [process])
        XCTAssertEqual(try store.sessions().map(\.end), [nil, start])
    }

    private func temporaryHistory() throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("history.sqlite").path
    }

    private func versionOneSQL() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("fixtures/history-v1.sql"), encoding: .utf8)
    }

    private func checkIntegrity(at path: String) throws {
        XCTAssertEqual(try values("PRAGMA integrity_check", at: path), ["ok"])
        XCTAssertEqual(try values("PRAGMA foreign_key_check", at: path), [])
    }

    private func execute(_ sql: String, at path: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        try check(sqlite3_open(path, &db), db)
        try check(sqlite3_exec(db, sql, nil, nil, nil), db)
    }

    private func values(_ sql: String, at path: String) throws -> [String] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        try check(sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil), db)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        try check(sqlite3_prepare_v2(db, sql, -1, &statement, nil), db)
        var rows: [String] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            rows.append(String(cString: try XCTUnwrap(sqlite3_column_text(statement, 0))))
            status = sqlite3_step(statement)
        }
        if status != SQLITE_DONE { try check(status, db) }
        return rows
    }

    private func check(_ status: Int32, _ db: OpaquePointer?) throws {
        guard status == SQLITE_OK else {
            throw NSError(domain: "SQLite", code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))
            ])
        }
    }
}
