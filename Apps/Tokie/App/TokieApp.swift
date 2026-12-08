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
                .frame(minWidth: 1100, minHeight: 680)
                .onOpenURL { model.handle(url: $0) }
                .onAppear { appDelegate.model = model }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 880)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Go") {
                ForEach(AppModel.Screen.allCases) { s in
                    Button(s.title) { model.screen = s }
                        .keyboardShortcut(KeyEquivalent(Character(String(s.shortcut))), modifiers: .command)
                }
                Divider()
                Button("Previous Day") { model.reviewDay = Calendar.current.date(byAdding: .day, value: -1, to: model.reviewDay) ?? model.reviewDay }
                    .keyboardShortcut("[", modifiers: .command)
                Button("Next Day") { model.reviewDay = Calendar.current.date(byAdding: .day, value: 1, to: model.reviewDay) ?? model.reviewDay }
                    .keyboardShortcut("]", modifiers: .command)
                Button("Today") { model.reviewDay = Calendar.current.startOfDay(for: Date()) }
                    .keyboardShortcut("t", modifiers: .command)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.screen = .settings }.keyboardShortcut(",", modifiers: .command)
            }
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

    var body: some View {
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
            HStack(spacing: 0) {
                SidebarView()
                Group {
                    switch model.screen {
                    case .review: ReviewView()
                    case .overview: OverviewView()
                    case .projects: ProjectsView()
                    case .reports: ReportsView()
                    case .settings: SettingsView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.canvas)
            }
            .ignoresSafeArea()
            .foregroundStyle(Theme.ink)
            .alert(item: $model.alert) { a in
                Alert(title: Text(a.title), message: Text(a.message), dismissButton: .default(Text("OK")))
            }
        }
    }
}
