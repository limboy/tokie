import AppKit
import Foundation
import SwiftUI
import TokieCore

struct AppAlert: Identifiable {
    let id = UUID()
    var title: String
    var message: String
}

/// A rule pre-filled from an activity ("Create rule from this…"), consumed by the Projects screen.
struct RuleDraft: Equatable {
    var projectId: Int64?
    var conditions: [RuleCondition]
}

/// App-wide state: the open database, the project tree, helper health and navigation.
@MainActor
final class AppModel: ObservableObject {
    enum Screen: String, CaseIterable, Identifiable {
        case review, overview, projects, reports, settings
        var id: String { rawValue }
        var title: String {
            switch self {
            case .review: "Review"
            case .overview: "Overview"
            case .projects: "Projects & Rules"
            case .reports: "Reports"
            case .settings: "Settings"
            }
        }
        var icon: String {
            switch self {
            case .review: "list.bullet.indent"
            case .overview: "chart.bar"
            case .projects: "folder"
            case .reports: "doc.text"
            case .settings: "gearshape"
            }
        }
        var shortcut: Int {
            switch self {
            case .review: 1
            case .overview: 2
            case .projects: 3
            case .reports: 4
            case .settings: 5
            }
        }
    }

    enum SettingsTab: String, CaseIterable, Identifiable {
        case permissions = "Permissions", tracking = "Tracking", ai = "AI", cli = "CLI & MCP"
        var id: String { rawValue }
    }

    @Published var screen: Screen = .review
    @Published var settingsTab: SettingsTab = .permissions
    @Published var reviewDay = Calendar.current.startOfDay(for: Date())
    @Published var tree = ProjectTree([])
    @Published var todayByProject: [Int64?: Double] = [:]
    @Published var running: TaskEntry?
    @Published var helper: HelperStatus?
    @Published var helperError: String?
    @Published var alert: AppAlert?
    /// Bumped whenever the database changes (here or in another process) so screens reload.
    @Published var dataVersion = 0
    @Published var ruleDraft: RuleDraft?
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
            if !db.isReadOnly { try SampleData.seedProjectsIfEmpty(store) }
        } catch {
            loadError = error.localizedDescription
            return
        }
        reload()
        observer = DarwinNotifier.Observer([.dataChanged, .rulesChanged, .timerChanged, .settingsChanged, .trackingStateChanged]) { [weak self] name in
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
        tree = (try? store.projectTree()) ?? ProjectTree([])
        running = try? store.runningEntry()
        settings = store.settings()
        if let r = try? ReportQueryService(store: store).report(DayRange.day(containing: Date())) {
            todayByProject = r.byProject
        }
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

    // MARK: Timer

    func startTimer(title: String, projectId: Int64?) {
        let t = title.trimmingCharacters(in: .whitespaces)
        write(.timerChanged) { try $0.startTimer(title: t.isEmpty ? "Untitled" : t, projectId: projectId) }
    }

    func stopTimer() {
        write(.timerChanged) { try $0.stopTimer() }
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

    /// tokie://open?view=review · tokie://start-timer?title=…&project=… · tokie://stop-timer · tokie://pause?minutes=30 · tokie://resume
    func handle(url: URL) {
        guard url.scheme == "tokie" else { return }
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let q = Dictionary((comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        NSApp.activate(ignoringOtherApps: true)
        switch url.host ?? "" {
        case "open":
            if let v = q["view"], let s = Screen(rawValue: v) { screen = s }
            if let d = q["date"], let day = TimeFormat.parseISODay(d) { reviewDay = day }
        case "start-timer":
            let pid = q["project"].flatMap { name in try? store.projectByName(name)?.id }
            startTimer(title: q["title"] ?? "", projectId: pid)
        case "stop-timer":
            stopTimer()
        case "pause":
            helperCall("pause", q["minutes"].map { ["minutes": $0] } ?? [:])
        case "resume":
            helperCall("resume")
        default:
            break
        }
    }

    // MARK: Helpers for views

    func projectName(_ id: Int64?) -> String { id == nil ? "Uncategorized" : tree.displayName(id) }
    func projectColor(_ id: Int64?) -> String { tree.color(id) }

    /// Projects in tree order, for pickers.
    var pickerProjects: [(project: Project, depth: Int)] { tree.flattened(includeArchived: false) }
}
