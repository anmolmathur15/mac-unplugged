import BatteryCore
import SwiftUI

struct SleepPage: View {
    let tracker: Tracker

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PeriodPicker(tracker: tracker)
            if let report = tracker.report, report.usage.window == tracker.period.interval(containing: tracker.date) {
                if report.sleeps.isEmpty {
                    ContentUnavailableView("No sleep events recorded", systemImage: "moon.zzz",
                        description: Text("Leave the app running when your Mac goes to sleep. Display sleep alone does not count as system sleep."))
                        .frame(minHeight: 180).dashboardSurface()
                } else {
                    SleepTimeline(events: report.sleeps, window: report.usage.window, daily: tracker.period == .day)
                    SleepLog(events: report.sleeps, window: report.usage.window)
                }
            } else if tracker.reportError == nil {
                ProgressView("Reading sleep history…")
            }
        }
    }
}

/// Durations belong to the part inside the calendar window. A wake belongs to
/// exactly one window. Changes in charge are shown only for the complete event.
private struct SleepTimeline: View {
    let events: [SleepRecord]
    let window: DateInterval
    let daily: Bool

    private var wakes: [SleepRecord] {
        events.filter { record in
            guard let end = record.end else { return false }
            return end > record.start && end >= window.start && end < window.end
        }
    }

    private var spans: [DateInterval] {
        var segments = [DateInterval]()
        for record in events {
            guard let end = record.end else { continue }
            let start = max(record.start, window.start)
            let stop = min(end, window.end)
            guard start < stop else { continue }
            if let previous = segments.last, previous.end >= start {
                segments[segments.count - 1] = DateInterval(start: previous.start, end: max(previous.end, stop))
            } else {
                segments.append(DateInterval(start: start, end: stop))
            }
        }
        return segments
    }

    var body: some View {
        let intervals = spans
        let completed = wakes
        let duration = intervals.reduce(0.0) { $0 + $1.duration }
        let pairs = completed.filter { $0.loss != nil }.count
        VStack(alignment: .leading, spacing: 17) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                metric("Recorded sleep", value: intervals.isEmpty && completed.isEmpty ? "Unavailable" : brief(duration), primary: true)
                metric("Observed wakes", value: completed.count.formatted())
                metric("Battery readings", value: completed.isEmpty ? "Unavailable" : "\(pairs) of \(completed.count) paired")
            }
            if !intervals.isEmpty {
                track(intervals, wakes: completed)
            }
            Text("Sleep time counts only the part inside this period. A wake counts on the day it was observed.")
                .font(.caption).foregroundStyle(DashboardStyle.mist)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(DashboardStyle.ivory)
        .background(DashboardStyle.ink, in: RoundedRectangle(cornerRadius: 17))
        .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(DashboardStyle.metal) }
    }

    private func metric(_ title: String, value: String, primary: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.weight(.medium)).foregroundStyle(DashboardStyle.mist)
            Text(value)
                .font(primary ? .largeTitle.bold() : .title2.bold())
                .foregroundStyle(primary ? DashboardStyle.signal : DashboardStyle.ivory)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func track(_ intervals: [DateInterval], wakes: [SleepRecord]) -> some View {
        VStack(spacing: 7) {
            Canvas { context, size in
                let scale = (size.width - 10) / window.duration
                let base = CGRect(x: 5, y: 3, width: size.width - 10, height: 12)
                context.fill(Path(roundedRect: base, cornerRadius: 4), with: .color(DashboardStyle.metal))
                for interval in intervals {
                    let x = interval.start.timeIntervalSince(window.start) * scale + 5
                    let rect = CGRect(x: x, y: 3, width: interval.duration * scale, height: 12)
                    context.fill(Path(roundedRect: rect, cornerRadius: min(4, rect.width / 2)), with: .color(DashboardStyle.ivory))
                }
                for event in wakes {
                    guard let end = event.end else { continue }
                    let x = end.timeIntervalSince(window.start) * scale + 5
                    let dot = Path(ellipseIn: CGRect(x: x - 5, y: 4, width: 10, height: 10))
                    context.fill(dot, with: .color(DashboardStyle.signal))
                    context.stroke(dot, with: .color(DashboardStyle.ink), lineWidth: 1.5)
                }
            }
            .frame(height: 18)
            HStack {
                dateLabel(window.start)
                Spacer()
                dateLabel(window.start.addingTimeInterval(window.duration / 2))
                Spacer()
                dateLabel(window.end)
            }
            .font(.caption.monospacedDigit()).foregroundStyle(DashboardStyle.mist)
            HStack(spacing: 14) {
                Label("Sleep", systemImage: "moon.fill")
                Label("Wake", systemImage: "circle.fill").foregroundStyle(DashboardStyle.signal)
                Spacer()
                Text(TimeZone.current.identifier).foregroundStyle(DashboardStyle.mist)
            }
            .font(.caption)
        }
        .accessibilityHidden(true)
    }

    private func dateLabel(_ date: Date) -> Text {
        if daily {
            Text(date, format: .dateTime.hour().minute())
        } else {
            Text(date, format: .dateTime.month(.abbreviated).day())
        }
    }
}

private struct SleepLog: View {
    let events: [SleepRecord]
    let window: DateInterval

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label("Sleep and wake history", systemImage: "moon.stars")
                .font(.headline).accessibilityAddTraits(.isHeader)
            Text("Each row shows the full sleep interval. The change in percentage points uses the last reading before sleep and the first after waking. Power connections can change during sleep.")
                .font(.callout).foregroundStyle(DashboardStyle.muted)
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(events.reversed()) { event in
                    Divider()
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(stamp(event.start), systemImage: "moon.fill")
                                .foregroundStyle(DashboardStyle.slate)
                                .accessibilityLabel("Sleep \(stamp(event.start))")
                            Label(event.end.map(stamp) ?? "Wake not observed", systemImage: "sunrise.fill")
                                .foregroundStyle(DashboardStyle.coral)
                                .accessibilityLabel(event.end.map { "Wake \(stamp($0))" } ?? "Wake not observed")
                        }
                        .font(.callout.weight(.medium))
                        Spacer(minLength: 0)
                        if let end = event.end, end > event.start {
                            VStack(alignment: .trailing, spacing: 5) {
                                Text(brief(end.timeIntervalSince(event.start))).font(.headline)
                                if event.start < window.start || end > window.end {
                                    Text("Spans periods").font(.caption).foregroundStyle(DashboardStyle.muted)
                                }
                            }
                        }
                        VStack(alignment: .trailing, spacing: 5) {
                            Text(event.loss.map { "\(signed(-$0)) pp" } ?? "Unavailable").font(.headline)
                            Text("\(level(event.before)) → \(level(event.after))")
                                .font(.caption).foregroundStyle(DashboardStyle.muted)
                        }
                        .frame(minWidth: 90, alignment: .trailing)
                    }
                    .monospacedDigit()
                    .accessibilityElement(children: .combine)
                }
            }
            Text("A missing wake or a battery reading more than 30 seconds from either boundary leaves the change unavailable.")
                .font(.caption).foregroundStyle(DashboardStyle.muted)
        }
        .dashboardSurface()
    }

    private func level(_ charge: Double?) -> String {
        charge.map { "\(number($0))%" } ?? "—"
    }
}
