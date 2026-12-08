import AppKit
import SwiftUI
import TokieCore

/// Green pill switch from the prototype.
struct PillSwitch: View {
    @Binding var isOn: Bool
    var disabled = false
    var body: some View {
        Button { if !disabled { isOn.toggle() } } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? Theme.green : Color(light: 0xCFCFD6, dark: 0x4A4A52))
                Circle().fill(.white).frame(width: 18, height: 18).padding(2)
                    .shadow(color: .black.opacity(0.15), radius: 1, y: 1)
            }
            .frame(width: 40, height: 22)
            .animation(.easeOut(duration: 0.12), value: isOn)
        }
        .buttonStyle(.plain)
        .opacity(disabled ? 0.45 : 1)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// Small 30×30 bordered icon button (timeline day navigation).
struct IconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink2)
                .frame(width: 30)
        }
        .buttonStyle(SmallBorderedButtonStyle(horizontalPadding: 0))
        .accessibilityLabel(label)
    }
}

struct SmallBorderedButtonStyle: ButtonStyle {
    var horizontalPadding: CGFloat = 12

    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, horizontalPadding: horizontalPadding)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let horizontalPadding: CGFloat
        @State private var hovered = false

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, horizontalPadding)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7).fill(fill))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.border2))
                .contentShape(Rectangle())
                .onHover { hovered = $0 }
        }

        private var fill: Color {
            if configuration.isPressed { return Theme.selectedRow }
            if hovered { return Theme.panel }
            return Theme.canvas
        }
    }
}

/// Enables native window dragging and titlebar double-click behavior behind custom toolbar headers
/// without intercepting interactive SwiftUI controls layered above it.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize" {
                case "Minimize": window?.miniaturize(nil)
                case "None": break
                default: window?.zoom(nil)
                }
                return
            }
            window?.performDrag(with: event)
        }
    }
}

/// Monospaced code/preview block.
struct CodeBlock: View {
    let text: String
    var copyable = false
    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView([.vertical, .horizontal]) {
                Text(text)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color(light: 0xE9E9EE, dark: 0xE9E9EE))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(light: 0x1D1D1F, dark: 0x111113)))
            if copyable {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).padding(8)
                }
                .buttonStyle(.plain)
                .help("Copy")
            }
        }
    }
}

struct KPICard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.canvas))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
    }
}

/// Horizontal bar used in Overview lists and the inspector breakdown.
struct ValueBar: View {
    var fraction: Double
    var color: Color
    var height: CGFloat = 6
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2).fill(Theme.track)
                RoundedRectangle(cornerRadius: height / 2).fill(color)
                    .frame(width: max(height, g.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
    }
}

extension View {
    /// Card chrome matching the prototype sections.
    func sectionCard(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.canvas))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
    }
}

enum DateText {
    static func long(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "EEEE, MMMM d"; return f.string(from: d)
    }
    static func short(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "MMM d"; return f.string(from: d)
    }
    static func weekdayShort(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "EEE"; return f.string(from: d)
    }
    /// "Dec 2 – Dec 8, 2026"
    static func range(_ r: DayRange) -> String {
        let last = r.end.addingTimeInterval(-1)
        let y = DateFormatter(); y.dateFormat = "yyyy"
        if Calendar.current.isDate(r.start, inSameDayAs: last) { return long(r.start) }
        return "\(short(r.start)) – \(short(last)), \(y.string(from: last))"
    }
}

/// One app or website with its color, name and time; used by the sidebar, Overview and Reports.
struct UsageLabel: View {
    let key: UsageKey
    var size: CGFloat = 13
    var weight: Font.Weight = .regular

    var body: some View {
        HStack(spacing: 8) {
            ProjectDot(hex: key.colorHex, size: 8)
            Text(key.label).font(.system(size: size, weight: weight)).lineLimit(1).truncationMode(.middle)
            if key.isSite {
                Image(systemName: "globe").font(.system(size: size - 3)).foregroundStyle(Theme.muted)
                    .help("Website")
            }
        }
    }
}

struct FlowRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { y += rowH + spacing; x = 0; rowH = 0 }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { y += rowH + spacing; x = bounds.minX; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}
