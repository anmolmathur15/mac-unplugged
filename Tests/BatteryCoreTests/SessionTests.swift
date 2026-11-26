import Foundation
import XCTest
@testable import BatteryCore

final class SessionTests: XCTestCase {
    func testRenamedDatabaseKeepsExistingHistoryAndOverrides() throws {
        let support = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: support) }
        let current = support.appendingPathComponent("mac-unplugged/history.sqlite")
        let legacy = support.appendingPathComponent("Battery Session/history.sqlite")
        XCTAssertEqual(SessionStore.historyURL(in: support, environment: [:]), current)

        try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: legacy)
        XCTAssertEqual(SessionStore.historyURL(in: support, environment: [:]), legacy)

        try FileManager.default.createDirectory(at: current.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: current)
        XCTAssertEqual(SessionStore.historyURL(in: support, environment: [:]), current)
        XCTAssertEqual(SessionStore.historyURL(in: support, environment: [
            "MAC_UNPLUGGED_DB": legacy.path, "BATTERY_SESSION_DB": current.path
        ]), legacy)
        XCTAssertEqual(SessionStore.historyURL(in: support, environment: ["BATTERY_SESSION_DB": legacy.path]), legacy)
    }

    func testProcessCountersDoNotCrossPIDReuseOrReset() {
        var sampler = ProcessDeltas()
        func counter(_ start: UInt64, _ total: UInt64) -> ProcessCounter {
            ProcessCounter(pid: 8, start: start, name: "Editor", nanojoules: total)
        }

        XCTAssertTrue(sampler.update([counter(10, 5_000_000_000)]).isEmpty)
        XCTAssertEqual(sampler.update([counter(10, 7_000_000_000)]).first?.joules, 2)
        XCTAssertTrue(sampler.update([counter(11, 8_000_000_000)]).isEmpty)
        XCTAssertTrue(sampler.update([counter(11, 3_000_000_000)]).isEmpty)
        XCTAssertEqual(sampler.update([counter(11, 4_000_000_000)]).first?.joules, 1)
        sampler.reset()
        XCTAssertTrue(sampler.update([counter(11, 9_000_000_000)]).isEmpty)
    }

    func testPowerConnectionAndSamplingGapsSplitSessions() throws {
        let store = try SessionStore(path: ":memory:")
        let date = Date(timeIntervalSince1970: 1000)
        let unplugged = BatteryReadingValue(charge: 50, external: false, charging: false, watts: -4)
        let plugged = BatteryReadingValue(charge: 50, external: true, charging: false, watts: -1)
        try store.record(unplugged, on: date, processes: [])
        try store.record(unplugged, on: date.addingTimeInterval(30), processes: [])
        try store.record(plugged, on: date.addingTimeInterval(60), processes: [])
        try store.record(unplugged, on: date.addingTimeInterval(90), processes: [])
        try store.record(unplugged, on: date.addingTimeInterval(181), processes: [])
        let sessions = try store.sessions()
        XCTAssertEqual(sessions.count, 3)
        XCTAssertNil(sessions[0].end)
        XCTAssertEqual(sessions[1].end, date.addingTimeInterval(90))
        XCTAssertEqual(sessions[2].end, date.addingTimeInterval(30))
        XCTAssertEqual(try store.samples(in: sessions[2].id).count, 2)
    }

    func testRelaunchClosesSessionAndPreservesMeasurements() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("history.sqlite").path
        let date = Date(timeIntervalSince1970: 1200)
        let reading = BatteryReadingValue(charge: 70, external: false, charging: false)
        do {
            let store = try SessionStore(path: path)
            try store.record(reading, on: date, processes: [])
            try store.record(reading, on: date.addingTimeInterval(30),
                             processes: [ProcessEnergy(name: "Renderer", joules: 4)])
            try store.recordHealth(87, day: "2026-11-25")
            try store.recordHealth(86, day: "2026-11-25")
        }
        let store = try SessionStore(path: path)
        let session = try XCTUnwrap(store.sessions().first)
        let samples = try store.samples(in: session.id)
        XCTAssertEqual(session.end, date.addingTimeInterval(30))
        XCTAssertNil(samples.last?.watts)
        XCTAssertEqual(try store.processes(in: session.id, endingAt: samples.map(\.id)).first?.joules, 4)
        XCTAssertEqual(try store.health().map(\.capacity), [86])
        XCTAssertTrue(try store.intervalCSV(for: session.id).contains(",30.0,,\n"))
    }

    func testEnergyAgainstSharedSparkFixture() throws {
        struct Row: Decodable {
            let session_id: String
            let measured_seconds: Double
            let discharge_wh: Double
            let average_discharge_watts: Double?
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("fixtures")
        let csv = try String(contentsOf: root.appendingPathComponent("intervals.csv"), encoding: .utf8)
        let expected = try JSONDecoder().decode([Row].self, from: Data(contentsOf: root.appendingPathComponent("session-report.json")))
        var summaries: [String: EnergySummary] = [:]
        for line in csv.split(whereSeparator: \.isNewline).dropFirst() {
            let columns = line.split(separator: ",", omittingEmptySubsequences: false)
            summaries[String(columns[0]), default: EnergySummary()].include(
                seconds: Double(columns[1]) ?? 0, start: Double(columns[2]), end: Double(columns[3])
            )
        }
        for row in expected {
            let summary = try XCTUnwrap(summaries[row.session_id])
            XCTAssertEqual(summary.seconds, row.measured_seconds)
            XCTAssertEqual(summary.wattHours, row.discharge_wh, accuracy: 1e-10)
            if let watts = row.average_discharge_watts {
                XCTAssertEqual(try XCTUnwrap(summary.averageWatts), watts, accuracy: 1e-10)
            } else {
                XCTAssertNil(summary.averageWatts)
            }
        }
    }
}
