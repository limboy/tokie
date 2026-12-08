import Foundation
import SwiftUI
import TokieCore

/// Consecutive activity rows with the same context, merged for display on the Mac activity track.
struct ActivitySegment: Identifiable, Hashable {
    var id: Int64 { activityIds[0] }
    var activityIds: [Int64]
    var startAt: Double
    var endAt: Double
    var appName: String
    var bundleId: String?
    var title: String?
    var path: String?
    var domain: String?
    var isPrivate: Bool
    var source: String
    var key: UsageKey

    var duration: Double { endAt - startAt }

    func matches(_ focus: UsageKey) -> Bool {
        switch focus {
        case .app(let n): appName == n
        case .site(let d): !isPrivate && domain == d
        }
    }

    static func merge(_ acts: [Activity]) -> [ActivitySegment] {
        var out: [ActivitySegment] = []
        for a in acts.sorted(by: { $0.startAt < $1.startAt }) where !a.isIdle {
            if var last = out.last, a.startAt - last.endAt <= 5, last.appName == a.appName, last.title == a.title,
               last.path == a.path, last.isPrivate == a.isPrivate {
                last.endAt = max(last.endAt, a.endAt)
                last.activityIds.append(a.id)
                out[out.count - 1] = last
            } else {
                out.append(ActivitySegment(activityIds: [a.id], startAt: a.startAt, endAt: a.endAt, appName: a.appName,
                                           bundleId: a.bundleId, title: a.title, path: a.path, domain: a.domain,
                                           isPrivate: a.isPrivate, source: a.source, key: UsageKey(a)))
            }
        }
        return out
    }
}

@MainActor
final class ReviewModel: ObservableObject {
    enum RangeKind: String, CaseIterable, Identifiable {
        case day = "Day", three = "3 Days", week = "Week"
        var id: String { rawValue }
        var days: Int { switch self { case .day: 1; case .three: 3; case .week: 7 } }
    }

    enum Zoom: String, CaseIterable, Identifiable {
        case m5 = "5m", m15 = "15m", m30 = "30m", h1 = "1h"
        var id: String { rawValue }
        /// Points per minute (from the prototype).
        var ppm: CGFloat { switch self { case .m5: 2.4; case .m15: 1.6; case .m30: 1.15; case .h1: 0.8 } }
    }

    enum Selection: Hashable {
        case activity(Int64), event(String)
    }

    @Published var rangeKind: RangeKind = .day
    @Published var zoom: Zoom = .m30
    @Published var selection: Selection?
    @Published var days: [DayRange] = []
    @Published var activities: [Activity] = []
    @Published var segments: [ActivitySegment] = []
    @Published var events: [CalendarEventInfo] = []
    @Published var usage: UsageReport?
    @Published var now = Date()
    @Published var hourRange: ClosedRange<Int> = 8...18

    private weak var app: AppModel?
    private var ticker: Timer?

    var range: DayRange? {
        guard let f = days.first, let l = days.last else { return nil }
        return DayRange(start: f.start, end: l.end)
    }

    var trackedSeconds: Double { usage?.trackedSeconds ?? 0 }

    /// Time in one app or site over the visible range.
    func stat(for key: UsageKey) -> UsageStat? {
        switch key {
        case .app: usage?.apps.first { $0.key == key }
        case .site: usage?.sites.first { $0.key == key }
        }
    }

    func attach(_ app: AppModel) {
        guard self.app == nil else { return }
        self.app = app
        ticker = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        now = Date()
        if let app, days.contains(where: { $0.start <= now && now < $0.end }) {
            reloadLocal(app)
        }
    }

    func load() async {
        guard let app else { return }
        let last = app.reviewDay
        let first = Calendar.current.date(byAdding: .day, value: -(rangeKind.days - 1), to: last) ?? last
        days = DayRange(start: Calendar.current.startOfDay(for: first),
                        end: DayRange.day(containing: last).end).days
        reloadLocal(app)
        await loadEvents()
    }

    /// Reload everything that lives in the database.
    func reloadLocal(_ app: AppModel) {
        guard let range, let store = app.store else { return }
        now = Date()
        activities = (try? store.activities(from: range.start, to: range.end)) ?? []
        segments = ActivitySegment.merge(activities)
        usage = UsageReport.compute(range: range, activities: activities)
        computeHours()
        if let sel = selection, !exists(sel) { selection = nil }
    }

    func loadEvents() async {
        guard let range else { return }
        let args = ["from": String(range.start.unix), "to": String(range.end.unix)]
        let evs = (try? await ControlSocketClient(timeout: 3).callAsync("calendar_events", args, as: [CalendarEventInfo].self)) ?? []
        events = evs.filter { !$0.isAllDay }
        computeHours()
    }

    private func exists(_ s: Selection) -> Bool {
        switch s {
        case .activity(let id): segments.contains { $0.id == id }
        case .event(let id): events.contains { $0.id == id }
        }
    }

    /// Visible hours: 8:00–18:00 widened to fit the data.
    private func computeHours() {
        guard let range else { return }
        var lo = 8, hi = 18
        func hour(_ t: Double, up: Bool) -> Int {
            let day = Calendar.current.startOfDay(for: Date(unix: t))
            let h = (t - day.unix) / 3600
            return up ? Int(h.rounded(.up)) : Int(h.rounded(.down))
        }
        let spans = activities.map { ($0.startAt, $0.endAt) } + events.map { ($0.startAt, $0.endAt) }
        for (s, e) in spans {
            let s2 = max(s, range.start.unix), e2 = min(e, range.end.unix)
            guard e2 > s2 else { continue }
            if Calendar.current.isDate(Date(unix: s2), inSameDayAs: Date(unix: e2 - 1)) {
                lo = min(lo, hour(s2, up: false)); hi = max(hi, hour(e2, up: true))
            } else { lo = 0; hi = 24 }
        }
        hourRange = max(0, lo)...min(24, max(hi, lo + 1))
    }
}
