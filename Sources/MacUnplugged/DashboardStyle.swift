import AppKit
import SwiftUI

enum DashboardStyle {
    static let canvas = adaptive(day: 0xF5F2ED, night: 0x17181B)
    static let panel = adaptive(day: 0xFFFDFA, night: 0x212327)
    static let border = adaptive(day: 0xE2DBD2, night: 0x3A3C42)
    static let muted = adaptive(day: 0x5E5D59, night: 0xAFB1B7)
    static let coral = adaptive(day: 0xA83C35, night: 0xFF9B8B)
    static let slate = adaptive(day: 0x465C70, night: 0xA2BBD1)

    static let ink = color(0x17191B)
    static let ivory = color(0xFFF6E7)
    static let mist = color(0xC5C6C9)
    static let metal = color(0x42464E)
    static let signal = color(0xFF9B8B)

    private static func adaptive(day: UInt32, night: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return nsColor(dark ? night : day)
        })
    }

    private static func color(_ rgb: UInt32) -> Color {
        Color(nsColor: nsColor(rgb))
    }

    private static func nsColor(_ rgb: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255,
                alpha: 1)
    }
}

extension View {
    func dashboardSurface(padding: CGFloat = 14) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14)
        return self
            .padding(padding)
            .background(DashboardStyle.panel, in: shape)
            .overlay { shape.strokeBorder(DashboardStyle.border, lineWidth: 1).allowsHitTesting(false) }
    }
}

struct BatteryMetric: View {
    let title: String
    let value: String
    var emphasized = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(DashboardStyle.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(value)
                .font(emphasized ? .title3.weight(.semibold) : .headline)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
