import AppKit
import SwiftUI
import TokieCore
import TokieTracking

/// Floating, non-activating panel that can take keyboard input and shows over full-screen apps (§5.2).
final class PromptPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init<V: View>(root: V) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 420, height: 300),
                   styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .closable],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        let host = NSHostingView(rootView: root)
        host.sizingOptions = [.preferredContentSize]
        contentView = host
    }

    func present() {
        layoutIfNeeded()
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            setFrameOrigin(NSPoint(x: f.maxX - frame.width - 20, y: f.maxY - frame.height - 20))
        }
        orderFrontRegardless()
        makeKey()
    }
}

@MainActor
final class PanelController {
    let store: TokieStore
    let calendar: CalendarService
    private var idlePanel: PromptPanel?
    private var callPanel: PromptPanel?

    init(store: TokieStore, calendar: CalendarService) {
        self.store = store
        self.calendar = calendar
    }

    func showIdle(start: Date, end: Date) {
        idlePanel?.close()
        let projects = (try? store.projectTree()) ?? ProjectTree([])
        let view = IdlePromptView(start: start, end: end, tree: projects) { [weak self] result in
            self?.handleIdle(result, start: start, end: end)
        }
        let panel = PromptPanel(root: view)
        idlePanel = panel
        panel.present()
    }

    func showCall(_ call: CallDetector.Call) {
        callPanel?.close()
        let tree = (try? store.projectTree()) ?? ProjectTree([])
        let event = calendar.events(from: call.start.addingTimeInterval(-600), to: call.end.addingTimeInterval(600),
                                    calendarIds: store.settings().calendarIdentifiers)
            .filter { !$0.isAllDay }
            .max { overlap($0, call) < overlap($1, call) }
        let matched = event.flatMap { overlap($0, call) > 0 ? $0 : nil }
        let view = CallPromptView(call: call, event: matched, tree: tree) { [weak self] result in
            self?.handleCall(result, call: call)
        }
        let panel = PromptPanel(root: view)
        callPanel = panel
        panel.present()
    }

    private func overlap(_ e: CalendarEventInfo, _ c: CallDetector.Call) -> Double {
        max(0, min(e.endAt, c.end.unix) - max(e.startAt, c.start.unix))
    }

    private func handleIdle(_ result: PromptResult, start: Date, end: Date) {
        switch result {
        case let .log(title, projectId, billing):
            if let device = try? store.currentDeviceId() {
                _ = try? store.save(TaskEntry(deviceId: device, startAt: start.unix, endAt: end.unix, title: title.ifEmpty("Away from Mac"),
                                              projectId: projectId, billingStatus: billing, source: .idlePrompt))
                DarwinNotifier.post(.dataChanged)
            }
        case .undo:
            Self.undoLast(store: store, start: start, source: .idlePrompt)
        case .discard:
            break
        case .close:
            idlePanel?.close()
            idlePanel = nil
        }
    }

    private func handleCall(_ result: PromptResult, call: CallDetector.Call) {
        switch result {
        case let .log(title, projectId, billing):
            if let device = try? store.currentDeviceId() {
                _ = try? store.save(TaskEntry(deviceId: device, startAt: call.start.unix, endAt: call.end.unix, title: title.ifEmpty("\(call.appName) call"),
                                              projectId: projectId, billingStatus: billing, source: .callPrompt))
                DarwinNotifier.post(.dataChanged)
            }
        case .discard, .undo:
            break
        case .close:
            callPanel?.close()
            callPanel = nil
        }
    }

    /// Undo removes the entry most recently logged from a prompt in this window of time.
    static func undoLast(store: TokieStore, start: Date, source: EntrySource) {
        guard let entries = try? store.entries(from: start.addingTimeInterval(-1), to: start.addingTimeInterval(1)) else { return }
        if let e = entries.last(where: { $0.source == source && abs($0.startAt - start.unix) < 1 }), let id = e.id {
            try? store.deleteEntry(id)
            DarwinNotifier.post(.dataChanged)
        }
    }
}

enum PromptResult {
    case log(title: String, projectId: Int64?, billing: BillingStatus)
    case discard
    case undo
    case close
}
