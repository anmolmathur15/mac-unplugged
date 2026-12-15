import Foundation
import XCTest
@testable import BatteryCore

final class ConnectedSessionTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 10_000)
    private let accuracy = 1e-10

    func testBalancedEnergyHasNoResidualAndSmallRealFlowSurvives() throws {
        func summary(_ watts: [Double]) -> DirectionalSummary {
            DirectionalSummary(samples: watts.enumerated().map { index, value in
                BatterySample(id: Int64(index), date: start.addingTimeInterval(Double(index * 60)),
                              charge: 60, watts: value)
            })
        }
        let balanced = summary([0, 12, 24, 0, -36, 0])
        XCTAssertEqual(balanced.chargeWh, 0.6, accuracy: accuracy)
        XCTAssertEqual(balanced.dischargeWh, 0.6, accuracy: accuracy)
        XCTAssertEqual(balanced.netWh, 0)
        XCTAssertEqual(balanced.averageWatts, 0)
        XCTAssertGreaterThan(summary([0, 12, 24, 0, -36, 0.0001]).netWh, 0)
        XCTAssertLessThan(summary([-0.0001, -0.0001]).netWh, 0)
    }

    func testThirtyMinutesOfChargingAtTwelveWatts() throws {
        let store = try SessionStore(path: ":memory:")
        for minute in 0...30 {
            try record(store, seconds: Double(minute * 60), watts: 12, charging: true)
        }

        let session = try currentSession(store)
        XCTAssertEqual(try store.connectedSessions().count, 1)
        XCTAssertEqual(session.start, start)
        XCTAssertEqual(session.lastObservation, start.addingTimeInterval(1800))
        XCTAssertNil(session.end)
        let open = try snapshot(store, session.id)
        XCTAssertEqual(open.samples.count, 31)
        XCTAssertEqual(open.summary.chargingSeconds, 1800)
        XCTAssertEqual(open.summary.notChargingSeconds, 0)
        XCTAssertEqual(open.summary.uncertainSeconds, 0)
        try assertEnergy(open.summary, seconds: 1800, charge: 6, discharge: 0, average: 12, coverage: 100)

        try store.endSession()
        XCTAssertEqual(try snapshot(store, session.id).session.end, session.lastObservation)
    }

    func testMissingInteriorObservationSplitsSessionAndReducesWindowCoverage() throws {
        let store = try SessionStore(path: ":memory:")
        for minute in 0...30 where minute != 15 {
            try record(store, seconds: Double(minute * 60), watts: 12, charging: true)
        }

        let sessions = try store.connectedSessions().sorted { $0.start < $1.start }
        XCTAssertEqual(sessions.count, 2)
        let before = try XCTUnwrap(sessions.first)
        let after = try XCTUnwrap(sessions.last)
        XCTAssertNotEqual(before.id, after.id)
        XCTAssertEqual(before.start, start)
        XCTAssertEqual(before.end, start.addingTimeInterval(14 * 60))
        XCTAssertEqual(after.start, start.addingTimeInterval(16 * 60))
        XCTAssertNil(after.end)

        let snapshots = try [after, before].map { try snapshot(store, $0.id) }
        XCTAssertEqual(snapshots.map { $0.samples.count }, [15, 15])
        for result in snapshots {
            try assertEnergy(result.summary, seconds: 840, charge: 2.8, discharge: 0, average: 12, coverage: 100)
        }
        let window = DateInterval(start: start, duration: 1800)
        let summary = DirectionalSummary(segments: snapshots.map(\.samples), window: window)
        try assertEnergy(summary, seconds: 1680, charge: 5.6, discharge: 0, average: 12,
                         coverage: 100 * 28.0 / 30.0)
    }

    func testMissingWattEndpointPreservesConnectionAndChargingDuration() throws {
        let store = try SessionStore(path: ":memory:")
        for minute in 0...30 {
            try record(store, seconds: Double(minute * 60), watts: minute == 15 ? nil : 12, charging: true)
        }
        let session = try currentSession(store)
        XCTAssertEqual(try store.connectedSessions().count, 1)
        let result = try snapshot(store, session.id)
        XCTAssertEqual(result.samples.count, 31)
        let missing = try XCTUnwrap(result.samples.first { $0.date == start.addingTimeInterval(900) })
        XCTAssertNil(missing.watts)
        XCTAssertEqual(result.summary.chargingSeconds, 1800)
        try assertEnergy(result.summary, seconds: 1680, charge: 5.6, discharge: 0, average: 12,
                         coverage: 100 * 28.0 / 30.0)
    }

    func testPauseResumeNegativeFlowAndFullRemainOneSessionAfterReopen() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("connected-fixture.sqlite").path
        let observations: [(charge: Double, watts: Double, charging: Bool)] = [
            (93, 12, true), (94, 12, true), (94, 0, false), (94, 0, false),
            (94, -12, false), (93, -12, false), (93, 12, true), (96, 12, true),
            (100, 0, false), (100, 0, false)
        ]
        let id: String
        do {
            let store = try SessionStore(path: path)
            // Recording begins unplugged, then the first trustworthy external reading opens its own segment.
            try record(store, seconds: -60, source: .battery, watts: -4, charging: false)
            for (minute, value) in observations.enumerated() {
                try record(store, seconds: Double(minute * 60), charge: value.charge,
                           watts: value.watts, charging: value.charging)
            }
            id = try currentSession(store).id
            XCTAssertEqual(try store.connectedSessions().count, 1)
            XCTAssertEqual(try snapshot(store, id).session.start, start)
            XCTAssertNil(try snapshot(store, id).session.end)
            try record(store, seconds: 600, source: .battery, watts: -4, charging: false)
            XCTAssertEqual(try snapshot(store, id).session.end, start.addingTimeInterval(540))
            XCTAssertEqual(try store.sessions().count, 2)
        }
        for _ in 0..<2 {
            let store = try SessionStore(path: path)
            let result = try snapshot(store, id)
            XCTAssertEqual(try store.connectedSessions().count, 1)
            XCTAssertEqual(result.session.start, start)
            XCTAssertEqual(result.session.end, start.addingTimeInterval(540))
            XCTAssertEqual(result.session.lastObservation, result.session.end)
            XCTAssertEqual(result.samples.map(\.charge), observations.map(\.charge))
            XCTAssertEqual(result.samples.map(\.watts), observations.map { Optional($0.watts) })
            XCTAssertEqual(result.samples.map(\.charging), observations.map { Optional($0.charging) })
            XCTAssertEqual(result.summary.chargingSeconds, 120)
            XCTAssertEqual(result.summary.notChargingSeconds, 240)
            XCTAssertEqual(result.summary.uncertainSeconds, 180)
            // In 60 s pairs, a single ±12 W endpoint contributes 0.1 Wh on its side.
            try assertEnergy(result.summary, seconds: 540, charge: 0.7, discharge: 0.4,
                             average: 2, coverage: 100)
            let draining = result.samples.filter { sample in
                (240...300).contains(sample.date.timeIntervalSince(start))
            }
            try assertEnergy(DirectionalSummary(samples: draining), seconds: 60, charge: 0,
                             discharge: 0.2, average: -12, coverage: 100)
        }
    }

    func testZeroOnlyAndMixedSignsHaveDistinctChargeAndDischarge() throws {
        let store = try SessionStore(path: ":memory:")
        try record(store, seconds: 0, watts: 0, charging: false)
        try record(store, seconds: 60, watts: 0, charging: false)
        let id = try currentSession(store).id
        let paused = try snapshot(store, id).summary
        XCTAssertEqual(paused.notChargingSeconds, 60)
        try assertEnergy(paused, seconds: 60, charge: 0, discharge: 0, average: 0, coverage: 100)

        try record(store, seconds: 120, watts: 12, charging: nil)
        try record(store, seconds: 180, watts: -12, charging: false)
        let samples = try snapshot(store, id).samples
        let mixed = DirectionalSummary(samples: Array(samples.suffix(2)))
        XCTAssertEqual(mixed.uncertainSeconds, 60)
        try assertEnergy(mixed, seconds: 60, charge: 0.1, discharge: 0.1, average: 0, coverage: 100)
    }

    func testUnknownAndObservedDisconnectEndAtLastExternalReading() throws {
        let store = try SessionStore(path: ":memory:")
        try record(store, seconds: 0, source: .unknown, watts: 12, charging: true)
        XCTAssertTrue(try store.connectedSessions().isEmpty)
        XCTAssertTrue(try store.sessions().isEmpty)
        try record(store, seconds: 30, watts: 12, charging: nil)
        let first = try currentSession(store)
        try record(store, seconds: 40, source: .unknown, watts: 12, charging: true)
        XCTAssertEqual(try snapshot(store, first.id).session.end, first.start)
        XCTAssertTrue(try store.sessions().isEmpty)

        try record(store, seconds: 50, watts: -5, charging: false)
        let second = try currentSession(store)
        try record(store, seconds: 60, source: .battery, watts: -5, charging: nil)
        XCTAssertEqual(try snapshot(store, second.id).session.end, second.start)
        try record(store, seconds: 70, watts: 5, charging: nil)
        let third = try currentSession(store)
        XCTAssertEqual(Set([first.id, second.id, third.id]).count, 3)
        XCTAssertEqual(try store.sessions().count, 1)
        XCTAssertEqual(try store.connectedSessions().count, 3)
    }

    func testTimestampBoundariesNeverJoinDuplicateReversedOrNonfiniteDates() throws {
        let store = try SessionStore(path: ":memory:")
        try record(store, seconds: 0, watts: 12, charging: true)
        try record(store, seconds: 90, watts: 12, charging: true)
        let first = try currentSession(store)
        try assertEnergy(try snapshot(store, first.id).summary, seconds: 90, charge: 0.3,
                         discharge: 0, average: 12, coverage: 100)

        try record(store, seconds: 90, watts: 12, charging: true)
        let duplicate = try currentSession(store)
        XCTAssertNotEqual(duplicate.id, first.id)
        XCTAssertEqual(try snapshot(store, first.id).session.end, first.lastObservation)
        try record(store, seconds: 80, watts: 12, charging: true)
        let reversed = try currentSession(store)
        XCTAssertNotEqual(reversed.id, duplicate.id)
        XCTAssertEqual(try snapshot(store, duplicate.id).session.end, duplicate.start)

        try record(store, seconds: 171, watts: 12, charging: true)
        let afterGap = try currentSession(store)
        XCTAssertNotEqual(afterGap.id, reversed.id)
        XCTAssertEqual(try snapshot(store, reversed.id).session.end, reversed.start)
        try record(store, seconds: .infinity, watts: 12, charging: true)
        XCTAssertEqual(try snapshot(store, afterGap.id).session.end, afterGap.start)
        XCTAssertEqual(try store.connectedSessions().count, 4)
    }

    func testSingleSampleHasNoAverageOrCoverageAndMissingPairsHaveZeroCoverage() throws {
        let store = try SessionStore(path: ":memory:")
        try record(store, seconds: 0, watts: 12, charging: nil)
        let session = try currentSession(store)
        let single = try snapshot(store, session.id).summary
        XCTAssertNil(single.averageWatts)
        XCTAssertNil(single.coveragePercent)
        XCTAssertEqual(single.measuredSeconds, 0)

        try record(store, seconds: 30, watts: .nan, charging: false)
        let missing = try snapshot(store, session.id)
        XCTAssertNil(missing.samples.last?.watts)
        XCTAssertNil(missing.summary.averageWatts)
        XCTAssertEqual(missing.summary.coveragePercent, 0)
        XCTAssertEqual(missing.summary.measuredSeconds, 0)
        XCTAssertEqual(missing.summary.uncertainSeconds, 30)
    }

    private func record(_ store: SessionStore, seconds: Double, source: PowerSource = .external,
                        charge: Double = 60, watts: Double?, charging: Bool?) throws {
        try store.record(BatteryReadingValue(charge: charge, source: source, charging: charging, watts: watts),
                         on: start.addingTimeInterval(seconds), processes: [])
    }

    private func currentSession(_ store: SessionStore) throws -> ConnectedSession {
        try XCTUnwrap(store.connectedSessions().first { $0.end == nil })
    }

    private func snapshot(_ store: SessionStore, _ id: String) throws -> ConnectedSnapshot {
        try XCTUnwrap(store.connectedSnapshot(in: id))
    }

    private func assertEnergy(_ summary: DirectionalSummary, seconds: Double, charge: Double,
                              discharge: Double, average: Double, coverage: Double,
                              file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(summary.measuredSeconds, seconds, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(summary.chargeWh, charge, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(summary.dischargeWh, discharge, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(summary.netWh, charge - discharge, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(try XCTUnwrap(summary.averageWatts, file: file, line: line),
                       average, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(try XCTUnwrap(summary.coveragePercent, file: file, line: line),
                       coverage, accuracy: accuracy, file: file, line: line)
    }
}
