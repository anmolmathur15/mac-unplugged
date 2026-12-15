import CSQLite
import Foundation
import XCTest
@testable import BatteryCore

final class InsightsStoreTests: XCTestCase {
    private func time(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    func testContextCollisionRollsBackMigrationBeforeSessionRecovery() throws {
        let path = try legacyPath()
        try execute("CREATE TABLE connected_sample_context(marker TEXT)", path)
        XCTAssertThrowsError(try SessionStore(path: path))
        XCTAssertEqual(try scalar("SELECT COUNT(*) FROM sessions WHERE ended_at IS NULL", path), "1")
        XCTAssertNil(try scalar("SELECT name FROM sqlite_master WHERE name='sample_context'", path))
        try checkIntegrity(path)
    }

    func testReadOnlyReportLeavesLiveSessionOpenAndCannotWrite() throws {
        let path = try legacyPath()
        XCTAssertThrowsError(try SessionStore(readOnlyPath: path + ".missing"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path + ".missing"))
        let writer = try SessionStore(path: path)
        let value = BatteryReadingValue(charge: 50, source: .battery, charging: false, watts: -4)
        try writer.record(value, on: time(3000), processes: [])
        let reader = try SessionStore(readOnlyPath: path)
        let active = try XCTUnwrap(reader.sessions().first)
        XCTAssertNil(active.end)
        XCTAssertThrowsError(try reader.recordHealth(40, day: "2026-02-01"))
        XCTAssertThrowsError(try reader.deleteHistory(before: time(2500)))
        try writer.record(value, on: time(3030), processes: [])
        XCTAssertEqual(try reader.samples(in: active.id).count, 2)
        XCTAssertNil(try reader.sessions().first?.end)
        XCTAssertEqual(try reader.health().map(\.capacity), [91])
        try checkIntegrity(path)
    }

    func testInsightsReopenWithIndependentSourceIDsAndLegacyUnknowns() throws {
        let path = try legacyPath()
        let on = ActivityContext(screenOn: true, foreground: "Synthetic Editor", idle: false)
        let off = ActivityContext(screenOn: false, idle: true)
        do {
            let store = try SessionStore(path: path)
            // First connected sample uses row ID 1, which also exists among legacy unplugged samples.
            let ac = BatteryReadingValue(charge: 50, source: .external, charging: false, watts: 0,
                                         currentMA: 0, voltageV: 12, designMAh: 5800, adapterWatts: 96)
            let battery = BatteryReadingValue(charge: 50, source: .battery, charging: nil, watts: -6,
                                              cycles: 120, capacityMAh: 5100, temperatureC: 29,
                                              currentMA: -500, voltageV: 12)
            try store.record(ac, on: time(3000), processes: [], context: off)
            try store.record(battery, on: time(3030), processes: [], context: on)
            try store.record(battery, on: time(3060), processes: [ProcessEnergy(name: "Test", joules: 7)], context: on)
        }
        let store = try SessionStore(path: path)
        let rows = try store.observations(from: time(0), to: time(3060))
        XCTAssertEqual(rows.map(\.date), [1000, 1030, 2000, 2030, 3000, 3030].map(time))
        XCTAssertNil(rows.first?.reading.currentMA)
        XCTAssertEqual(rows.first?.context, ActivityContext())
        XCTAssertEqual(rows.first?.reading.minutes, 180)
        let charging = try XCTUnwrap(rows.first { $0.reading.source == .external })
        XCTAssertEqual(charging.context, off)
        XCTAssertEqual(charging.reading.currentMA, 0)
        XCTAssertEqual(charging.reading.voltageV, 12)
        XCTAssertEqual(charging.reading.designMAh, 5800)
        XCTAssertEqual(charging.reading.adapterWatts, 96)
        let discharge = try XCTUnwrap(rows.last)
        XCTAssertEqual(discharge.context, on)
        XCTAssertNil(discharge.reading.charging)
        XCTAssertEqual(discharge.reading.currentMA, -500)
        XCTAssertEqual(discharge.reading.cycles, 120)
        XCTAssertEqual(discharge.reading.temperatureC, 29)
        XCTAssertEqual(discharge.reading.capacityMAh, 5100)
        XCTAssertTrue(try store.processTotals(from: time(3030), to: time(3060)).isEmpty)
        XCTAssertEqual(try store.processTotals(from: time(3060), to: time(3100)).map(\.joules), [7])
        try store.clearForeground()
        let cleared = try XCTUnwrap(store.observations(from: time(3030), to: time(3060)).first)
        XCTAssertEqual(cleared.context, ActivityContext(screenOn: true, idle: false))
        XCTAssertEqual(cleared.reading.currentMA, -500)
        try checkIntegrity(path)
    }

    func testSleepUpsertOverlapsAndPagination() throws {
        let store = try SessionStore(path: ":memory:")
        try store.recordSleep(.init(start: time(10), end: nil, before: 80, after: nil))
        XCTAssertEqual(try store.sleeps(from: time(10), to: time(11)).count, 1)
        XCTAssertTrue(try store.sleeps(from: time(11), to: time(500)).isEmpty)
        XCTAssertThrowsError(try store.recordSleep(.init(start: time(10), end: time(9), before: 80, after: 70)))
        try store.recordSleep(.init(start: time(10), end: time(100), before: 80, after: nil))
        try store.recordSleep(.init(start: time(10), end: time(100), before: 80, after: 75))
        XCTAssertEqual(try store.sleeps(from: time(50), to: time(60)).map(\.loss), [5])
        XCTAssertEqual(try store.sleeps(from: time(100), to: time(200)).count, 1)
        XCTAssertTrue(try store.sleeps(from: time(0), to: time(10)).isEmpty)
        for i in 0..<101 {
            for source in [PowerSource.external, .battery] {
                let reading = BatteryReadingValue(charge: 60, source: source, charging: false)
                try store.record(reading, on: time(Double(2 * i + (source == .battery ? 1 : 0))), processes: [])
            }
        }
        XCTAssertEqual(try store.sessions().count, 100)
        XCTAssertEqual(try store.sessions(limit: 200).count, 101)
        XCTAssertEqual(try store.connectedSessions(limit: 200).count, 101)
        XCTAssertEqual(try store.connectedSessions(limit: 1).first?.start, time(200))
        XCTAssertTrue(try store.sessions(limit: -1).isEmpty)
    }

    func testRetentionIsAtomicAndPreservesOpenBoundaryAndLegacyData() throws {
        let path = try legacyPath()
        let store = try SessionStore(path: path)
        let ac = BatteryReadingValue(charge: 65, source: .external, charging: true, currentMA: 400)
        try store.record(ac, on: time(3000), processes: [], context: .init(screenOn: true))
        try store.endSession()
        try store.record(ac, on: time(4000), processes: [])
        try store.recordSleep(.init(start: time(2100), end: time(2400), before: 73, after: 72))
        try execute("CREATE TRIGGER blocked BEFORE DELETE ON connected_samples BEGIN SELECT RAISE(ABORT, 'blocked'); END;", path)
        try store.deleteHistory(before: time(1030))
        XCTAssertThrowsError(try store.deleteHistory(before: time(5000)))
        XCTAssertEqual(try store.sessions().count, 2)
        XCTAssertEqual(try store.processTotals(from: time(0), to: time(5000)).map(\.joules), [3.25])
        try execute("DROP TRIGGER blocked", path)
        try store.deleteHistory(before: time(5000))
        XCTAssertTrue(try store.sessions().isEmpty)
        XCTAssertTrue(try store.processTotals(from: time(0), to: time(5000)).isEmpty)
        XCTAssertTrue(try store.sleeps(from: time(0), to: time(5000)).isEmpty)
        XCTAssertEqual(try store.connectedSessions().map(\.start), [time(4000)])
        XCTAssertEqual(try store.observations(from: time(0), to: time(5000)).map(\.date), [time(4000)])
        XCTAssertEqual(try store.health().count, 1)
        try store.deleteHistory(before: time(2_000_000_000))
        XCTAssertTrue(try store.health().isEmpty)
        XCTAssertEqual(try scalar("SELECT COUNT(*) FROM samples WHERE session_id IS NULL", path), "1")
        XCTAssertEqual(try scalar("SELECT COUNT(*) FROM connected_sample_context", path), "1")
        try checkIntegrity(path)
    }

    private func legacyPath() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("synthetic.sqlite").path
        try execute(String(contentsOf: root.appendingPathComponent("fixtures/history-v1.sql"), encoding: .utf8), path)
        return path
    }

    private func execute(_ sql: String, _ path: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    private func scalar(_ sql: String, _ path: String) throws -> String? {
        var db: OpaquePointer?
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt); sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
        let status = sqlite3_step(stmt)
        if status == SQLITE_DONE { return nil }
        XCTAssertEqual(status, SQLITE_ROW)
        return try String(cString: XCTUnwrap(sqlite3_column_text(stmt, 0)))
    }

    private func checkIntegrity(_ path: String) throws {
        XCTAssertEqual(try scalar("PRAGMA user_version", path), "1")
        XCTAssertEqual(try scalar("PRAGMA integrity_check", path), "ok")
        XCTAssertNil(try scalar("PRAGMA foreign_key_check", path))
    }
}
