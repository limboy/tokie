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
    var projectId: Int64?
    var isLocked: Bool
    var isPrivate: Bool
    var source: String

    var duration: Double { endAt - startAt }

    static func merge(_ acts: [Activity]) -> [ActivitySegment] {
        var out: [ActivitySegment] = []
        for a in acts.sorted(by: { $0.startAt < $1.startAt }) {
            if var last = out.last, a.startAt - last.endAt <= 5, last.appName == a.appName, last.title == a.title,
               last.path == a.path, last.projectId == a.projectId, last.isLocked == a.isProjectLocked {
                last.endAt = max(last.endAt, a.endAt)
                last.activityIds.append(a.id)
                out[out.count - 1] = last
            } else {
                out.append(ActivitySegment(activityIds: [a.id], startAt: a.startAt, endAt: a.endAt, appName: a.appName,
                                           bundleId: a.bundleId, title: a.title, path: a.path, domain: a.domain,
                                           projectId: a.projectId, isLocked: a.isProjectLocked, isPrivate: a.isPrivate,
                                           source: a.source))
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
        var snap: Double { self == .m5 ? 60 : 300 }
    }

    enum Selection: Hashable {
        case activity(Int64), entry(Int64), suggested(String), event(String)
    }

    @Published var rangeKind: RangeKind = .day
    @Published var zoom: Zoom = .m30
    @Published var selection: Selection?
    @Published var days: [DayRange] = []
    @Published var activities: [Activity] = []
    @Published var segments: [ActivitySegment] = []
    @Published var entries: [TaskEntry] = []
    @Published var events: [CalendarEventInfo] = []
    @Published var suggestions: [SuggestedBlock] = []
    @Published var report: Report?
    @Published var summaries: [String: AISummary] = [:]
    @Published var projectOverride: [String: Int64?] = [:]
    @Published var showAITitles = true
    @Published var aiBusy = false
    @Published var now = Date()
    @Published var hourRange: ClosedRange<Int> = 8...18

    private var dismissed: Set<String> = []
    private weak var app: AppModel?
    private var ticker: Timer?

    var range: DayRange? {
        guard let f = days.first, let l = days.last else { return nil }
        return DayRange(start: f.start, end: l.end)
    }

    func attach(_ app: AppModel) {
        guard self.app == nil else { return }
        self.app = app
        if let raw = try? app.store.metadata("dismissed_suggestions") {
            dismissed = Set(raw.split(separator: ",").map(String.init))
        }
        ticker = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        now = Date()
        if let app, app.running != nil || days.contains(where: { $0.start <= now && now < $0.end }) {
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
        entries = (try? store.entries(from: range.start, to: range.end)) ?? []
        suggestions = BlockClusterer().cluster(activities: activities, entries: entries, now: now)
            .filter { !dismissed.contains($0.id) }
        report = try? ReportQueryService(store: store).report(range, now: now)
        computeHours()
        if let sel = selection, !exists(sel) { selection = nil }
        if selection == nil { selection = suggestions.first.map { .suggested($0.id) } ?? entries.last.flatMap { $0.id.map(Selection.entry) } }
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
        case .entry(let id): entries.contains { $0.id == id }
        case .suggested(let id): suggestions.contains { $0.id == id }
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
        let spans = activities.map { ($0.startAt, $0.endAt) } + entries.map { ($0.startAt, $0.effectiveEnd(now: now.unix)) }
            + events.map { ($0.startAt, $0.endAt) }
        for (s, e) in spans {
            let s2 = max(s, range.start.unix), e2 = min(e, range.end.unix)
            guard e2 > s2 else { continue }
            if Calendar.current.isDate(Date(unix: s2), inSameDayAs: Date(unix: e2 - 1)) {
                lo = min(lo, hour(s2, up: false)); hi = max(hi, hour(e2, up: true))
            } else { lo = 0; hi = 24 }
        }
        hourRange = max(0, lo)...min(24, max(hi, lo + 1))
    }

    // MARK: Totals

    var trackedSeconds: Double { report?.totalSeconds ?? 0 }
    var loggedSeconds: Double { report?.loggedSeconds ?? 0 }

    // MARK: Suggestions

    func projectId(for b: SuggestedBlock) -> Int64? {
        if let o = projectOverride[b.id] { return o }
        return b.dominantProjectId ?? summaries[b.id]?.suggestedProjectId
    }

    func title(for b: SuggestedBlock) -> String {
        if showAITitles, let s = summaries[b.id] { return s.title }
        return b.defaultTitle
    }

    func accept(_ b: SuggestedBlock) {
        guard let app else { return }
        let pid = projectId(for: b)
        let summary = summaries[b.id]
        let created = app.write { store -> TaskEntry in
            let billable = pid.flatMap { ProductivityCalculator.billableRate($0, app.tree) } != nil
            var e = TaskEntry(deviceId: try store.currentDeviceId(), startAt: b.startAt, endAt: b.endAt,
                              title: summary?.title ?? b.defaultTitle, notes: summary?.notes, projectId: pid,
                              billingStatus: billable ? .unbilled : .nonBillable, source: .suggestedBlock,
                              aiGenerated: summary != nil)
            e = try store.save(e)
            return e
        }
        if let id = created?.id { selection = .entry(id) }
    }

    func acceptAll() {
        for b in suggestions { accept(b) }
    }

    func discard(_ b: SuggestedBlock) {
        dismissed.insert(b.id)
        try? app?.store.setMetadata("dismissed_suggestions", dismissed.sorted().suffix(500).joined(separator: ","))
        suggestions.removeAll { $0.id == b.id }
        selection = suggestions.first.map { .suggested($0.id) }
    }

    /// Summarize suggestions that don't have an AI summary yet.
    func aiFill(only block: SuggestedBlock? = nil) async {
        guard let app else { return }
        let settings = app.settings
        guard AIKeys.isConfigured(settings) else {
            app.alert = AppAlert(title: "Set up AI summaries first",
                                 message: "Add an API key or a local endpoint in Settings › AI. Tokie only sends redacted text for the blocks you summarize.")
            return
        }
        showAITitles = true
        let service = AIKeys.service(settings)
        let targets = block.map { [$0] } ?? suggestions.filter { summaries[$0.id] == nil }
        guard !targets.isEmpty else { return }
        aiBusy = true
        defer { aiBusy = false }
        for b in targets {
            let ctx = PromptRedactor.context(block: b, activities: activities, events: events, tree: app.tree,
                                             strict: settings.aiStrictMode)
            do {
                summaries[b.id] = try await service.summarize(context: ctx)
            } catch {
                app.alert = AppAlert(title: "AI summary failed", message: error.localizedDescription)
                return
            }
        }
    }

    // MARK: Entries

    func saveEntry(_ e: TaskEntry) {
        app?.write { _ = try $0.save(e) }
    }

    func createEntry(start: Double, end: Double) {
        guard let app, end - start >= 60 else { return }
        let created = app.write { store -> TaskEntry in
            try store.save(TaskEntry(deviceId: try store.currentDeviceId(), startAt: start, endAt: end,
                                     title: "New entry", billingStatus: .nonBillable, source: .manualEntry))
        }
        if let id = created?.id { selection = .entry(id) }
    }

    func deleteEntry(_ id: Int64) {
        app?.write { try $0.deleteEntry(id) }
        selection = nil
    }

    func logEvent(_ ev: CalendarEventInfo, projectId: Int64?) {
        guard let app else { return }
        let created = app.write { store -> TaskEntry in
            let billable = projectId.flatMap { ProductivityCalculator.billableRate($0, app.tree) } != nil
            return try store.save(TaskEntry(deviceId: try store.currentDeviceId(), startAt: ev.startAt, endAt: ev.endAt,
                                            title: ev.title, notes: ev.calendarTitle, projectId: projectId,
                                            billingStatus: billable ? .unbilled : .nonBillable, source: .calendar))
        }
        if let id = created?.id { selection = .entry(id) }
    }

    func assign(_ seg: ActivitySegment, to projectId: Int64?) {
        app?.write { try $0.assign(activityIds: seg.activityIds, to: projectId) }
    }

    func unlock(_ seg: ActivitySegment) {
        app?.write { store in
            try store.unlock(activityIds: seg.activityIds)
            _ = try BatchReclassifier.reclassify(store.db)
        }
    }
}
