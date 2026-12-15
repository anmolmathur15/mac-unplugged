import Foundation
import XCTest
@testable import BatteryCore

final class UsageReportTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let accuracy = 1e-10

    func testDayBucketsUseRealHoursAcrossDaylightSaving() throws {
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let calendar = calendar(in: berlin)

        for (month, day, hours, countAtTwo) in [(3, 29, 23, 0), (10, 25, 25, 2)] {
            let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day)))
            let report = UsageReport(observations: [], period: .day, date: date, calendar: calendar)
            XCTAssertEqual(report.window.duration, Double(hours) * 3600)
            XCTAssertEqual(report.buckets.count, hours)
            XCTAssertEqual(report.buckets.filter { calendar.component(.hour, from: $0.start) == 2 }.count, countAtTwo)
            XCTAssertEqual(Set(report.buckets.map(\.id)).count, hours)
            XCTAssertEqual(report.buckets.last?.start.addingTimeInterval(3600), report.window.end)
        }
    }

    func testMidnightAssignsEachIntervalOnceByItsEndAndSkipsGaps() throws {
        let calendar = calendar(in: utc)
        let midnight = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 14)))
        let tomorrow = midnight.addingTimeInterval(86400)
        let rows = [
            reading("spanning", midnight, -60, 99, watts: -6, current: -1200),
            reading("spanning", midnight, 0, 98, watts: -6, current: -1200),
            reading("spanning", midnight, 90, 97, watts: -6, current: -1200),
            reading("spanning", midnight, 181, 96, watts: -6, current: -1200),
            reading("evening", tomorrow, -30, 50, watts: -6, current: -1200),
            reading("evening", tomorrow, 0, 49, watts: -6, current: -1200),
            reading("evening", tomorrow, 60, 48, watts: -6, current: -1200)
        ]
        let today = UsageReport(observations: rows, period: .day, date: midnight, calendar: calendar)
        let next = UsageReport(observations: rows, period: .day, date: tomorrow, calendar: calendar)
        XCTAssertEqual(today.starts, 1)
        XCTAssertEqual(next.starts, 0)
        XCTAssertEqual(today.total.seconds, 150)
        XCTAssertEqual(next.total.seconds, 90)
        XCTAssertEqual(today.total.loss, 2)
        XCTAssertEqual(next.total.loss, 2)
        XCTAssertEqual(today.buckets.first?.totals.seconds, 150)
        XCTAssertEqual(next.buckets.first?.totals.seconds, 90)
        for period in [Period.week, .month] {
            let report = UsageReport(observations: rows, period: period, date: midnight, calendar: calendar)
            XCTAssertEqual(report.total.seconds, today.total.seconds + next.total.seconds)
            XCTAssertEqual(report.total.dischargeWh, 0.4, accuracy: accuracy)
            XCTAssertEqual(report.total.drainMAh, 80, accuracy: accuracy)
            XCTAssertEqual(report.buckets.reduce(0) { $0 + $1.totals.loss }, 4)
        }
    }

    func testScreenAndIdleBucketsReconcileAndChargingStaysSeparate() throws {
        let calendar = calendar(in: utc)
        let date = Date(timeIntervalSince1970: 3600)
        let active = ActivityContext(screenOn: true, foreground: "Private example app", idle: false)
        let idle = ActivityContext(screenOn: false, idle: true)
        let connected = ActivityContext(screenOn: true, idle: false)
        let rows = [
            reading("private-discharge", date, 0, 90, watts: -6, current: -600, context: active),
            reading("private-discharge", date, 60, 89, watts: -6, current: -600, context: active),
            reading("private-discharge", date, 120, 88, watts: -6, current: -600, context: idle),
            reading("private-discharge", date, 180, 87, watts: -6, current: -600, context: idle),
            reading("private-charge", date, 240, 87, source: .external, watts: 12, current: 1200, context: connected),
            reading("private-charge", date, 300, 88, source: .external, watts: 12, current: 1200, context: connected)
        ]
        let report = UsageReport(observations: rows, period: .day, date: date, calendar: calendar)

        XCTAssertEqual(report.total.seconds, 240)
        XCTAssertEqual(report.total.batterySeconds, 180)
        XCTAssertEqual(report.total.loss, 3)
        XCTAssertEqual(report.total.gain, 1)
        XCTAssertEqual(report.on.seconds, 120)
        XCTAssertEqual(report.on.batterySeconds, 60)
        XCTAssertEqual(report.on.loss, 1)
        XCTAssertEqual(report.on.gain, 1)
        XCTAssertEqual(report.off.seconds, 60)
        XCTAssertEqual(report.off.loss, 1)
        XCTAssertEqual(report.unknown.seconds, 60)
        XCTAssertEqual(report.unknown.loss, 1)
        XCTAssertEqual(report.active.seconds, 120)
        XCTAssertEqual(report.idle.seconds, 60)
        XCTAssertEqual(report.foreground["Private example app"]?.seconds, 60)

        XCTAssertEqual(report.total.dischargeWh, 0.3, accuracy: accuracy)
        XCTAssertEqual(report.total.chargeWh, 0.2, accuracy: accuracy)
        XCTAssertEqual(report.total.drainMAh, 30, accuracy: accuracy)
        XCTAssertEqual(report.total.chargeMAh, 20, accuracy: accuracy)
        XCTAssertEqual(try XCTUnwrap(report.total.meanMA), -150, accuracy: accuracy)

        XCTAssertFalse(report.csv.contains("Private example app"))
        XCTAssertFalse(report.csv.contains("private-discharge"))
        XCTAssertFalse(report.csv.contains("private-charge"))
        let data = try XCTUnwrap(report.csv.split(separator: "\n").dropFirst().first)
        let columns = data.split(separator: ",", omittingEmptySubsequences: false)
        XCTAssertEqual(columns.count, 13)
        XCTAssertEqual(Double(columns[1]), 240)
        XCTAssertEqual(Double(columns[3]), 120)
        XCTAssertEqual(Double(columns[4]), 3)
        XCTAssertEqual(Double(columns[5]), 1)
    }

    func testMissingEndpointsKeepIndependentPowerAndCurrentCoverage() throws {
        let calendar = calendar(in: utc)
        let date = Date(timeIntervalSince1970: 3600)
        let rows = [
            reading("connected", date, 0, 78, source: .external, watts: 0),
            reading("connected", date, 30, 78, source: .external, watts: 0, current: -600),
            reading("connected", date, 60, 78, source: .external, current: -600),
            reading("connected", date, 90, 78, source: .external, watts: -12),
            reading("connected", date, 120, 78, source: .external, watts: 12)
        ]
        let report = UsageReport(observations: rows, period: .day, date: date, calendar: calendar)
        XCTAssertEqual(report.total.seconds, 120)
        XCTAssertEqual(report.total.powerSeconds, 60)
        XCTAssertEqual(report.total.chargeWh, 0.05, accuracy: accuracy)
        XCTAssertEqual(report.total.dischargeWh, 0.05, accuracy: accuracy)
        XCTAssertEqual(try XCTUnwrap(report.total.drainW), 3, accuracy: accuracy)
        XCTAssertEqual(report.total.currentSeconds, 30)
        XCTAssertEqual(report.total.drainMAh, 5, accuracy: accuracy)
        XCTAssertEqual(report.total.chargeMAh, 0)
        XCTAssertEqual(try XCTUnwrap(report.total.meanMA), -600, accuracy: accuracy)

        let noPair = UsageReport(observations: Array(rows.prefix(1)), period: .day, date: date, calendar: calendar)
        XCTAssertEqual(noPair.total.powerSeconds, 0)
        XCTAssertNil(noPair.total.drainW)
        XCTAssertNil(noPair.total.meanMA)

        let zero = UsageReport(observations: Array(rows.prefix(2)), period: .day, date: date, calendar: calendar)
        XCTAssertEqual(zero.total.powerSeconds, 30)
        XCTAssertEqual(zero.total.drainW, 0)
        XCTAssertNil(zero.total.meanMA)
    }

    func testAggregateCSVLeavesMissingMeasurementsBlankAndKeepsObservedZeros() throws {
        let calendar = calendar(in: utc)
        let date = Date(timeIntervalSince1970: 3600)
        let off = ActivityContext(screenOn: false, idle: true)
        let rows = [
            reading("unknown-context", date, 0, 60),
            reading("unknown-context", date, 30, 59),
            reading("measured-off", date, 3600, 59, watts: 0, current: 0, context: off),
            reading("measured-off", date, 3630, 59, watts: 0, current: 0, context: off)
        ]
        let report = UsageReport(observations: rows, period: .day, date: date, calendar: calendar)
        let fields = report.csv.split(separator: "\n").dropFirst().map {
            $0.split(separator: ",", omittingEmptySubsequences: false)
        }
        XCTAssertEqual(fields.count, 2)
        guard fields.count == 2, fields.allSatisfy({ $0.count == 13 }) else {
            return XCTFail("Expected two complete aggregate CSV rows")
        }
        XCTAssertEqual(fields[0][3], "")
        XCTAssertEqual(fields[0][8], "")
        XCTAssertEqual(fields[0][11], "")
        XCTAssertEqual(Double(fields[1][3]), 0)
        XCTAssertEqual(Double(fields[1][8]), 0)
        XCTAssertEqual(Double(fields[1][11]), 0)
        XCTAssertEqual(Double(fields[1][1]), 30)
    }

    private func reading(_ session: String, _ date: Date, _ offset: TimeInterval, _ charge: Double,
                         source: PowerSource = .battery, watts: Double? = nil, current: Double? = nil,
                         context: ActivityContext = .init()) -> BatteryObservation {
        BatteryObservation(sessionID: session, date: date.addingTimeInterval(offset),
                           reading: BatteryReadingValue(charge: charge, source: source,
                               charging: source == .external, watts: watts, currentMA: current),
                           context: context)
    }

    private func calendar(in zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendar.timeZone = zone
        return calendar
    }
}
