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
        case permissions = "Permissions", tracking = "Tracking", privacy = "Privacy", reports = "Reports", cli = "CLI", updates = "Updates"
        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .permissions: "hand.raised"
            case .tracking: "clock"
            case .privacy: "eye.slash"
            case .reports: "chart.bar.xaxis"
            case .cli: "terminal"
            case .updates: "arrow.down.circle"
            }
        }
    }

    /// How much of the calendar the main window shows at once.
    enum ReviewScope: String, CaseIterable, Identifiable {
        case week = "Week", month = "Month"
        var id: String { rawValue }
        /// "week" / "month", for labels like "Previous week".
        var noun: String { rawValue.lowercased() }
        var granularity: Calendar.Component { self == .week ? .weekOfYear : .month }
    }

    @Published var settingsTab: SettingsTab = .permissions
    /// Whether the main window is on screen; decides if SwiftUI may route tokie:// URLs to it.
    @Published var isMainWindowOpen = false
    @Published var reviewScope: ReviewScope =
        ReviewScope(rawValue: UserDefaults.standard.string(forKey: "reviewScope") ?? "") ?? .week {
        didSet { UserDefaults.standard.set(reviewScope.rawValue, forKey: "reviewScope") }
    }
    @Published var reviewDay = Calendar.current.startOfDay(for: Date())
    /// App or site picked on the timeline or inspector: the timeline highlights only its activity.
    @Published var focus: UsageKey?
    @Published var helper: HelperStatus?
    @Published var helperError: String?
    /// False until the first ping finishes, so the UI doesn't flash "Not tracking" on launch.
    @Published var helperChecked = false
    @Published var alert: AppAlert?
    /// Accessibility as TokieHelper sees it; nil until it has answered.
    @Published var accessibility: PermissionState?
    /// Bumped by Find (⌘F) to move the keyboard to the search field.
    @Published var searchRequests = 0
    /// App or website the user asked never to record, waiting for confirmation.
    @Published var pendingExclusion: UsageKey?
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

    /// Whether the main window is showing the week or month that contains today (there's nothing to see after it).
    var isShowingCurrentPeriod: Bool {
        Calendar.current.isDate(reviewDay, equalTo: Date(), toGranularity: reviewScope.granularity)
    }

    /// Step back or forward by whole weeks or months, never past the current one.
    func shiftPeriod(_ n: Int) {
        guard n < 0 || !isShowingCurrentPeriod else { return }
        let cal = Calendar.current
        let next = switch reviewScope {
        case .week: cal.date(byAdding: .day, value: n * 7, to: reviewDay)
        case .month: cal.date(byAdding: .month, value: n, to: DayRange.month(containing: reviewDay).start)
        }
        reviewDay = next.map { min(cal.startOfDay(for: $0), cal.startOfDay(for: Date())) } ?? reviewDay
    }

    func showCurrentPeriod() { reviewDay = Calendar.current.startOfDay(for: Date()) }

    /// Show the week or month around `day`; days still to come show the current one.
    func showDay(_ day: Date) {
        let cal = Calendar.current
        reviewDay = min(cal.startOfDay(for: day), cal.startOfDay(for: Date()))
    }

    /// Switch between Week and Month, keeping the same stretch of time in view.
    func setScope(_ scope: ReviewScope) {
        guard scope != reviewScope else { return }
        reviewScope = scope
    }

    /// Open the week containing `day` (e.g. from a day picked in Month view).
    func showWeek(containing day: Date) {
        reviewDay = Calendar.current.startOfDay(for: day)
        reviewScope = .week
    }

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
                if accessibility == nil { refreshPermissions() }
            } catch {
                helper = nil
                helperError = error.localizedDescription
            }
            helperChecked = true
        }
    }

    /// Ask TokieHelper which permissions it has; the app's own answer would be about the wrong process.
    func refreshPermissions() {
        Task {
            guard let s = try? await ControlSocketClient(timeout: 4).callAsync("permission_status", as: PermissionStatus.self) else { return }
            accessibility = s.accessibility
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

    // MARK: Exclusions

    /// Stop recording whatever `rule` matches and, if asked, remove what was already recorded.
    func addExclusion(_ rule: Rule, deleteHistory: Bool = false) {
        guard let saved = write(.rulesChanged, { try $0.addExclusion(rule) }) else { return }
        if deleteHistory { applyToHistory(saved) }
    }

    /// Delete (or strip the titles of) everything already recorded that `rule` matches.
    func applyToHistory(_ rule: Rule) {
        Task {
            // Let the helper drop the window in front first, so it can't write it back.
            _ = try? await ControlSocketClient().callAsync("reload_rules", as: Empty.self)
            guard write(.dataChanged, { try BatchReclassifier.applyExclusionToHistory(rule, $0.db) }) != nil else { return }
            // Then purge the titles and addresses only those rows used.
            _ = try? await ControlSocketClient().callAsync("dictionary_gc", as: [String: String].self)
        }
    }

    func exclude(_ key: UsageKey, deleteHistory: Bool) {
        guard let rule = Rule.exclusion(key.isSite ? .site : .app, key.label) else { return }
        if focus == key { focus = nil }
        addExclusion(rule, deleteHistory: deleteHistory)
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

    /// tokie://open?view=week|month|settings|reports · tokie://pause?minutes=30 · tokie://resume
    func handle(url: URL, openSettings: () -> Void) {
        guard url.scheme == "tokie" else { return }
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let q = Dictionary((comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        NSApp.activate(ignoringOtherApps: true)
        switch url.host ?? "" {
        case "open":
            if let v = q["view"] {
                if v == "week" || v == "review" {
                    reviewScope = .week
                } else if v == "month" {
                    reviewScope = .month
                } else if v == "settings" {
                    openSettings()
                } else if v == "reports" {
                    settingsTab = .reports
                    openSettings()
                } else if v == "privacy" {
                    settingsTab = .privacy
                    openSettings()
                } else if v == "updates" {
                    settingsTab = .updates
                    openSettings()
                }
            }
            if let d = q["date"], let day = TimeFormat.parseISODay(d) { showDay(day) }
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
