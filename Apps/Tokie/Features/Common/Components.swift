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
    /// Tooltip, e.g. with the keyboard shortcut; defaults to the label.
    var help: String?
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink2)
                .frame(width: 30)
        }
        .buttonStyle(SmallBorderedButtonStyle(horizontalPadding: 0))
        .accessibilityLabel(label)
        .help(help ?? label)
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
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .opacity(isEnabled ? 1 : 0.4)
                .padding(.horizontal, horizontalPadding)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7).fill(fill))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.border2))
                .contentShape(Rectangle())
                .onHover { hovered = $0 }
        }

        private var fill: Color {
            guard isEnabled else { return Theme.canvas }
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
    /// Scroll inside a fixed frame (previews) or size to fit the text (short snippets).
    var scrolls = true
    @State private var copied = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if scrolls {
                    ScrollView([.vertical, .horizontal]) { content }
                } else {
                    content.fixedSize(horizontal: false, vertical: true)
                }
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(light: 0x1D1D1F, dark: 0x111113)))
            if copyable {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text.replacingOccurrences(of: "$ ", with: ""), forType: .string)
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: copied ? .bold : .regular))
                        .foregroundStyle(copied ? Theme.green : .white.opacity(0.7))
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(4)
                .help(copied ? "Copied" : "Copy")
                .accessibilityLabel(copied ? "Copied" : "Copy")
            }
        }
    }

    private var content: some View {
        Text(text)
            .font(.system(size: 11, design: .monospaced))
            .lineSpacing(3)
            .foregroundStyle(Color(light: 0xE9E9EE, dark: 0xE9E9EE))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
    }
}

/// Horizontal bar used in the inspector and Reports breakdown.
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

/// Locale-aware date labels. Formatters are built once: charts ask for these on every redraw.
enum DateText {
    private static func formatter(_ template: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = .autoupdatingCurrent
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }

    private static let longF = formatter("EEEEMMMMd")
    private static let shortF = formatter("MMMd")
    private static let weekdayF = formatter("EEE")
    private static let dayMonthYearF = formatter("MMMdyyyy")
    private static let monthYearF = formatter("MMMMyyyy")
    private static let timeF: DateFormatter = {
        let f = DateFormatter()
        f.locale = .autoupdatingCurrent
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    /// "Tuesday, December 8"
    static func long(_ d: Date) -> String { longF.string(from: d) }
    /// "Dec 8"
    static func short(_ d: Date) -> String { shortF.string(from: d) }
    /// "December 2026"
    static func monthYear(_ d: Date) -> String { monthYearF.string(from: d) }
    /// "Tue"
    static func weekdayShort(_ d: Date) -> String { weekdayF.string(from: d) }
    /// "3:05 PM" or "15:05", following the user's clock setting.
    static func time(_ d: Date) -> String { timeF.string(from: d) }

    /// "Dec 7 – 13, 2026", "Nov 30 – Dec 6, 2026" or "Dec 28, 2026 – Jan 3, 2027"
    static func range(_ r: DayRange) -> String {
        let last = r.end.addingTimeInterval(-1)
        let cal = Calendar.current
        if cal.isDate(r.start, inSameDayAs: last) { return long(r.start) }
        if !cal.isDate(r.start, equalTo: last, toGranularity: .year) {
            return "\(dayMonthYearF.string(from: r.start)) – \(dayMonthYearF.string(from: last))"
        }
        let y = cal.component(.year, from: last)
        return "\(short(r.start)) – \(short(last)), \(y)"
    }

    /// Whether the user's clock runs 1–12 with AM/PM.
    private static let uses12Hour =
        DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .autoupdatingCurrent)?.contains("a") ?? false
    private static let hourF = formatter("j")

    /// "9:00" / "09:00" / "9 AM" for a clock hour (24 is midnight at the end of the day).
    static func hour(_ hour: Int) -> String {
        guard uses12Hour, let d = Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: hour % 24)) else {
            return String(format: "%02d:00", hour)
        }
        return hourF.string(from: d)
    }

    /// Short form for chart axes: "06" or "6 AM".
    static func hourTick(_ h: Int) -> String { uses12Hour ? hour(h) : String(format: "%02d", h) }

    /// "09:00 – 10:00" or "9 AM – 10 AM" for an hour of the day.
    static func hourSpan(_ h: Int) -> String { "\(hour(h)) – \(hour(h + 1))" }
}

/// App icons by bundle identifier. Lookups go through Launch Services, so each is done once.
@MainActor
enum AppIcons {
    private static var cache: [String: NSImage?] = [:]

    static func icon(_ bundleId: String?) -> NSImage? {
        guard let bundleId else { return nil }
        if let known = cache[bundleId] { return known }
        let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        cache[bundleId] = .some(icon)
        return icon
    }
}

/// One app or website with its icon and name. Apps that aren't installed here fall back to their color swatch,
/// and websites get a globe in theirs.
struct UsageLabel: View {
    let key: UsageKey
    var bundleId: String?
    var size: CGFloat = 13
    var weight: Font.Weight = .regular

    var body: some View {
        HStack(spacing: 7) {
            mark.frame(width: size + 4, height: size + 4)
            Text(key.label).font(.system(size: size, weight: weight)).lineLimit(1).truncationMode(.middle)
        }
    }

    @ViewBuilder private var mark: some View {
        if key.isSite {
            Image(systemName: "globe").font(.system(size: size, weight: .medium)).foregroundStyle(Theme.usage(key))
                .accessibilityLabel("Website")
        } else if let icon = AppIcons.icon(bundleId) {
            Image(nsImage: icon).resizable().interpolation(.high).accessibilityHidden(true)
        } else {
            ColorDot(color: Theme.usage(key), size: 9)
        }
    }
}

/// Compact segmented control matching the header chrome.
struct SegmentPicker<Value: Hashable>: View {
    struct Item { var value: Value; var label: String; var help: String = "" }

    let items: [Item]
    let selection: Value
    /// Stretch the segments to fill the available width.
    var fills = false
    let select: (Value) -> Void
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.value) { item in
                let on = item.value == selection
                Button { select(item.value) } label: {
                    Text(item.label)
                        .font(.system(size: 12, weight: on ? .semibold : .medium).monospacedDigit())
                        .foregroundStyle(on ? Theme.ink : Theme.muted)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: fills ? .infinity : nil)
                        .frame(height: 24)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Theme.segmentOn)
                                    .shadow(color: .black.opacity(0.08), radius: 1, y: 0.5)
                                    .matchedGeometryEffect(id: "on", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.help)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.segmentBg))
        .animation(.spring(response: 0.25, dampingFraction: 0.9), value: selection)
    }
}

/// A clickable app/site row with its time and a bar scaled against the list's longest item.
struct UsageRow: View {
    let stat: UsageStat
    let top: Double
    var bundleId: String?
    var weight: Font.Weight = .regular
    /// Optional second line, e.g. the main window title in an hour.
    var caption: String?
    var help: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    UsageLabel(key: stat.key, bundleId: bundleId, size: 12, weight: weight)
                    Spacer(minLength: 8)
                    Text(DurationFormat.compact(stat.seconds)).font(Theme.figures(12)).foregroundStyle(Theme.ink3)
                }
                ValueBar(fraction: stat.seconds / max(1, top), color: Theme.usage(stat.key), height: 4)
                if let caption {
                    Text(caption).font(.system(size: 11)).foregroundStyle(Theme.muted)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowHoverStyle())
        .padding(.horizontal, -8)
        .help(help ?? "")
    }
}

/// Plain row with a soft hover wash, for list items that act as buttons.
struct RowHoverStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { HoverBody(configuration: configuration) }

    private struct HoverBody: View {
        let configuration: Configuration
        @State private var hovered = false
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 7)
                    .fill(configuration.isPressed ? Theme.selectedRow : hovered ? Theme.ink.opacity(0.05) : .clear))
                .onHover { hovered = $0 }
                .animation(.easeOut(duration: 0.12), value: hovered)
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

enum NavigationKey {
    case escape, left, right, up, down

    init?(keyCode: UInt16) {
        switch keyCode {
        case 53: self = .escape
        case 123: self = .left
        case 124: self = .right
        case 125: self = .down
        case 126: self = .up
        default: return nil
        }
    }
}

extension View {
    /// Handle Esc and the arrow keys while this view's window is key. Return false to let the key through
    /// (e.g. to an alert or a scroll view). Arrows typed into a text field are never intercepted.
    func onNavigationKey(_ handler: @escaping (NavigationKey) -> Bool) -> some View {
        background(NavigationKeyMonitor(handler: handler))
    }
}

/// Local key monitor scoped to one window; SwiftUI's key handling needs a focused control,
/// which a chart-only window doesn't have.
private struct NavigationKeyMonitor: NSViewRepresentable {
    let handler: (NavigationKey) -> Bool

    /// Keeps the search field from grabbing the keyboard as soon as the window opens.
    private final class HostView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(nil) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = HostView()
        context.coordinator.view = view
        context.coordinator.handler = handler
        context.coordinator.start()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) { context.coordinator.handler = handler }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.stop() }

    @MainActor
    final class Coordinator {
        weak var view: NSView?
        var handler: ((NavigationKey) -> Bool)?
        private var monitor: Any?

        func start() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                // Arrow keys always carry the function and numeric-pad flags.
                let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
                guard let key = NavigationKey(keyCode: event.keyCode), modifiers.isEmpty else { return event }
                let eventWindow = event.window.map(ObjectIdentifier.init)
                let handled = MainActor.assumeIsolated { () -> Bool in
                    guard let self, let window = self.view?.window, eventWindow == ObjectIdentifier(window) else { return false }
                    if key != .escape, window.firstResponder is NSText { return false }
                    return self.handler?(key) == true
                }
                return handled ? nil : event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
