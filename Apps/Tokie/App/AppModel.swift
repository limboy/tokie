import AppKit
import Foundation
import SwiftUI
import TokieCore

struct AppAlert: Identifiable {
    let id = UUID()
    var title: String
    var message: String
}

/// App-wide state: the open database, today's usage, helper health and navigation.
@MainActor
final class AppModel: ObservableObject {
    enum Screen: String, CaseIterable, Identifiable {
        case review, overview, reports, settings
        var id: String { rawValue }
        var title: String {
            switch self {
            case .review: "Review"
            case .overview: "Overview"
            case .reports: "Reports"
            case .settings: "Settings"
            }
        }
        var icon: String {
            switch self {
            case .review: "list.bullet.indent"
            case .overview: "chart.bar"
            case .reports: "doc.text"
            case .settings: "gearshape"
            }
        }
        var shortcut: Int {
            switch self {
            case .review: 1
            case .overview: 2
            case .reports: 3
            case .settings: 4
            }
        }
    }

    enum SettingsTab: String, CaseIterable, Identifiable {
        case permissions = "Permissions", tracking = "Tracking", cli = "CLI & MCP"
        var id: String { rawValue }
    }

    @Published var screen: Screen = .review
    @Published var settingsTab: SettingsTab = .permissions
    @Published var reviewDay = Calendar.current.startOfDay(for: Date())
    /// Today's time by app and site, for the sidebar.
    @Published var today: UsageReport?
    /// App or site picked in the sidebar: the timeline highlights only its activity.
    @Published var focus: UsageKey?
    @Published var helper: HelperStatus?
    @Published var helperError: String?
    @Published var alert: AppAlert?
    /// Bumped whenever the database changes (here or in another process) so screens reload.
    @Published var dataVersion = 0
    @Published var settings = TokieSettings()

    private(set) var db: DatabaseManager!
    private(set) var store: TokieStore!
    private(set) var loadError: String?
    private var observer: DarwinNotifier.Observer?
    private var helperTimer: Timer?

    init() {
        do {
            db = try DatabaseManager(role: .app)
            store = TokieStore(db)
            _ = try store.currentDeviceId()
            if !db.isReadOnly { try SampleData.seedDefaultExclusionsIfEmpty(store) }
        } catch {
            loadError = error.localizedDescription
            return
        }
        reload()
        observer = DarwinNotifier.Observer([.dataChanged, .rulesChanged, .settingsChanged, .trackingStateChanged]) { [weak self] name in
            Task { @MainActor in
                guard let self else { return }
                if name == .trackingStateChanged { self.refreshHelper() } else { self.reload() }
            }
        }
        refreshHelper()
        helperTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshHelper() }
        }
    }

    var isReadOnly: Bool { db?.isReadOnly ?? true }

    // MARK: Loading

    func reload() {
        guard let store else { return }
        settings = store.settings()
        today = try? store.usage(DayRange.day(containing: Date()))
        dataVersion += 1
    }

    func refreshHelper() {
        Task {
            do {
                let s = try await ControlSocketClient(timeout: 2).callAsync("ping", as: HelperStatus.self)
                helper = s
                helperError = nil
            } catch {
                helper = nil
                helperError = error.localizedDescription
            }
        }
    }

    /// Run a write and broadcast it so TokieHelper and other screens refresh.
    @discardableResult
    func write<T>(_ notify: DarwinNotifier.Name = .dataChanged, _ body: (TokieStore) throws -> T) -> T? {
        guard let store else { return nil }
        do {
            let result = try body(store)
            DarwinNotifier.post(notify)
            reload()
            return result
        } catch {
            alert = AppAlert(title: "Couldn’t save", message: error.localizedDescription)
            return nil
        }
    }

    func saveSettings(_ s: TokieSettings) {
        write(.settingsChanged) { try $0.saveSettings(s) }
    }

    // MARK: Helper control

    func helperCall(_ cmd: String, _ args: [String: String] = [:]) {
        Task {
            do {
                _ = try await ControlSocketClient().callAsync(cmd, args, as: Empty.self)
                refreshHelper()
            } catch {
                alert = AppAlert(title: "TokieHelper didn’t respond", message: error.localizedDescription)
            }
        }
    }

    // MARK: URL scheme

    /// tokie://open?view=review · tokie://pause?minutes=30 · tokie://resume
    func handle(url: URL) {
        guard url.scheme == "tokie" else { return }
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let q = Dictionary((comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        NSApp.activate(ignoringOtherApps: true)
        switch url.host ?? "" {
        case "open":
            if let v = q["view"], let s = Screen(rawValue: v) { screen = s }
            if let d = q["date"], let day = TimeFormat.parseISODay(d) { reviewDay = day }
        case "pause":
            helperCall("pause", q["minutes"].map { ["minutes": $0] } ?? [:])
        case "resume":
            helperCall("resume")
        default:
            break
        }
    }

    // MARK: Focus

    /// Sidebar click: show today's timeline with only this app or site highlighted; click again to clear.
    func toggleFocus(_ key: UsageKey) {
        if focus == key && screen == .review {
            focus = nil
        } else {
            focus = key
            reviewDay = Calendar.current.startOfDay(for: Date())
            screen = .review
        }
    }
}
