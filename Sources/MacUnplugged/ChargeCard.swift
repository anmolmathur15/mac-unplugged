import BatteryCore
import SwiftUI

struct ChargeCard: View {
    let reading: BatteryReadingValue?
    let observedAt: Date?

    @ScaledMetric(relativeTo: .largeTitle) private var chargeSize = 63

    var body: some View {
        Group {
            if let reading {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 26) {
                        chargeSummary(reading)
                            .frame(idealWidth: 220, maxWidth: .infinity, alignment: .leading)
                        chargeInstrument(reading)
                            .frame(minWidth: 210, idealWidth: 300, maxWidth: 370)
                    }
                    VStack(alignment: .leading, spacing: 18) {
                        chargeSummary(reading)
                        chargeInstrument(reading)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    eyebrow
                    Label("No battery reading available", systemImage: "battery.0percent")
                        .font(.title3.weight(.medium))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .foregroundStyle(DashboardStyle.ivory)
        .background {
            RoundedRectangle(cornerRadius: 17)
                .fill(
                    LinearGradient(colors: [DashboardStyle.ink, DashboardStyle.ink, Color(red: 0.13, green: 0.14, blue: 0.16)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 17)
                .strokeBorder(DashboardStyle.metal, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private var eyebrow: some View {
        Text("Current battery")
            .font(.caption.weight(.semibold))
            .tracking(1.05)
            .textCase(.uppercase)
            .foregroundStyle(DashboardStyle.mist)
            .accessibilityAddTraits(.isHeader)
    }

    private func chargeSummary(_ reading: BatteryReadingValue) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            eyebrow
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(number(reading.charge))
                    .font(.system(size: chargeSize, weight: .semibold))
                    .tracking(-0.035 * chargeSize)
                Text("%")
                    .font(.system(size: chargeSize * 0.48, weight: .medium))
                    .foregroundStyle(DashboardStyle.mist)
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Charge level")
            .accessibilityValue("\(number(reading.charge)) percent")

            HStack(spacing: 7) {
                Image(systemName: reading.source == .external ? "powerplug.fill" : "battery.50percent")
                    .foregroundStyle(DashboardStyle.signal)
                    .accessibilityHidden(true)
                Text("\(sourceName(reading.source)) · \(chargingState(reading.charging))")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout.weight(.medium))
            if let observedAt {
                Text("Observed \(stamp(observedAt))")
                    .font(.caption)
                    .foregroundStyle(DashboardStyle.mist)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func chargeInstrument(_ reading: BatteryReadingValue) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            BatterySegments(charge: reading.charge)
                .padding(.trailing, BatteryPowerTrace.terminalInset)
                .padding(.bottom, 14)
                .overlay {
                    BatteryPowerTrace(watts: reading.watts)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            HStack(alignment: .top, spacing: 18) {
                instrumentReading("Battery power", power(reading.watts), hint: flowLabel(reading.watts),
                                  tint: DashboardStyle.signal)
                if let estimate = reading.estimate {
                    instrumentReading("macOS · " + estimate.title, estimate.value, tint: DashboardStyle.ivory)
                }
            }
        }
    }

    private func instrumentReading(_ title: String, _ reading: String, hint: String? = nil, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(DashboardStyle.mist)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(reading)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                if let hint {
                    Text(hint).font(.caption).foregroundStyle(DashboardStyle.mist)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func flowLabel(_ watts: Double?) -> String? {
        guard let watts else { return nil }
        if watts > 0 { return "Entering battery" }
        if watts < 0 { return "Leaving battery" }
        return "No net flow"
    }
}

private struct BatteryPowerTrace: View {
    static let terminalInset: CGFloat = 17
    let watts: Double?

    var body: some View {
        Canvas { context, size in
            let terminal = CGPoint(x: size.width - Self.terminalInset, y: BatterySegments.bodyHeight / 2)
            let edge = size.width - 1.5
            let currentLine = size.height - 4
            let bend: CGFloat = 6
            let wire = Path { path in
                path.move(to: terminal)
                path.addLine(to: CGPoint(x: edge - bend, y: terminal.y))
                path.addQuadCurve(to: CGPoint(x: edge, y: terminal.y + bend),
                                  control: CGPoint(x: edge, y: terminal.y))
                path.addLine(to: CGPoint(x: edge, y: currentLine - bend))
                path.addQuadCurve(to: CGPoint(x: edge - bend, y: currentLine),
                                  control: CGPoint(x: edge, y: currentLine))
                path.addLine(to: CGPoint(x: 3, y: currentLine))
            }
            context.stroke(wire, with: .color(DashboardStyle.mist.opacity(0.40)), lineWidth: 1)
            let node = Path(ellipseIn: CGRect(x: 1, y: currentLine - 2, width: 4, height: 4))
            context.fill(node, with: .color(watts == nil ? DashboardStyle.mist : DashboardStyle.signal))

            if let watts, watts != 0 {
                let tip = size.width * 0.68
                let tail = tip + (watts > 0 ? -5 : 5)
                let chevron = Path { path in
                    path.move(to: CGPoint(x: tail, y: currentLine - 3))
                    path.addLine(to: CGPoint(x: tip, y: currentLine))
                    path.addLine(to: CGPoint(x: tail, y: currentLine + 3))
                }
                context.stroke(chevron, with: .color(DashboardStyle.signal),
                               style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

private struct BatterySegments: View {
    static let bodyHeight: CGFloat = 58
    let charge: Double
    private let count = 8

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                HStack(spacing: 4) {
                    ForEach(0..<count, id: \.self) { segment in
                        cell(fraction: fill(for: segment))
                    }
                }
                .padding(6)
                .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 9))
                .overlay {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(DashboardStyle.mist.opacity(0.55), lineWidth: 1)
                }

                UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3)
                    .fill(DashboardStyle.mist.opacity(0.60))
                    .frame(width: 6, height: 23)
            }
            .frame(height: Self.bodyHeight)

            HStack {
                Text("0%")
                Spacer()
                Text("50%")
                Spacer()
                Text("100%")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(DashboardStyle.mist)
            .padding(.trailing, 6)
        }
        .accessibilityHidden(true)
    }

    private func fill(for segment: Int) -> Double {
        guard charge.isFinite else { return 0 }
        return max(0, min(1, charge / 100 * Double(count) - Double(segment)))
    }

    private func cell(fraction: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        return GeometryReader { geometry in
            shape
                .fill(DashboardStyle.metal)
                .overlay(alignment: .leading) {
                    LinearGradient(
                        colors: [DashboardStyle.ivory, Color(red: 0.85, green: 0.82, blue: 0.77)],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(width: geometry.size.width * fraction)
                }
                .clipShape(shape)
        }
    }
}
