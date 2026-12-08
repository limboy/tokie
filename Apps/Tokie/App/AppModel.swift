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
    enum SettingsTab: String, CaseIterable, Identifiable {
        case permissions = "Permissions", tracking = "Tracking", reports = "Reports", cli = "CLI", updates = "Updates"
        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .permissions: "hand.raised"
            case .tracking: "clock"
            case .reports: "chart.bar.xaxis"
            case .cli: "terminal"
            case .updates: "arrow.down.circle"
            }
        }
    }

    @Published var settingsTab: SettingsTab = .permissions
    @Published var reviewDay = Calendar.current.startOfDay(for: Date())
    /// App or site picked on the timeline or inspector: the timeline highlights only its activity.
    @Published var focus: UsageKey?
    @Published var helper: HelperStatus?
    @Published var helperError: String?
    /// False until the first ping finishes, so the UI doesn't flash "Not tracking" on launch.
    @Published var helperChecked = false
    @Published var alert: AppAlert?
    /// Bumped whenever the database changes (here or in another process) so screens reload.
    @Published var dataVersion = 0
    @Published var settings = TokieSettings()
    let updater = UpdateController()

    private(set) var db: DatabaseManager!
    private(set) var store: TokieStore!
    private(set) var loadError: String?
    private var observer: DarwinNotifier.Observer?
    private var helperTimer: Timer?
    private var lastHelperCheck = Date.distantPast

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
        // Every 10 s normally; every 2 s while the helper is down, so a (re)starting helper shows up quickly.
        helperTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.helper == nil || Date().timeIntervalSince(self.lastHelperCheck) >= 10 { self.refreshHelper() }
            }
        }
    }

    var isReadOnly: Bool { db?.isReadOnly ?? true }

    // MARK: Navigation

    /// Whether the main window is showing the week that contains today (there's nothing to see after it).
    var isShowingCurrentWeek: Bool {
        Calendar.current.isDate(reviewDay, equalTo: Date(), toGranularity: .weekOfYear)
    }

    func shiftWeek(_ n: Int) {
        guard n < 0 || !isShowingCurrentWeek else { return }
        reviewDay = Calendar.current.date(byAdding: .day, value: n * 7, to: reviewDay) ?? reviewDay
    }

    func showCurrentWeek() { reviewDay = Calendar.current.startOfDay(for: Date()) }

    // MARK: Loading

    func reload() {
        guard let store else { return }
        settings = store.settings()
        store.loadUsageColors()
        dataVersion += 1
    }

    func refreshHelper() {
        lastHelperCheck = Date()
        Task {
            do {
                let s = try await ControlSocketClient(timeout: 2).callAsync("ping", as: HelperStatus.self)
                helper = s
                helperError = nil
            } catch {
                helper = nil
                helperError = error.localizedDescription
            }
            helperChecked = true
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

    /// tokie://open?view=review|settings|reports · tokie://pause?minutes=30 · tokie://resume
    func handle(url: URL, openSettings: () -> Void) {
        guard url.scheme == "tokie" else { return }
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let q = Dictionary((comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        NSApp.activate(ignoringOtherApps: true)
        switch url.host ?? "" {
        case "open":
            if let v = q["view"] {
                if v == "settings" {
                    openSettings()
                } else if v == "reports" {
                    settingsTab = .reports
                    openSettings()
                } else if v == "updates" {
                    settingsTab = .updates
                    openSettings()
                }
            }
            if let d = q["date"], let day = TimeFormat.parseISODay(d) { reviewDay = day }
        case "pause":
            helperCall("pause", q["minutes"].map { ["minutes": $0] } ?? [:])
        case "resume":
            helperCall("resume")
        case "check-for-updates":
            updater.checkForUpdates()
        default:
            break
        }
    }
}
