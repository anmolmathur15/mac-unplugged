import Foundation
import IOKit.ps
import XCTest
@testable import BatteryCore

final class PerformanceTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1_700_000_000)

    private func run(_ index: Int, from level: Double, change: Double, minutes: Int = 30,
                     screen: Bool? = true, watts: Double = 12, current: Double? = nil,
                     cycles: Int = 100, design: Int = 5_000) -> [BatteryObservation] {
        let charging = change > 0
        return (0...minutes).map { minute in
            let charge = level + change * Double(minute) / Double(minutes)
            let reading = BatteryReadingValue(charge: charge, external: charging, charging: charging,
                                               watts: charging ? watts : -watts, cycles: cycles,
                                               capacityMAh: 4_500, currentMA: current, designMAh: design)
            return BatteryObservation(sessionID: String(index),
                                      date: epoch.addingTimeInterval(Double(index * 7200 + minute * 60)),
                                      reading: reading, context: ActivityContext(screenOn: screen, idle: false))
        }
    }

    private func report(_ rows: [BatteryObservation], delay: Double = 0, target: Int = 80,
                        reference: Int? = 5_000) -> PerformanceReport {
        PerformanceReport(observations: rows, now: (rows.last?.date ?? epoch).addingTimeInterval(delay),
                          target: target, referenceMAh: reference)
    }

    func testIndependentTelemetryFieldsAndAdapterMetadata() throws {
        let monitor = BatteryMonitor()
        let fields: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType,
                                     kIOPSCurrentCapacityKey: 70, kIOPSMaxCapacityKey: 100]
        let charging: [String: Any] = [
            "ExternalConnected": true, "Voltage": 12_000, "InstantAmperage": UInt32(4_294_966_296),
            "Temperature": 3150, "DesignCapacity": 5000
        ]
        let row = try XCTUnwrap(monitor.reading(description: fields, registry: charging, adapterWatts: 96))
        XCTAssertEqual(row.currentMA, -1_000)
        XCTAssertEqual(row.voltageV, 12)
        XCTAssertEqual(row.watts, -12)
        XCTAssertEqual(row.designMAh, 5_000)
        XCTAssertEqual(row.temperatureC, 31.5)
        XCTAssertEqual(row.adapterWatts, 96)

        let invalid = try XCTUnwrap(monitor.reading(description: fields, registry: [
            "ExternalConnected": false, "Voltage": 12, "Amperage": 0, "Temperature": 28_000, "DesignCapacity": 0
        ], adapterWatts: 96))
        XCTAssertEqual(invalid.currentMA, 0)
        XCTAssertNil(invalid.voltageV)
        XCTAssertNil(invalid.watts)
        XCTAssertNil(invalid.designMAh)
        XCTAssertNil(invalid.temperatureC)
        XCTAssertNil(invalid.adapterWatts)
    }

    func testLiveProjectionsRejectShortFlatStalePausedOrInterruptedRuns() {
        let charging = run(0, from: 55, change: 5)
        let reportCharging = report(charging)
        XCTAssertEqual(reportCharging.ratePPH, 10)
        XCTAssertEqual(reportCharging.minutesToTarget, 120)
        XCTAssertEqual(reportCharging.minutesToFull, 240)
        XCTAssertNil(reportCharging.minutesToEmpty)
        XCTAssertNil(report(charging, target: 55).minutesToTarget)
        XCTAssertNil(report(charging, delay: 91).minutesToTarget)
        let discharge = run(0, from: 50, change: -2, minutes: 10)
        let unplugged = report(discharge)
        XCTAssertEqual(unplugged.ratePPH, -12)
        XCTAssertEqual(unplugged.minutesToEmpty, 240)
        XCTAssertNil(unplugged.minutesToFull)
        XCTAssertNil(report(run(0, from: 50, change: -3, minutes: 9)).ratePPH)
        XCTAssertNil(report(run(0, from: 50, change: -1)).ratePPH)
        var broken = discharge
        broken.remove(at: 6)
        XCTAssertNil(report(broken).ratePPH)
        let pause = BatteryObservation(sessionID: "0", date: epoch.addingTimeInterval(1_830),
                                       reading: .init(charge: 60, external: true, charging: false, watts: 0))
        XCTAssertNil(report(charging + [pause]).ratePPH)
        XCTAssertNil(report([]).ratePPH)
    }

    func testIndependentScenarioSessionsAndWalkForwardValidation() throws {
        let historical = (0..<3).flatMap { run($0, from: 85, change: -5) }
        let current = run(5, from: 65, change: -5)
        let baseline = report(historical + current)
        XCTAssertEqual(baseline.mixed.lossPPH, 10)
        XCTAssertEqual(baseline.screenOn.remainingMinutes, 360)
        XCTAssertEqual(baseline.active.remainingMinutes, 360)
        XCTAssertNil(baseline.idle.remainingMinutes)
        XCTAssertEqual(baseline.screenOn.fullMinutes, 600)
        XCTAssertNil(baseline.screenOff.lossPPH)
        XCTAssertNil(baseline.mixed.medianErrorMinutes)
        XCTAssertNil(report(historical).screenOn.lossPPH, "An ongoing session cannot train its own forecast")

        let result = report(historical + run(3, from: 85, change: -6) + current)
        XCTAssertEqual(result.screenOn.windows, 4)
        XCTAssertEqual(result.mixed.predictions, 1)
        XCTAssertEqual(result.mixed.medianErrorMinutes, 6)
        XCTAssertEqual(result.mixed.lossPPH, 10.5)
        let outlier = run(4, from: 90, change: -20, screen: false)
        XCTAssertNil(report(historical + outlier + current).mixed.lossPPH)
        XCTAssertEqual(report(historical + outlier + current).screenOn.windows, 3)
        let off = (0..<3).flatMap { run($0, from: 80, change: -2, screen: false) }
        XCTAssertEqual(report(off + current).screenOff.fullMinutes, 1_500)
    }

    func testLiveValidationUsesOnlyInitialWindowToPredictHeldOutEndpoint() throws {
        // Gain 10 pp in 10 minutes, then 10 pp in 20 minutes. Projecting
        // 10 minutes at minute ten misses the actual crossing by 10 minutes.
        let initial = run(0, from: 60, change: 10, minutes: 10)
        let taper = run(0, from: 65, change: 15, minutes: 30).dropFirst(11)
        let charge = report(initial + taper, delay: 91).targetValidation
        XCTAssertEqual(charge.attempts, 1)
        XCTAssertEqual(charge.predictions, 1)
        XCTAssertEqual(try XCTUnwrap(charge.medianErrorMinutes), 10, accuracy: 1e-8)
        let drain = report(run(0, from: 80, change: -6), delay: 91).drainValidation
        XCTAssertEqual(try XCTUnwrap(drain.medianErrorMinutes), 0, accuracy: 1e-8)
        XCTAssertEqual(report(initial, delay: 91).targetValidation.predictions, 0)
    }

    func testCapacityRequiresFiveValidRunsAndMatchingReference() throws {
        let sessions = (0..<5).flatMap { run($0, from: 20, change: 60, minutes: 60, current: 3_000) }
        XCTAssertNil(report(sessions).estimatedMAh)
        let closed = report(sessions, delay: 91)
        XCTAssertEqual(closed.relativeCapacityPercent, 90)
        XCTAssertEqual(try XCTUnwrap(closed.estimatedMAh), 5_000, accuracy: 1e-8)
        XCTAssertNil(report(sessions, delay: 91, reference: nil).estimatedMAh)
        XCTAssertNil(report(sessions, delay: 91, reference: 7_000).relativeCapacityPercent)
        let missing = run(5, from: 20, change: 60, minutes: 60)
        let extreme = run(6, from: 20, change: 60, minutes: 60, current: 12_000)
        let rejected = report(missing + extreme, delay: 91)
        XCTAssertEqual(rejected.exclusions["Missing current"], 1)
        XCTAssertEqual(rejected.exclusions["Outside plausible range"], 1)
        let discharge = run(6, from: 100, change: -50, minutes: 60, current: -2_500)
        XCTAssertEqual(try XCTUnwrap(report(sessions + discharge).dischargeEquivalents), 0.5, accuracy: 1e-8)
        let replacement = run(7, from: 90, change: -10, cycles: 1)
        let newPack = report(sessions + discharge + replacement)
        XCTAssertEqual(newPack.packBoundary, replacement.first?.date)
        XCTAssertNil(newPack.estimatedMAh)
        XCTAssertNil(newPack.dischargeEquivalents)
    }

    func testMatchedChargeUsesSameBandAndContextInSeparateSessions() {
        let first = run(0, from: 40, change: 10, minutes: 10, watts: 12)
        let second = run(1, from: 40, change: 10, minutes: 10, watts: 15)
        XCTAssertEqual(report(first + second, delay: 91).matchedChargeDeltaW, 3)
        let reversed = run(2, from: 40, change: 10, minutes: 10, watts: 12)
        XCTAssertEqual(report(second + reversed, delay: 91).matchedChargeDeltaW, -3)
        XCTAssertNil(report(first + run(1, from: 50, change: 10), delay: 91).matchedChargeDeltaW)
        XCTAssertNil(report(first + run(1, from: 40, change: 10, screen: false), delay: 91).matchedChargeDeltaW)
        var interrupted = second
        interrupted.remove(at: 3)
        XCTAssertNil(report(first + interrupted, delay: 91).matchedChargeDeltaW)
    }
}
