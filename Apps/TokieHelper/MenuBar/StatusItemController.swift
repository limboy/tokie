import AppKit
import TokieCore
import TokieTracking

@MainActor
protocol StatusItemActions: AnyObject {
    func openMainApp(path: String?)
    func pause(minutes: Double?)
    func resume()
    func quitHelper()
}

/// `NSStatusItem` with a filled icon while tracking and a hollow one while paused (§6.2).
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let store: TokieStore
    private let collector: ActivityCollector
    private let menu = NSMenu()
    weak var actions: StatusItemActions?
    private var lastPaused: Bool?

    init(store: TokieStore, collector: ActivityCollector, actions: StatusItemActions) {
        self.store = store
        self.collector = collector
        self.actions = actions
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        item.button?.imagePosition = .imageOnly
        updateIcon()
    }

    func updateIcon() {
        updateIcon(paused: collector.snapshot.paused)
    }

    private func updateIcon(paused: Bool) {
        guard lastPaused != paused else { return }
        lastPaused = paused
        guard let button = item.button else { return }
        button.image = Self.icon(paused: paused)
        button.toolTip = paused ? "Tokie — Paused" : "Tokie"
        button.setAccessibilityLabel(paused ? "Tokie, paused" : "Tokie")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        let snap = collector.snapshot
        updateIcon(paused: snap.paused)
        menu.removeAllItems()

        let statusTitle = snap.paused
            ? (snap.pausedUntil.map { "Paused until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Paused")
            : snap.idle ? "Idle" : snap.app.map { "Tracking \($0)" } ?? "Tracking"
        menu.addItem(disabledItem(statusTitle))

        if let report = try? store.usage(DayRange.day(containing: Date())) {
            menu.addItem(.separator())
            menu.addItem(disabledItem("Today: \(DurationFormat.compact(report.trackedSeconds))"))
            for stat in report.apps.prefix(3) {
                let line = disabledItem("\(stat.key.label)  \(DurationFormat.compact(stat.seconds))")
                line.image = Self.appIcon(report.bundleIds[stat.key.label])
                menu.addItem(line)
            }
        }

        menu.addItem(.separator())

        if snap.paused {
            menu.addItem(actionItem("Resume Tracking", action: #selector(resumeTracking)))
        } else {
            let pauseItem = NSMenuItem(title: "Pause Tracking", action: nil, keyEquivalent: "")
            pauseItem.isEnabled = true
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            submenu.addItem(actionItem("For 15 Minutes", action: #selector(pause15Minutes)))
            submenu.addItem(actionItem("For 1 Hour", action: #selector(pause1Hour)))
            submenu.addItem(actionItem("Until Tomorrow", action: #selector(pauseUntilTomorrow)))
            submenu.addItem(actionItem("Until Resumed", action: #selector(pauseUntilResumed)))
            pauseItem.submenu = submenu
            menu.addItem(pauseItem)
        }

        menu.addItem(.separator())

        menu.addItem(actionItem("Open Tokie", action: #selector(openTokie), keyEquivalent: "o"))
        menu.addItem(actionItem("Settings…", action: #selector(openAppSettings), keyEquivalent: ","))
        menu.addItem(actionItem("Check for Updates…", action: #selector(checkForUpdates)))

        menu.addItem(.separator())

        menu.addItem(actionItem("Quit TokieHelper", action: #selector(quitHelper), keyEquivalent: "q"))
    }

    private static func appIcon(_ bundleId: String?) -> NSImage? {
        guard let bundleId, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func actionItem(_ title: String, action: Selector, keyEquivalent: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        return item
    }

    @objc private func resumeTracking() {
        actions?.resume()
    }

    @objc private func pause15Minutes() {
        actions?.pause(minutes: 15)
    }

    @objc private func pause1Hour() {
        actions?.pause(minutes: 60)
    }

    @objc private func pauseUntilTomorrow() {
        actions?.pause(minutes: DayRange.minutesLeftToday())
    }

    @objc private func pauseUntilResumed() {
        actions?.pause(minutes: nil)
    }

    @objc private func openTokie() {
        actions?.openMainApp(path: nil)
    }

    // Named `openAppSettings` rather than `openSettings` because AppKit auto-assigns a gear icon to `openSettings` on macOS 26+.
    @objc private func openAppSettings() {
        actions?.openMainApp(path: "open?view=settings")
    }

    @objc private func checkForUpdates() {
        actions?.openMainApp(path: "check-for-updates")
    }

    @objc private func quitHelper() {
        actions?.quitHelper()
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
