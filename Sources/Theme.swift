import AppKit
import SwiftUI

enum Tone {
    private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        func native(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: Double((hex >> 16) & 255) / 255,
                    green: Double((hex >> 8) & 255) / 255,
                    blue: Double(hex & 255) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { appearance in
            native(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
        })
    }

    static let canvas = color(0xFCFBF8, 0x191B20)
    static let rail = color(0xF1EFEA, 0x20232A)
    static let panel = color(0xF7F6F2, 0x1D2026)
    static let raised = color(0xFFFFFF, 0x252830)
    static let line = color(0xE2DFD7, 0x363C46)
    static let ink = color(0x252A34, 0xF3F4F7)
    static let muted = color(0x59616F, 0xB4BAC6)
    static let blue = color(0x234CBC, 0x9DB6FF)
    static let action = color(0x254BB2, 0x3157C2)
    static let wash = color(0xE6EBF9, 0x2C3655)
    static let rust = color(0x984736, 0xF1A08E)
    static let pine = color(0x32705A, 0x8AC2A8)
    static let plum = color(0x795483, 0xD6A9E0)
    static let ochre = color(0x876120, 0xE3C178)
    static let projectColors = [blue, pine, plum, ochre, rust]
    static func project(_ index: Int) -> Color { projectColors[min(max(index, 0), projectColors.count - 1)] }
}

struct ActionStyle: ButtonStyle {
    var primary = false
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, compact ? 10 : 14)
            .frame(minHeight: compact ? 28 : 34)
            .foregroundStyle(primary ? .white : Tone.ink)
            .background(primary ? Tone.action : Tone.raised, in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7).strokeBorder(primary ? .clear : Tone.line)
            }
            .opacity(configuration.isPressed ? 0.76 : 1)
    }
}

struct RowStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        RowBody(configuration: configuration, selected: selected)
    }

    struct RowBody: View {
        var configuration: ButtonStyle.Configuration
        var selected: Bool
        @State private var hovered = false

        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .background(selected ? Tone.wash : hovered ? Tone.line.opacity(0.42) : .clear,
                            in: RoundedRectangle(cornerRadius: 7))
                .opacity(configuration.isPressed ? 0.72 : 1)
                .onHover { hovered = $0 }
        }
    }
}

struct Mark: View {
    var light = false
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Capsule().frame(width: 14, height: 2)
            Capsule().frame(width: 10, height: 2)
            Capsule().frame(width: 6, height: 2)
        }
        .foregroundStyle(light ? .white : Tone.blue)
        .rotationEffect(.degrees(-12))
        .frame(width: 28, height: 28)
        .background(light ? Tone.action : Tone.wash, in: RoundedRectangle(cornerRadius: 7))
        .accessibilityHidden(true)
    }
}
