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
    @Published var usage: UsageReport?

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
        guard full || now.timeIntervalSince(lastFull) > 30 else { return }
        lastFull = now
        store.loadUsageColors()
        let report = try? store.usage(DayRange.day(containing: now))
        if let report { store.assignUsageColors((report.apps + report.sites).map(\.key.label)) }
        usage = report
    }
}
