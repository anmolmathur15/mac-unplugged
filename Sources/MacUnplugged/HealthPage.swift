import BatteryCore
import Charts
import SwiftUI

struct HealthPage: View {
    let tracker: Tracker

    var body: some View {
        let report = tracker.performance
        VStack(alignment: .leading, spacing: 14) {
            CapacityOverview(health: tracker.health.last, reading: tracker.live, observedAt: tracker.observedAt)
            CapacityTrend(history: tracker.health, boundary: report.packBoundary)
            DesignReference(tracker: tracker, report: report)
            CapacityExperiment(report: report)
        }
    }
}

private struct CapacityOverview: View {
    let health: HealthReading?
    let reading: BatteryReadingValue?
    let observedAt: Date?

    var body: some View {
        HStack(spacing: 24) {
            gauge
            VStack(alignment: .leading, spacing: 10) {
                Text("MAXIMUM CAPACITY")
                    .font(.caption.bold()).tracking(1.2).foregroundStyle(DashboardStyle.mist)
                if let health {
                    Text("macOS · \(health.day)")
                        .font(.headline)
                } else {
                    Text("Waiting for a daily macOS health reading.")
                        .font(.headline).fixedSize(horizontal: false, vertical: true)
                }
                Divider().overlay(DashboardStyle.metal)
                HStack(alignment: .top, spacing: 14) {
                    hardwareValue("Cycle count", reading?.cycles?.formatted())
                    hardwareValue("Full charge capacity", reading?.capacityMAh.map { "\($0.formatted()) mAh" })
                }
                if let observedAt {
                    Text("Hardware observed \(stamp(observedAt))").font(.caption).foregroundStyle(DashboardStyle.mist)
                }
            }
        }
        .foregroundStyle(DashboardStyle.ivory)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DashboardStyle.ink, in: RoundedRectangle(cornerRadius: 17))
        .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(DashboardStyle.metal) }
    }

    private var gauge: some View {
        ZStack {
            Circle().trim(from: 0, to: 0.79)
                .stroke(DashboardStyle.metal, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(128))
            if let health, health.capacity > 0 {
                Circle().trim(from: 0, to: min(1, health.capacity / 100) * 0.79)
                    .stroke(DashboardStyle.signal, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(128))
            }
            Text(health.map { "\(number($0.capacity))%" } ?? "—")
                .font(.system(size: 33, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.65).padding(.horizontal, 10)
            Image(systemName: "heart.fill")
                .font(.callout).foregroundStyle(DashboardStyle.signal).offset(y: 49)
                .accessibilityHidden(true)
        }
        .frame(width: 120, height: 120)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("macOS maximum capacity")
        .accessibilityValue(health.map { "\(number($0.capacity)) percent" } ?? "Unavailable")
    }

    private func hardwareValue(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(DashboardStyle.mist)
            Text(value ?? "Unavailable").font(.title3.bold()).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct CapacityTrend: View {
    let history: [HealthReading]
    let boundary: Date?

    private struct Day: Identifiable {
        var id: Date { date }
        let date: Date
        let capacity: Double
        let segment: Int
    }

    private var days: [Day] {
        let calendar = Calendar(identifier: .gregorian)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.dateFormat = "yyyy-MM-dd"
        var points = [Day]()
        var segment = 0
        for reading in history {
            guard let date = formatter.date(from: reading.day), (0...100).contains(reading.capacity) else { continue }
            if let boundary, date <= calendar.startOfDay(for: boundary) { continue }
            if let last = points.last, calendar.date(byAdding: .day, value: 1, to: last.date) != date {
                segment += 1
            }
            points.append(Day(date: date, capacity: reading.capacity, segment: segment))
        }
        return points
    }

    var body: some View {
        let points = days
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Maximum capacity", systemImage: "chart.xyaxis.line")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if let first = points.first, let last = points.last, first.date < last.date {
                    Text("\(signed(last.capacity - first.capacity)) pp · \(points.count) readings")
                        .foregroundStyle(DashboardStyle.slate)
                        .font(.callout.weight(.medium)).monospacedDigit()
                }
            }
            if let boundary {
                Label("Possible battery change on \(boundary.formatted(date: .abbreviated, time: .omitted)). The trend resumes the next day. Check your reference.", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(DashboardStyle.coral)
            }
            if let first = points.first, let last = points.last, first.date < last.date {
                chart(points, first: first, last: last)
                HStack {
                    Text(first.date, format: .dateTime.day().month().year())
                    Spacer()
                    Text(last.date, format: .dateTime.day().month().year())
                }
                .font(.caption).foregroundStyle(DashboardStyle.muted)
                Text("macOS can revise its estimate after recalibration. Gaps mark days without a reading.")
                    .font(.caption).foregroundStyle(DashboardStyle.muted)
            } else {
                Text("A trend appears after macOS reports maximum capacity on two different days.")
                    .font(.callout).foregroundStyle(DashboardStyle.muted)
            }
        }
        .dashboardSurface()
    }

    private func chart(_ points: [Day], first: Day, last: Day) -> some View {
        let low = max(0, (points.map(\.capacity).min() ?? 0) - 2)
        let high = min(100, (points.map(\.capacity).max() ?? 100) + 2)
        return Chart(points) { point in
            LineMark(x: .value("Day", point.date), y: .value("Maximum capacity (%)", point.capacity),
                     series: .value("Segment", point.segment))
                .foregroundStyle(DashboardStyle.slate)
                .interpolationMethod(.stepEnd)
                .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
            PointMark(x: .value("Day", point.date), y: .value("Maximum capacity (%)", point.capacity))
                .symbolSize(point.id == last.id ? 45 : 14)
                .foregroundStyle(point.id == last.id ? DashboardStyle.coral : DashboardStyle.slate)
        }
        .chartXScale(domain: first.date...last.date, range: .plotDimension(padding: 6))
        .chartYScale(domain: low...high, range: .plotDimension(padding: 6))
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { mark in
                AxisGridLine().foregroundStyle(DashboardStyle.border)
                AxisValueLabel {
                    if let capacity = mark.as(Double.self) {
                        Text("\(number(capacity))%").foregroundStyle(DashboardStyle.muted)
                    }
                }
            }
        }
        .frame(height: 100)
        .accessibilityLabel("Maximum capacity reported by macOS")
        .accessibilityValue("\(number(first.capacity)) percent to \(number(last.capacity)) percent across \(points.count) readings")
    }
}

private struct DesignReference: View {
    let tracker: Tracker
    let report: PerformanceReport
    @State private var entered = ""
    @State private var editing = false

    private var value: Int? {
        guard let amount = Int(entered.trimmingCharacters(in: .whitespaces)), (500...30_000).contains(amount) else { return nil }
        return amount
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("Design reference", systemImage: "ruler")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(tracker.referenceMAh == nil ? "Set reference…" : "Edit reference…") {
                    entered = tracker.referenceMAh.map(String.init) ?? ""
                    editing = true
                }
            }
            HStack(alignment: .top, spacing: 12) {
                BatteryMetric(title: "Reported design", value: tracker.live?.designMAh.map { "\($0.formatted()) mAh" } ?? "Unavailable")
                BatteryMetric(title: "Your reference", value: tracker.referenceMAh.map { "\($0.formatted()) mAh" } ?? "Unset")
                BatteryMetric(title: "Full / reference", value: report.relativeCapacityPercent.map { "\(number($0))%" } ?? "Unavailable")
                BatteryMetric(title: "Discharge equivalents", value: report.dischargeEquivalents.map(number) ?? "Unavailable")
            }
            if let design = tracker.live?.designMAh, let reference = tracker.referenceMAh, reference != design {
                Label("The reported design differs from your reference. Check the installed battery.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(DashboardStyle.coral)
            }
            Text("One equivalent is the measured discharge of your reference capacity. This 30-day total excludes gaps and is separate from the hardware cycle count.")
                .font(.caption).foregroundStyle(DashboardStyle.muted)
        }
        .dashboardSurface()
        .sheet(isPresented: $editing) { editor }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Design capacity").font(.title2.bold())
            Text("Check the original capacity for this exact battery. Use mAh from its specification and update this reference after a replacement.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Design capacity", text: $entered, prompt: Text("500–30000"))
                    .labelsHidden().accessibilityLabel("Design capacity in milliamp hours")
                    .onSubmit { save() }
                Text("mAh")
            }
            if !entered.isEmpty && value == nil {
                Text("Enter a whole number from 500 to 30000 without separators.").foregroundStyle(DashboardStyle.coral)
            }
            HStack {
                if tracker.referenceMAh != nil {
                    Button("Reset") {
                        tracker.referenceMAh = nil
                        editing = false
                    }
                }
                Spacer()
                Button("Cancel") { editing = false }.keyboardShortcut(.cancelAction)
                Button("Use reference") { save() }
                    .keyboardShortcut(.defaultAction).disabled(value == nil)
            }
        }
        .padding(22).frame(width: 410)
    }

    private func save() {
        guard let value else { return }
        tracker.referenceMAh = value
        editing = false
    }
}

private struct CapacityExperiment: View {
    let report: PerformanceReport

    var body: some View {
        let values = report.capacityEstimates
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Session estimates", systemImage: "chart.dots.scatter")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Experimental")
                    .font(.caption.bold()).foregroundStyle(DashboardStyle.coral)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(DashboardStyle.coral.opacity(0.12), in: Capsule())
            }
            HStack(alignment: .top, spacing: 12) {
                BatteryMetric(title: "Median capacity", value: report.estimatedMAh.map { "\($0.rounded().formatted()) mAh" } ?? "Unavailable", emphasized: true)
                BatteryMetric(title: "Qualifying sessions", value: "\(values.count) of 5", emphasized: true)
                if let low = values.min(), let high = values.max() {
                    BatteryMetric(title: "Observed range", value: "\(low.rounded().formatted())–\(high.rounded().formatted()) mAh")
                }
            }
            if !values.isEmpty {
                estimates(values)
                Text("Capacity in mAh · Oldest to newest" + (report.estimatedMAh == nil ? "" : " · Dashed line marks the median"))
                    .font(.caption).foregroundStyle(DashboardStyle.muted)
            }
            Text("Uses the five most recent qualifying charges in 30 days. Each needs a verified reference, at least 60 percentage points gained and uninterrupted current readings. These estimates depend on the battery gauge.")
                .font(.caption).foregroundStyle(DashboardStyle.muted)
            if !report.exclusions.isEmpty {
                Divider()
                DisclosureGroup("Excluded sessions · \(report.exclusions.values.reduce(0, +))") {
                    ForEach(report.exclusions.keys.sorted(), id: \.self) { reason in
                        LabeledContent(reason, value: (report.exclusions[reason] ?? 0).formatted())
                    }
                    .padding(.top, 4)
                }
                .font(.callout)
            }
        }
        .dashboardSurface()
    }

    private func estimates(_ values: [Double]) -> some View {
        let low = max(0, (values.min() ?? 0) * 0.985)
        let high = (values.max() ?? 1) * 1.015
        return Chart {
            ForEach(values.indices, id: \.self) { index in
                PointMark(x: .value("Qualifying session", index + 1), y: .value("Estimated mAh", values[index]))
                    .foregroundStyle(DashboardStyle.slate).symbolSize(42)
            }
            if let estimate = report.estimatedMAh {
                RuleMark(y: .value("Median mAh", estimate))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(DashboardStyle.coral)
            }
        }
        .chartXScale(domain: 0.5...5.5)
        .chartXAxis { AxisMarks(values: Array(1...5)) { AxisValueLabel() } }
        .chartYScale(domain: low...high)
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
        .frame(height: 86)
        .accessibilityLabel("Qualifying session estimates in milliamp hours, oldest to newest")
    }
}
