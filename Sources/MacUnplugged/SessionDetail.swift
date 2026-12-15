import BatteryCore
import SwiftUI

struct SessionDetail: View {
    @Bindable var tracker: Tracker
    let export: () -> Void

    private var isConnected: Bool { tracker.connected != nil }

    var body: some View {
        if let first = tracker.samples.first, let last = tracker.samples.last {
            VStack(alignment: .leading, spacing: 11) {
                sessionHeader(first, last)
                if tracker.samples.count > 1 {
                    intervalPicker
                }
                if let id = tracker.selectedSampleID,
                   let index = tracker.samples.firstIndex(where: { $0.id == id }), index > 0,
                   let summary = tracker.intervalSummary {
                    metrics(tracker.samples[index - 1], tracker.samples[index], summary: summary, interval: true)
                } else {
                    metrics(first, last, summary: tracker.connected?.summary ?? DirectionalSummary(samples: tracker.samples),
                            interval: false)
                }
                if tracker.samples.count > 1 {
                    SessionCharts(samples: tracker.samples, selectedID: tracker.selectedSampleID)
                } else {
                    Label("One observation. Energy and average power require two measured endpoints.",
                          systemImage: "info.circle")
                        .foregroundStyle(DashboardStyle.muted)
                        .font(.callout)
                }
                if !isConnected { processRanking }
            }
        } else if tracker.selected != nil {
            emptyDetail("Session data unavailable", icon: "chart.xyaxis.line")
        } else if tracker.sessions.isEmpty && tracker.connectedSessions.isEmpty {
            emptyDetail("No sessions yet", icon: "battery.0percent",
                        description: "History begins with a battery reading from a known power source.")
        } else {
            emptyDetail("Select a session", icon: "list.bullet")
        }
    }

    private func sessionHeader(_ first: BatterySample, _ last: BatterySample) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    sessionTitle
                    Spacer(minLength: 0)
                    exportButton
                }
                VStack(alignment: .leading, spacing: 6) {
                    sessionTitle
                    exportButton
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Started \(stamp(first.date)) · \(duration(last.date.timeIntervalSince(first.date))) elapsed")
                Text("Last observed \(stamp(last.date)) · \(TimeZone.current.identifier)")
                if isConnected {
                    Text("\(chargingState(last.charging)) · Battery power at last observation \(power(last.watts))")
                }
            }
            .font(.caption)
            .foregroundStyle(DashboardStyle.muted)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var sessionTitle: some View {
        Label {
            Text(isConnected ? "Connected session" : "Unplugged session")
                .font(.title2.bold())
                .tracking(-0.3)
        } icon: {
            Image(systemName: isConnected ? "powerplug.fill" : "battery.50percent")
                .font(.callout.weight(.semibold))
                .foregroundStyle(DashboardStyle.slate)
                .padding(7)
                .background(DashboardStyle.slate.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
        }
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var exportButton: some View {
        if !isConnected {
            Button(action: export) {
                Label("Export intervals…", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.bordered)
        }
    }

    private var intervalPicker: some View {
        let showDate = tracker.samples.first.flatMap { first in
            tracker.samples.last.map { !Calendar.current.isDate(first.date, inSameDayAs: $0.date) }
        } ?? false
        return Picker("Interval", selection: $tracker.selectedSampleID) {
            Text("Entire session").tag(Int64?.none)
            ForEach(tracker.samples.dropFirst()) { sample in
                let time = sample.date.formatted(date: showDate ? .numeric : .omitted, time: .standard)
                let state = isConnected ? " · \(chargingState(sample.charging))" : ""
                Text("Ending \(time)\(state) · \(power(sample.watts))").tag(Optional(sample.id))
            }
        }
        .frame(maxWidth: 415, alignment: .leading)
        .help("Choose an interval by its ending observation. The charts highlight the selected time.")
    }

    private func metrics(_ first: BatterySample, _ last: BatterySample,
                         summary: DirectionalSummary, interval: Bool) -> some View {
        let measured = summary.measuredSeconds > 0
        let span = last.date.timeIntervalSince(first.date)
        let coverage = summary.coveragePercent.map { "\(number($0))%" } ?? "Unavailable"
        let difference = signed(last.charge - first.charge)
        return VStack(alignment: .leading, spacing: 9) {
            if interval {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(stamp(first.date)) → \(stamp(last.date))")
                    if isConnected {
                        Text("\(chargingState(first.charging)) → \(chargingState(last.charging))")
                    }
                    Text("Battery power \(power(first.watts)) → \(power(last.watts))")
                }
                .font(.caption)
                .foregroundStyle(DashboardStyle.muted)
            }
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text("Charge level")
                    .font(.caption)
                    .foregroundStyle(DashboardStyle.muted)
                Text("\(number(first.charge))% → \(number(last.charge))%")
                    .font(.headline)
                Text("\(difference) pp")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DashboardStyle.coral)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Charge level from \(number(first.charge)) to \(number(last.charge)) percent, change \(difference) percentage points")

            LazyVGrid(columns: metricColumns, alignment: .leading, spacing: 7) {
                if isConnected {
                    BatteryMetric(title: "Charge", value: measured ? "\(number(summary.chargeWh)) Wh" : "Unavailable")
                    BatteryMetric(title: "Discharge", value: measured ? "\(number(summary.dischargeWh)) Wh" : "Unavailable")
                    BatteryMetric(title: "Net energy", value: measured ? "\(signed(summary.netWh)) Wh" : "Unavailable")
                    BatteryMetric(title: "Mean battery power", value: power(summary.averageWatts))
                } else {
                    BatteryMetric(title: "Discharge", value: measured ? "\(number(summary.dischargeWh)) Wh" : "Unavailable")
                    let average = measured ? summary.dischargeWh * 3600 / summary.measuredSeconds : nil
                    BatteryMetric(title: "Mean discharge", value: average.map { "\(number($0)) W" } ?? "Unavailable")
                }
            }
            Rectangle()
                .fill(DashboardStyle.border)
                .frame(height: 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Power measured for \(duration(summary.measuredSeconds)) of \(duration(span)) · Coverage \(coverage)")
                if summary.currentSeconds > 0 {
                    Text("Current measured for \(duration(summary.currentSeconds)) · \(number(summary.chargeMAh)) mAh in · \(number(summary.dischargeMAh)) mAh out")
                }
                if summary.screenOnSeconds + summary.screenOffSeconds > 0 {
                    Text("Screen on \(duration(summary.screenOnSeconds)) · Screen off \(duration(summary.screenOffSeconds))")
                }
                if isConnected && span > 0 {
                    Text("Charging \(duration(summary.chargingSeconds)) · Not charging \(duration(summary.notChargingSeconds)) · Unknown or changing \(duration(summary.uncertainSeconds))")
                        .help("Only matching charging flags at both endpoints count toward either state. A pause can include a full battery.")
                }
            }
            .font(.caption)
            .foregroundStyle(DashboardStyle.muted)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .monospacedDigit()
        .dashboardSurface()
    }

    private var metricColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), alignment: .leading), count: isConnected ? 4 : 2)
    }

    private var processRanking: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Estimated process energy")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if tracker.ranked.isEmpty {
                Text("No process estimates for this selection.").foregroundStyle(DashboardStyle.muted)
            }
            ForEach(tracker.ranked) { entry in
                LabeledContent(entry.name, value: "\(number(entry.joules)) J")
                    .monospacedDigit()
            }
            Text("Estimates cover readable tasks and include CPU activity. Battery power also reflects the display and other system draw.")
                .font(.caption).foregroundStyle(DashboardStyle.muted)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardSurface()
    }

    private func emptyDetail(_ title: String, icon: String, description: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: icon)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if let description {
                Text(description).font(.callout).foregroundStyle(DashboardStyle.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardSurface(padding: 20)
    }
}
