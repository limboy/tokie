import AppKit
import SwiftUI
import TokieCore

@main
struct TokieApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Tokie", id: "main") {
            RootView(appDelegate: appDelegate)
                .environmentObject(model)
                .frame(minWidth: 940, minHeight: 680)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 880)
        // tokie:// URLs are handled by AppDelegate. While the main window is open, keep SwiftUI
        // from also routing them here: it re-presents the window (flickering it behind and in
        // front of other apps) before Settings opens. When the window isn't open (e.g. a URL
        // launches the app), let the scene match so SwiftUI creates it.
        .handlesExternalEvents(matching: model.isMainWindowOpen ? [] : ["*"])
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                CheckForUpdatesCommandView(updater: model.updater)
            }
            CommandGroup(after: .textEditing) {
                Button("Find…") { model.searchRequests += 1 }
                    .keyboardShortcut("f", modifiers: .command)
            }
            CommandMenu("Go") {
                Button("Week") { model.setScope(.week) }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Month") { model.setScope(.month) }
                    .keyboardShortcut("2", modifiers: .command)
                Divider()
                Button("Previous \(model.reviewScope.rawValue)") { model.shiftPeriod(-1) }
                    .keyboardShortcut("[", modifiers: .command)
                Button("Next \(model.reviewScope.rawValue)") { model.shiftPeriod(1) }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(model.isShowingCurrentPeriod)
                Button("This \(model.reviewScope.rawValue)") { model.showCurrentPeriod() }
                    .keyboardShortcut("t", modifiers: .command)
                    .disabled(model.isShowingCurrentPeriod)
            }
        }

        // The standard macOS settings window: toolbar tabs, app menu "Settings…" (⌘,), sized per tab.
        Settings {
            SettingsWindowRoot(appDelegate: appDelegate)
                .environmentObject(model)
        }
        .windowResizability(.contentSize)
    }
}

private struct CheckForUpdatesCommandView: View {
    @ObservedObject var updater: UpdateController

    var body: some View {
        Button("Check for Updates…") {
            updater.checkForUpdates()
        }
        .disabled(!updater.canCheckForUpdates)
    }
}

private struct SettingsWindowRoot: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openSettings) private var openSettings
    let appDelegate: AppDelegate

    var body: some View {
        SettingsView()
            .onAppear { appDelegate.register(model: model, source: "settings") { openSettings() } }
            .onDisappear { appDelegate.unregister(source: "settings") }
            .alert(item: $model.alert) { a in
                Alert(title: Text(a.title), message: Text(a.message), dismissButton: .default(Text("OK")))
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    private var openSettingsHandlers: [String: () -> Void] = [:]
    private var pendingURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        HelperManager.shared.ensureRunning()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        pendingURLs.append(contentsOf: urls)
        flushPendingURLs()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Tracking lives in TokieHelper; closing the window can quit the viewer.
        true
    }

    func register(model: AppModel, source: String, openSettings: @escaping () -> Void) {
        self.model = model
        openSettingsHandlers[source] = openSettings
        flushPendingURLs()
    }

    func unregister(source: String) {
        openSettingsHandlers.removeValue(forKey: source)
    }

    private func flushPendingURLs() {
        guard let model, !openSettingsHandlers.isEmpty, !pendingURLs.isEmpty else { return }
        let urls = pendingURLs
        pendingURLs.removeAll()
        // Defer one runloop turn so SwiftUI finishes ordering its own scene window before
        // presenting Settings or Sparkle's updater dialog on top of it.
        DispatchQueue.main.async { [weak self, weak model] in
            MainActor.assumeIsolated {
                guard let self, let model else { return }
                for url in urls {
                    model.handle(url: url) { [weak self] in
                        self?.openSettingsWindow()
                    }
                }
            }
        }
    }

    private func openSettingsWindow() {
        let open = openSettingsHandlers["main"] ?? openSettingsHandlers.values.first
        open?()
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openSettings) private var openSettings
    let appDelegate: AppDelegate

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
        .onAppear {
            model.isMainWindowOpen = true
            appDelegate.register(model: model, source: "main") { openSettings() }
        }
        .onDisappear {
            model.isMainWindowOpen = false
            appDelegate.unregister(source: "main")
        }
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
