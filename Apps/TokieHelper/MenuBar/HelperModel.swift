import Foundation
import SwiftUI
import TokieCore
import TokieTracking

/// State behind the menu-bar icon and popover.
@MainActor
final class HelperModel: ObservableObject {
    let store: TokieStore
    let collector: ActivityCollector

    @Published var now = Date()
    @Published var paused = false
    @Published var pausedUntil: Date?
    @Published var currentApp: String?
    @Published var currentTitle: String?
    @Published var currentProjectId: Int64?
    @Published var tree = ProjectTree([])
    @Published var report: Report?
    @Published var suggestionCount = 0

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

    func refresh(full: Bool) {
        now = Date()
        let snap = collector.snapshot
        paused = snap.paused
        pausedUntil = snap.pausedUntil
        currentApp = snap.app
        currentTitle = snap.title
        currentProjectId = snap.project
        guard full || now.timeIntervalSince(lastFull) > 30 else { return }
        lastFull = now
        tree = (try? store.projectTree()) ?? ProjectTree([])
        let day = DayRange.day(containing: now)
        report = try? ReportQueryService(store: store).report(day, now: now)
        if let acts = try? store.activities(from: day.start, to: day.end), let entries = try? store.entries(from: day.start, to: day.end) {
            suggestionCount = BlockClusterer().cluster(activities: acts, entries: entries, now: now).count
        }
    }
}
