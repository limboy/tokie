import Foundation
import SwiftUI
import TokieCore
import TokieTracking

/// State behind the menu-bar icon and popover.
@MainActor
final class HelperModel: ObservableObject {
    let store: TokieStore
    let collector: ActivityCollector

    @Published var running: TaskEntry?
    @Published var now = Date()
    @Published var paused = false
    @Published var pausedUntil: Date?
    @Published var currentApp: String?
    @Published var currentTitle: String?
    @Published var currentProjectId: Int64?
    @Published var tree = ProjectTree([])
    @Published var report: Report?
    @Published var suggestionCount = 0
    @Published var recentProjects: [Project] = []

    private var ticker: Timer?
    private var lastFull = Date.distantPast

    init(store: TokieStore, collector: ActivityCollector) {
        self.store = store
        self.collector = collector
        refresh(full: true)
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(full: false) }
        }
    }

    var elapsed: Double { running.map { now.unix - $0.startAt } ?? 0 }

    func refresh(full: Bool) {
        now = Date()
        let snap = collector.snapshot
        paused = snap.paused
        pausedUntil = snap.pausedUntil
        currentApp = snap.app
        currentTitle = snap.title
        currentProjectId = snap.project
        running = try? store.runningEntry()
        guard full || now.timeIntervalSince(lastFull) > 30 else { return }
        lastFull = now
        tree = (try? store.projectTree()) ?? ProjectTree([])
        let day = DayRange.day(containing: now)
        report = try? ReportQueryService(store: store).report(day, now: now)
        if let acts = try? store.activities(from: day.start, to: day.end), let entries = try? store.entries(from: day.start, to: day.end) {
            suggestionCount = BlockClusterer().cluster(activities: acts, entries: entries, now: now).count
        }
        // Recent projects: from the last week's entries, falling back to top-level projects.
        let week = DayRange.days(endingOn: now, count: 7)
        let recentIds = ((try? store.entries(from: week.start, to: week.end)) ?? []).reversed().compactMap(\.projectId)
        var seen = Set<Int64>()
        var recent: [Project] = []
        for id in recentIds where !seen.contains(id) {
            seen.insert(id)
            if let p = tree.byId[id], !p.isArchived { recent.append(p) }
        }
        for p in tree.flattened(includeArchived: false).map(\.project) where recent.count < 4 && !seen.contains(p.id ?? -1) {
            recent.append(p)
            seen.insert(p.id ?? -1)
        }
        recentProjects = Array(recent.prefix(4))
    }

    func startTimer(title: String, projectId: Int64?) {
        _ = try? store.startTimer(title: title, projectId: projectId)
        DarwinNotifier.post(.timerChanged)
        refresh(full: true)
    }

    func stopTimer() {
        _ = try? store.stopTimer()
        DarwinNotifier.post(.timerChanged)
        refresh(full: true)
    }
}
