import AppKit
import SwiftUI
import TokieCore

/// Visual language from the prototype (docs/design/tokie-gui-prototype/README.md), with dark-mode pairs.
enum Theme {
    static let ink = Color(light: 0x1D1D1F, dark: 0xF2F2F4)
    static let ink2 = Color(light: 0x3A3A40, dark: 0xD0D0D6)
    static let ink3 = Color(light: 0x4A4A52, dark: 0xB4B4BC)
    static let muted = Color(light: 0x6B6B72, dark: 0x9A9AA2)
    static let border = Color(light: 0xE6E6EA, dark: 0x34343A)
    static let border2 = Color(light: 0xDADADF, dark: 0x3E3E45)
    static let gridLine = Color(light: 0xEFEFF2, dark: 0x2A2A30)
    static let canvas = Color(light: 0xFFFFFF, dark: 0x1C1C1E)
    static let panel = Color(light: 0xFAFAFB, dark: 0x202023)
    static let segmentBg = Color(light: 0xF1F1F3, dark: 0x2C2C30)
    static let segmentOn = Color(light: 0xFFFFFF, dark: 0x48484F)
    static let selectedRow = Color(light: 0xE2E2E7, dark: 0x33333A)
    static let track = Color(light: 0xEDEDF0, dark: 0x2E2E33)
    static let accent = Color(light: 0x3B5BDB, dark: 0x7D95FF)
    static let accentBg = Color(light: 0xEDF2FF, dark: 0x22294A)
    static let accentBorder = Color(light: 0xBAC8FF, dark: 0x3B4A8C)
    static let primaryButton = Color(light: 0x1D1D1F, dark: 0xF2F2F4)
    static let primaryButtonText = Color(light: 0xFFFFFF, dark: 0x1D1D1F)
    static let green = Color(hex: "#2F9E44")
    static let amber = Color(hex: "#F59F00")
    static let red = Color(hex: "#E03131")
    static let gray = Color(hex: "#ADB5BD")
    static let now = Color(hex: "#E03131")

    /// Neutral fill for the "everything else" segment of a stacked bar.
    static let other = Color(light: 0xC4C4CC, dark: 0x62626C)

    /// Durations and counts: the system face with tabular digits so columns line up without
    /// the slashed zeros and wide letterforms of a monospaced face.
    static func figures(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }

    /// An app's or website's stable color, stepped for the current appearance.
    static func usage(_ key: UsageKey) -> Color { Color(light: key.colorHex, dark: key.darkColorHex) }
}

extension Color {
    init(hex: String) { self.init(nsColor: NSColor(hex: hex)) }

    init(light: String, dark: String) {
        let l = NSColor(hex: light), d = NSColor(hex: dark)
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? d : l
        })
    }

    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(rgb: dark) : NSColor(rgb: light)
        })
    }
}

extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }

    convenience init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        self.init(rgb: UInt32(s, radix: 16) ?? 0xADB5BD)
    }
}

// MARK: - Shared controls

/// Pill segmented control from the prototype (gray track, white selected segment).
struct SegmentedPicker<T: Hashable>: View {
    let options: [T]
    @Binding var selection: T
    let label: (T) -> String
    var mono = false
    var height: CGFloat = 26

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { o in
                let on = o == selection
                Button { selection = o } label: {
                    Text(label(o))
                        .font(mono ? .system(size: 12, design: .monospaced) : .system(size: 12, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? Theme.ink : Theme.muted)
                        .padding(.horizontal, 10)
                        .frame(height: height)
                        .background(RoundedRectangle(cornerRadius: 6).fill(on ? Theme.segmentOn : .clear)
                            .shadow(color: .black.opacity(on ? 0.12 : 0), radius: 1, y: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.segmentBg))
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = 34
    func makeBody(configuration: Configuration) -> some View {
        StyledButton(configuration: configuration, height: height, primary: true, horizontalPadding: 14)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    var height: CGFloat = 34
    var horizontalPadding: CGFloat = 12
    func makeBody(configuration: Configuration) -> some View {
        StyledButton(configuration: configuration, height: height, primary: false, horizontalPadding: horizontalPadding)
    }
}

/// Shared body for the primary (filled) and secondary (outlined) buttons, with hover, press and disabled states.
private struct StyledButton: View {
    let configuration: ButtonStyleConfiguration
    let height: CGFloat
    let primary: Bool
    let horizontalPadding: CGFloat
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.system(size: 13, weight: primary ? .semibold : .medium))
            .foregroundStyle(primary ? Theme.primaryButtonText : Theme.ink)
            .padding(.horizontal, horizontalPadding)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: 8).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(primary ? .clear : Theme.border2))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: hovered)
    }

    private var fill: Color {
        let active = isEnabled && (configuration.isPressed || hovered)
        if primary { return Theme.primaryButton.opacity(isEnabled && configuration.isPressed ? 0.75 : active ? 0.88 : 1) }
        if isEnabled && configuration.isPressed { return Theme.selectedRow }
        return active ? Theme.panel : Theme.canvas
    }
}

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.5)
            .foregroundStyle(Theme.muted)
    }
}

/// Small rounded swatch identifying an app or website.
struct ColorDot: View {
    let color: Color
    var size: CGFloat = 9
    var body: some View {
        RoundedRectangle(cornerRadius: size / 3).fill(color).frame(width: size, height: size)
    }
}

/// The Tokie logo mark.
struct LogoMark: View {
    var size: CGFloat = 26
    var body: some View {
        Canvas { ctx, sz in
            let s = sz.width / 26
            let c = CGPoint(x: 13 * s, y: 13 * s)
            let tile = Path(roundedRect: CGRect(origin: .zero, size: sz), cornerRadius: 7 * s, style: .continuous)
            ctx.fill(
                tile,
                with: .linearGradient(
                    Gradient(colors: [Color(hex: "#2C2D33"), Color(hex: "#141518")]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: sz.height)
                )
            )
            var wedge = Path()
            wedge.move(to: c)
            wedge.addArc(center: c, radius: 6.5 * s, startAngle: .degrees(-90), endAngle: .degrees(30), clockwise: false)
            wedge.closeSubpath()
            ctx.fill(wedge, with: .color(Color(hex: "#5C85FF").opacity(0.28)))
            ctx.stroke(Path(ellipseIn: CGRect(x: 6 * s, y: 6 * s, width: 14 * s, height: 14 * s)), with: .color(.white), lineWidth: 2 * s)
            var hand = Path()
            hand.move(to: CGPoint(x: 13 * s, y: 8.6 * s))
            hand.addLine(to: c)
            hand.addLine(to: CGPoint(x: 16.2 * s, y: 14.8 * s))
            ctx.stroke(hand, with: .color(Color(hex: "#7EA6FF")), style: StrokeStyle(lineWidth: 2 * s, lineCap: .round, lineJoin: .round))
            ctx.fill(Path(ellipseIn: CGRect(x: 11.7 * s, y: 11.7 * s, width: 2.6 * s, height: 2.6 * s)), with: .color(.white))
            ctx.fill(Path(ellipseIn: CGRect(x: 12.3 * s, y: 12.3 * s, width: 1.4 * s, height: 1.4 * s)), with: .color(Color(hex: "#7EA6FF")))
        }
        .frame(width: size, height: size)
    }
}
