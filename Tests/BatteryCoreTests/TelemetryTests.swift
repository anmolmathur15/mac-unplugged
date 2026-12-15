import Foundation
import IOKit.ps
import XCTest
@testable import BatteryCore

final class TelemetryTests: XCTestCase {
    private let monitor = BatteryMonitor()
    private let batteryFields: [String: Any] = [
        kIOPSTypeKey: kIOPSInternalBatteryType,
        kIOPSCurrentCapacityKey: 40,
        kIOPSMaxCapacityKey: 80,
        kIOPSTimeToEmptyKey: 210,
        kIOPSTimeToFullChargeKey: 45
    ]

    func testMissingBatteryOrUnusableLevelRejectsObservation() throws {
        XCTAssertNil(monitor.reading(description: [:], registry: [:]))
        for (key, value) in [
            (kIOPSTypeKey, kIOPSUPSType as Any), (kIOPSIsPresentKey, false),
            (kIOPSCurrentCapacityKey, -1), (kIOPSMaxCapacityKey, 0),
            (kIOPSMaxCapacityKey, Double.infinity), (kIOPSCurrentCapacityKey, Double.nan)
        ] {
            var fields = batteryFields
            fields[key] = value
            XCTAssertNil(monitor.reading(description: fields, registry: [:]))
        }
        let reading = try XCTUnwrap(monitor.reading(description: batteryFields, registry: [:]))
        XCTAssertEqual(reading.charge, 50)
        XCTAssertEqual(reading.source, .unknown)
        XCTAssertNil(reading.charging)
        XCTAssertNil(reading.watts)
        XCTAssertNil(reading.minutes)
    }

    func testConnectionAndChargingAreIndependentOfSignedCurrent() throws {
        var fields = batteryFields
        fields[kIOPSPowerSourceStateKey] = kIOPSBatteryPowerValue
        fields[kIOPSIsChargingKey] = true
        let registry: [String: Any] = [
            "ExternalConnected": true, "IsCharging": false,
            "InstantAmperage": UInt32(4_294_966_296), "Amperage": 1_000, "Voltage": 12_000
        ]
        let held = try XCTUnwrap(monitor.reading(description: fields, registry: registry))
        XCTAssertEqual(held.source, .external)
        XCTAssertEqual(held.charging, false)
        XCTAssertEqual(held.watts, -12)
        XCTAssertNil(held.minutes)

        let positive = try XCTUnwrap(monitor.reading(description: batteryFields, registry: [
            "Voltage": 12_000, "Amperage": 1_000
        ]))
        XCTAssertEqual(positive.watts, 12)
        XCTAssertEqual(positive.source, .unknown)
        XCTAssertNil(positive.charging)
    }

    func testIOPSFallbackAndEstimatesUseOnlyKnownMatchingStates() throws {
        var fields = batteryFields
        fields[kIOPSPowerSourceStateKey] = kIOPSACPowerValue
        let plugged = try XCTUnwrap(monitor.reading(description: fields, registry: [:]))
        XCTAssertEqual(plugged.source, .external)
        XCTAssertNil(plugged.charging)
        XCTAssertNil(plugged.minutes)
        fields[kIOPSIsChargingKey] = true
        XCTAssertEqual(monitor.reading(description: fields, registry: [:])?.minutes, 45)
        for minutes in [-1, 65_535] {
            fields[kIOPSTimeToFullChargeKey] = minutes
            XCTAssertNil(monitor.reading(description: fields, registry: [:])?.minutes)
        }
        fields[kIOPSPowerSourceStateKey] = kIOPSBatteryPowerValue
        fields[kIOPSIsChargingKey] = false
        let unplugged = try XCTUnwrap(monitor.reading(description: fields, registry: [:]))
        XCTAssertEqual(unplugged.source, .battery)
        XCTAssertEqual(unplugged.minutes, 210)
        fields[kIOPSPowerSourceStateKey] = kIOPSOffLineValue
        let unknown = try XCTUnwrap(monitor.reading(description: fields, registry: [:]))
        XCTAssertEqual(unknown.source, .unknown)
        XCTAssertNil(unknown.minutes)
    }

    func testZeroWattsIsDistinctFromMissingOrInvalidFactors() throws {
        let zero = try XCTUnwrap(monitor.reading(description: batteryFields, registry: [
            "Voltage": 12_000, "InstantAmperage": 0
        ]))
        XCTAssertEqual(zero.watts, 0)
        let invalid: [[String: Any]] = [
            ["Voltage": 12_000], ["Amperage": 1_000],
            ["Amperage": 1_000, "Voltage": 0], ["Amperage": 1_000, "Voltage": Double.infinity],
            ["Amperage": Double.nan, "Voltage": 12_000]
        ]
        for registry in invalid {
            let reading = try XCTUnwrap(monitor.reading(description: batteryFields, registry: registry))
            XCTAssertNil(reading.watts)
        }
    }
}
