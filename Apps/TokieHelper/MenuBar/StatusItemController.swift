import AppKit
import Combine
import SwiftUI
import TokieCore

@MainActor
protocol StatusItemActions: AnyObject {
    func openMainApp(path: String?)
    func pause(minutes: Double?)
    func resume()
    func quitHelper()
}

/// `NSStatusItem` with a filled icon while tracking and a hollow one while paused (§6.2).
@MainActor
final class StatusItemController: NSObject {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let popover = NSPopover()
    let model: HelperModel
    weak var actions: StatusItemActions?
    private var cancellables: Set<AnyCancellable> = []

    init(model: HelperModel, actions: StatusItemActions) {
        self.model = model
        self.actions = actions
        super.init()
        popover.behavior = .transient
        popover.animates = false
        let hosting = NSHostingController(rootView: MenuBarPopoverView(model: model, actions: actions) { [weak self] in
            self?.popover.performClose(nil)
        })
        // Let the popover follow the SwiftUI content's height. Without this it keeps the size measured
        // at creation, and taller content (e.g. once today's top apps load) is centered and clipped.
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        if let button = item.button {
            button.target = self
            button.action = #selector(toggle)
            button.imagePosition = .imageOnly
        }
        update()
        model.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.update() }
        }.store(in: &cancellables)
    }

    @objc func toggle() {
        if popover.isShown {
            popover.performClose(nil)
        } else if let button = item.button {
            model.refresh(full: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func update() {
        guard let button = item.button else { return }
        button.image = Self.icon(paused: model.paused)
        button.toolTip = model.paused ? "Tokie — Paused" : "Tokie"
        button.setAccessibilityLabel(model.paused ? "Tokie, paused" : "Tokie")
    }

    static func icon(paused: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { rect in
            let r = rect.insetBy(dx: 1, dy: 1)
            let circle = NSBezierPath(ovalIn: r)
            NSColor.black.setStroke()
            NSColor.black.setFill()
            if paused {
                circle.lineWidth = 1.5
                circle.stroke()
                let hand = NSBezierPath()
                hand.move(to: NSPoint(x: 8, y: 4.5)); hand.line(to: NSPoint(x: 8, y: 8)); hand.line(to: NSPoint(x: 10.5, y: 9.5))
                hand.lineWidth = 1.5; hand.lineCapStyle = .round; hand.stroke()
            } else {
                circle.fill()
                NSGraphicsContext.current?.compositingOperation = .clear
                let hand = NSBezierPath()
                hand.move(to: NSPoint(x: 8, y: 4.5)); hand.line(to: NSPoint(x: 8, y: 8)); hand.line(to: NSPoint(x: 10.5, y: 9.5))
                hand.lineWidth = 1.6; hand.lineCapStyle = .round; hand.stroke()
            }
            return true
        }
        img.isTemplate = true
        return img
    }
}

struct MenuBarPopoverView: View {
    @ObservedObject var model: HelperModel
    weak var actions: StatusItemActions?
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            current
            today
            pauseSection
            Divider()
            links
        }
        .padding(16)
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.canvas)
    }

    private var current: some View {
        HStack(spacing: 10) {
            Circle().fill(model.paused ? Theme.gray : Theme.green).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.paused ? "Tracking paused" + (model.pausedUntil.map { " · until \($0.formatted(date: .omitted, time: .shortened))" } ?? "") : "Tracking now")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
                Text(model.paused ? "Nothing is recorded while paused"
                     : [model.currentApp, model.currentTitle].compactMap { $0 }.joined(separator: " · ").ifEmpty("Nothing in focus"))
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
        }
    }

    private var today: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                stat("Today", DurationFormat.compact(model.usage?.trackedSeconds ?? 0))
                stat("Apps", "\(model.usage?.apps.count ?? 0)")
                stat("Websites", "\(model.usage?.sites.count ?? 0)")
            }
            let top = Array((model.usage?.apps ?? []).prefix(4))
            if !top.isEmpty {
                VStack(spacing: 6) {
                    ForEach(top) { s in
                        HStack(spacing: 8) {
                            ColorDot(color: Theme.usage(s.key), size: 8)
                            Text(s.key.label).font(.system(size: 12)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(DurationFormat.compact(s.seconds)).font(Theme.figures(12)).foregroundStyle(Theme.ink3)
                        }
                    }
                }
            }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 11)).foregroundStyle(Theme.muted)
            Text(value).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var pauseSection: some View {
        if model.paused {
            Button { actions?.resume() } label: {
                Label("Resume tracking", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle(height: 30))
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Pause tracking").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink3)
                HStack(spacing: 6) {
                    pauseButton("15 min", 15)
                    pauseButton("1 hour", 60)
                    pauseButton("Until resumed", nil)
                }
            }
        }
    }

    private func pauseButton(_ label: String, _ minutes: Double?) -> some View {
        Button { actions?.pause(minutes: minutes) } label: {
            Text(label).font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(SecondaryButtonStyle(height: 28, horizontalPadding: 6))
    }

    private var links: some View {
        VStack(spacing: 2) {
            link("Open Tokie", "⌘O") { actions?.openMainApp(path: nil) }
                .keyboardShortcut("o")
            link("Settings…", "⌘,") { actions?.openMainApp(path: "open?view=settings") }
                .keyboardShortcut(",")
            link("Check for Updates…", "") { actions?.openMainApp(path: "check-for-updates") }
            link("Quit TokieHelper", "⌘Q") { actions?.quitHelper() }
                .keyboardShortcut("q")
        }
    }

    private func link(_ title: String, _ trailing: String, action: @escaping () -> Void) -> some View {
        Button {
            close()
            action()
        } label: {
            HStack {
                Text(title).font(.system(size: 13)).foregroundStyle(Theme.ink)
                Spacer()
                Text(trailing).font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 8).frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverRowStyle())
    }
}

struct HoverRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverRow(configuration: configuration)
    }

    struct HoverRow: View {
        let configuration: Configuration
        @State private var hover = false
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 6).fill(hover || configuration.isPressed ? Theme.segmentBg : .clear))
                .onHover { hover = $0 }
        }
    }
}

extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
