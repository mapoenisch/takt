import AppKit
import SwiftUI

/// Farbwelt „Abreißkalender“: kobaltblaue Papp-Rückwand, dünnes Kalenderpapier,
/// schwarzer Druck und Sonntagsrot. Hell ist das Blatt bei Tageslicht, dunkel unter der Lampe.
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

    // Rückwand
    static let backing = color(0x1F3FA8, 0x132A6E)
    static let backingDeep = color(0x16317F, 0x0C1C4F)
    static let onBacking = color(0xFFFFFF, 0xF3F4F7)
    static let onBackingMuted = color(0xCAD4F3, 0xAEBBE3)
    static let backingLine = color(0x4A64B8, 0x2C4186)

    // Blatt
    static let canvas = color(0xF3F2EE, 0x262420)
    static let rail = backing
    static let panel = color(0xEAE8E1, 0x2F2D28)
    static let raised = color(0xFBFAF7, 0x2C2A26)
    static let line = color(0xD9D7D0, 0x433F38)
    static let perforation = color(0xB9B6AE, 0x7A7670)
    static let stackEdge = color(0xDEDCD5, 0x4A4740)
    static let ink = color(0x16171A, 0xEDECE7)
    static let muted = color(0x555A63, 0xAEB1B9)

    // Druckfarben
    static let blue = color(0x1F3FA8, 0x9DB6FF)
    static let action = color(0x1F3FA8, 0x4A6BD8)
    static let wash = color(0xDCE2F4, 0x2A3560)
    static let red = color(0xC0231B, 0xFF7A6E)
    static let rust = red
    static let pine = color(0x2C6A50, 0x8AC2A8)
    static let plum = color(0x744F80, 0xD6A9E0)
    static let ochre = color(0x80591A, 0xE3C178)
    static let projectColors = [blue, pine, plum, ochre, red]
    static func project(_ index: Int) -> Color { projectColors[min(max(index, 0), projectColors.count - 1)] }
}

/// Schriftstufen: schmale SF-Variante nur für Tageszahlen, sonst SF Pro.
enum Print {
    static func dayNumber(_ size: CGFloat) -> Font {
        .system(size: TextSize.scaled(size), weight: .bold).width(.compressed)
    }
}

/// Die Schriftskala. Unter `micro` (11 pt) wird nichts gesetzt; Tageszahlen laufen über `Print`.
///
/// `factor` folgt der Darstellungsoption in „Darstellung › Schriftgröße“ (⌘+ / ⌘−)
/// und reicht bis 2×, damit auch stark sehbehinderte Nutzer alles lesen können.
/// Alle Stufen werden mitgeskaliert, damit auch kleine Fristen und Quellen lesbar bleiben.
enum TextSize {
    static let defaultsKey = "takt.textScale"
    /// Grenzen der Darstellungsgröße, gemeinsam für Menübefehle und die Skalierung selbst.
    static let minScale: Double = 0.9
    static let maxScale: Double = 2.0
    private static var cachedStored: Double?
    private static var cachedFactor: CGFloat = 1
    /// Liest die gespeicherte Darstellungsgröße direkt aus den Einstellungen: kein veränderlicher
    /// globaler Zustand, damit auch Sheets und spätere Aufbauten denselben Wert sehen.
    /// Das Ergebnis wird nach Eingabewert gemerkt, statt bei jedem Aufbau neu zu rechnen.
    static var factor: CGFloat {
        let stored = UserDefaults.standard.double(forKey: defaultsKey)
        if stored == cachedStored { return cachedFactor }
        let value = CGFloat(min(maxScale, max(minScale, stored == 0 ? 1 : stored)))
        cachedStored = stored
        cachedFactor = value
        return value
    }
    static func scaled(_ size: CGFloat) -> CGFloat { (size * factor).rounded() }
    static var micro: CGFloat { scaled(11) }
    static var caption: CGFloat { scaled(12) }
    static var small: CGFloat { scaled(13) }
    static var body: CGFloat { scaled(13) }
    static var heading: CGFloat { scaled(15) }
    static var title: CGFloat { scaled(20) }
    static var display: CGFloat { scaled(24) }
    static var page: CGFloat { scaled(28) }
    static var hero: CGFloat { scaled(43) }
}

/// Die Eckenradien: Etiketten und Blattkanten, Bedienelemente, Karten.
enum Radius {
    static let small: CGFloat = 4
    static let control: CGFloat = 5
    static let card: CGFloat = 9
}

/// Kurze Druckantwort für alle eigenen Knöpfe: kaum sichtbares Eindrücken, schnell zurück.
/// Hover ist etwas ruhiger als Druck; bei „Bewegung reduzieren“ bleibt nur die Farbantwort.
private let pressMotion = Animation.easeOut(duration: 0.12)
private let hoverMotion = Animation.easeOut(duration: 0.15)
private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

/// Sichtbarer Fokusring für eigene Knöpfe und Zeilen: Tastaturbedienung braucht ein Ziel,
/// das man sieht, auch wenn der System-Fokusring auf eigenen Button-Stilen ausbleibt.
private struct FocusRing: ViewModifier {
    var corner: CGFloat = Radius.control
    @Environment(\.isFocused) private var isFocused
    func body(content: Content) -> some View {
        content.overlay {
            RoundedRectangle(cornerRadius: corner)
                .strokeBorder(Tone.blue, lineWidth: 2)
                .padding(-1)
                .opacity(isFocused ? 1 : 0)
                .allowsHitTesting(false)
        }
    }
}

extension View {
    func focusRing(_ corner: CGFloat = Radius.control) -> some View { modifier(FocusRing(corner: corner)) }
}

struct ActionStyle: ButtonStyle {
    var primary = false
    var compact = false
    var onBacking = false

    func makeBody(configuration: Configuration) -> some View {
        ActionBody(configuration: configuration, primary: primary, compact: compact, onBacking: onBacking)
    }

    private struct ActionBody: View {
        var configuration: ButtonStyle.Configuration
        var primary: Bool
        var compact: Bool
        var onBacking: Bool
        @State private var hovered = false
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            let fill: Color = onBacking ? (primary ? Tone.canvas : Tone.backingDeep) : (primary ? Tone.action : Tone.raised)
            let text: Color = onBacking ? (primary ? Tone.blue : Tone.onBacking) : (primary ? .white : Tone.ink)
            let stroke: Color = onBacking || primary ? .clear : Tone.line
            // Hover und Drücken dunkeln die Fläche ab: der Knopf antwortet, bevor er gedrückt wird.
            let shade = configuration.isPressed ? 0.14 : hovered ? 0.05 : 0
            return configuration.label
                .font(.system(size: TextSize.small, weight: .semibold))
                .padding(.horizontal, compact ? 10 : 14)
                .frame(minHeight: compact ? 32 : 34)
                .foregroundStyle(text)
                .background(fill, in: RoundedRectangle(cornerRadius: Radius.control))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.control).strokeBorder(stroke)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.control)
                        .fill(Color.black.opacity(shade))
                        .allowsHitTesting(false)
                }
                .focusRing()
                .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.97 : 1))
                .animation(reduceMotion ? nil : pressMotion, value: configuration.isPressed)
                .animation(reduceMotion ? nil : hoverMotion, value: hovered)
                .onHover { hovered = $0 }
        }
    }
}

struct RowStyle: ButtonStyle {
    var selected = false
    var onBacking = false

    func makeBody(configuration: Configuration) -> some View {
        RowBody(configuration: configuration, selected: selected, onBacking: onBacking)
    }

    struct RowBody: View {
        var configuration: ButtonStyle.Configuration
        var selected: Bool
        var onBacking: Bool
        @State private var hovered = false
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            // Gedrückt zeigt die Zeile ihre Auswahlfarbe; der Text bleibt voll lesbar.
            let pressed = configuration.isPressed
            let fill: Color = onBacking
                ? (selected || pressed ? Tone.backingDeep : hovered ? Tone.backingDeep.opacity(0.55) : .clear)
                : (selected || pressed ? Tone.wash : hovered ? Tone.line.opacity(0.5) : .clear)
            configuration.label
                .contentShape(Rectangle())
                .background(fill, in: RoundedRectangle(cornerRadius: Radius.control))
                .focusRing()
                .onHover { hovered = $0 }
        }
    }
}

/// Gepunktete Abrisskante am oberen Rand jedes Blatts.
struct Perforation: View {
    var body: some View {
        ZStack {
            Tone.panel
            Line().stroke(Tone.perforation, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.1, 5]))
                .frame(height: 1.5)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX + 4, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX - 4, y: rect.midY))
            }
        }
    }
}

/// Ein Kalenderblatt auf der Rückwand: Perforation oben, darunter liegende Blattkanten.
struct PaperSheet<Content: View>: View {
    var stacked = true
    @ViewBuilder var content: Content

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 2,
                                           bottomTrailingRadius: 2, topTrailingRadius: 4)
        ZStack(alignment: .bottom) {
            if stacked {
                shape.fill(Tone.stackEdge.opacity(0.75)).padding(.horizontal, 12).offset(y: 9)
                shape.fill(Tone.stackEdge).padding(.horizontal, 6).offset(y: 4.5)
            }
            VStack(spacing: 0) {
                Perforation()
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .background(Tone.canvas)
            .clipShape(shape)
            .shadow(color: .black.opacity(0.22), radius: 5, x: 0, y: 2)
        }
    }
}

/// Das Programmzeichen: ein kleines Abreißblatt.
struct Mark: View {
    var light = false
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Tone.red).frame(height: 6)
            VStack(alignment: .leading, spacing: 3) {
                Capsule().frame(width: 12, height: 2)
                Capsule().frame(width: 8, height: 2)
            }
            .foregroundStyle(Tone.ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 22, height: 26)
        .background(Tone.canvas)
        .clipShape(RoundedRectangle(cornerRadius: Radius.small))
        .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
        .accessibilityHidden(true)
    }
}
