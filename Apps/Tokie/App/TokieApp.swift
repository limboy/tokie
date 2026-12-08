import AppKit
import SwiftUI
import TokieCore

@main
struct TokieApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Tokie", id: "main") {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 880, minHeight: 680)
                .onAppear { appDelegate.model = model }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 880)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Go") {
                Button("Previous Week") { model.reviewDay = Calendar.current.date(byAdding: .day, value: -7, to: model.reviewDay) ?? model.reviewDay }
                    .keyboardShortcut("[", modifiers: .command)
                Button("Next Week") { model.reviewDay = Calendar.current.date(byAdding: .day, value: 7, to: model.reviewDay) ?? model.reviewDay }
                    .keyboardShortcut("]", modifiers: .command)
                Button("This Week") { model.reviewDay = Calendar.current.startOfDay(for: Date()) }
                    .keyboardShortcut("t", modifiers: .command)
            }
            CommandGroup(replacing: .appSettings) {
                OpenSettingsMenuButton()
            }
        }

        Window("Settings", id: "settings") {
            SettingsWindowRoot()
                .environmentObject(model)
                .frame(minWidth: 820, minHeight: 560)
                .background(Theme.canvas)
                .foregroundStyle(Theme.ink)
        }
        .defaultSize(width: 1000, height: 680)
    }
}

private struct OpenSettingsMenuButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Settings…") { openWindow(id: "settings") }
            .keyboardShortcut(",", modifiers: .command)
    }
}

private struct SettingsWindowRoot: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        SettingsView()
            .onOpenURL { url in model.handle(url: url) { openWindow(id: "settings") } }
            .alert(item: $model.alert) { a in
                Alert(title: Text(a.title), message: Text(a.message), dismissButton: .default(Text("OK")))
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        HelperManager.shared.ensureRunning()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Tracking lives in TokieHelper; closing the window can quit the viewer.
        true
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if let error = model.loadError {
                VStack(spacing: 12) {
                    LogoMark(size: 40)
                    Text("Tokie couldn’t open its database").font(.system(size: 16, weight: .bold))
                    Text(error).font(.system(size: 12)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.canvas)
            } else {
                ReviewView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.canvas)
                    .ignoresSafeArea()
                    .background(WindowConfigurator())
                    .foregroundStyle(Theme.ink)
                    .alert(item: $model.alert) { a in
                        Alert(title: Text(a.title), message: Text(a.message), dismissButton: .default(Text("OK")))
                    }
            }
        }
        .onOpenURL { url in model.handle(url: url) { openWindow(id: "settings") } }
    }
}

/// Insets the hidden-titlebar traffic-light buttons to align with the toolbar controls.
private struct WindowConfigurator: NSViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = HostView()
        view.onAttach = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let window = nsView.window {
            context.coordinator.attach(to: window)
        }
    }

    private final class HostView: NSView {
        var onAttach: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onAttach?(window) }
        }
    }

    @MainActor
    final class Coordinator {
        private weak var observedWindow: NSWindow?
        nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

        deinit {
            for o in observers { NotificationCenter.default.removeObserver(o) }
        }

        func attach(to window: NSWindow) {
            if observedWindow !== window {
                for o in observers { NotificationCenter.default.removeObserver(o) }
                observers.removeAll()
                observedWindow = window

                let nc = NotificationCenter.default
                let windowNames: [Notification.Name] = [
                    NSWindow.didResizeNotification,
                    NSWindow.didEndLiveResizeNotification,
                    NSWindow.didBecomeKeyNotification,
                    NSWindow.didExitFullScreenNotification,
                ]
                for name in windowNames {
                    observers.append(nc.addObserver(forName: name, object: window, queue: .main) { [weak self, weak window] _ in
                        MainActor.assumeIsolated {
                            if let window { self?.apply(to: window) }
                        }
                    })
                }
                if let sv = window.standardWindowButton(.closeButton)?.superview {
                    sv.postsFrameChangedNotifications = true
                    observers.append(nc.addObserver(forName: NSView.frameDidChangeNotification, object: sv, queue: .main) { [weak self, weak window] _ in
                        MainActor.assumeIsolated {
                            if let window { self?.apply(to: window) }
                        }
                    })
                }
            }
            apply(to: window)
            DispatchQueue.main.async { [weak self, weak window] in
                if let window { self?.apply(to: window) }
            }
        }

        private func apply(to window: NSWindow) {
            guard !window.styleMask.contains(.fullScreen) else { return }
            let leftX: CGFloat = 18
            let spacing: CGFloat = 22
            let topInset: CGFloat = 18
            let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            for (i, type) in types.enumerated() {
                guard let btn = window.standardWindowButton(type), let sv = btn.superview else { continue }
                let x = leftX + CGFloat(i) * spacing
                let y = sv.isFlipped ? topInset : max(0, sv.bounds.height - topInset - btn.frame.height)
                if abs(btn.frame.origin.x - x) > 0.5 || abs(btn.frame.origin.y - y) > 0.5 {
                    btn.setFrameOrigin(NSPoint(x: x, y: y))
                }
            }
        }
    }
}
