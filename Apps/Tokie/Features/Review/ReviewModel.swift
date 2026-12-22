import Foundation
import SwiftUI
import TokieCore

@MainActor
final class ReviewModel: ObservableObject {
    enum Selection: Hashable {
        case day(Date)
        case hour(Date, Int)
    }

    @Published var selection: Selection?
    @Published var days: [DayRange] = []
    @Published var hourlyDays: [HourlyDayUsage] = []
    @Published var activities: [Activity] = []
    @Published var usage: UsageReport?
    @Published var now = Date()
    /// The scope `days` was loaded for, so views never pair month data with week layout mid-switch.
    @Published private(set) var scope: AppModel.ReviewScope = .week
    /// Text typed in the inspector's search field; while set, results replace the inspector's other pages.
    @Published var query = ""
    /// Whether summaries list apps or websites.
    @Published var listsSites = false
    /// Time tracked over the matching part of the week or month before; nil when there was none.
    @Published private(set) var previousSeconds: Double?
    private(set) var weekRank: [UsageKey: Int] = [:]

    private weak var app: AppModel?
    private var ticker: Timer?

    var range: DayRange? {
        guard let f = days.first, let l = days.last else { return nil }
        return DayRange(start: f.start, end: l.end)
    }

    var trackedSeconds: Double { usage?.trackedSeconds ?? 0 }

    /// Days in the visible week or month with any tracked time (for the daily average).
    var activeDays: Int { hourlyDays.filter { $0.totalSeconds > 0 }.count }

    /// The visible day with the most tracked time.
    var busiestDay: HourlyDayUsage? { hourlyDays.filter { $0.totalSeconds > 0 }.max { $0.totalSeconds < $1.totalSeconds } }

    /// The clock hour with the most tracked time over the visible week or month.
    var peakHour: (hour: Int, seconds: Double)? {
        var totals = Array(repeating: 0.0, count: 24)
        for d in hourlyDays { for h in d.hours { totals[h.hour] += h.totalSeconds } }
        guard let top = totals.indices.max(by: { totals[$0] < totals[$1] }), totals[top] > 0 else { return nil }
        return (top, totals[top])
    }

    /// The time on the clock as a fraction of the 24 hours the charts draw.
    var nowHour: Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: now)
        return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
    }

    func bundleId(for key: UsageKey) -> String? { key.isSite ? nil : usage?.bundleIds[key.label] }

    /// When activity first started and last ended on a day.
    func activeSpan(on dayStart: Date) -> (from: Date, to: Date)? {
        guard let day = days.first(where: { $0.start == dayStart }) else { return nil }
        let acts = activities.filter { !$0.isIdle && $0.endAt > day.start.unix && $0.startAt < day.end.unix }
        guard let from = acts.map(\.startAt).min(), let to = acts.map(\.endAt).max() else { return nil }
        return (Date(unix: max(from, day.start.unix)), Date(unix: min(to, day.end.unix)))
    }

    func search() -> ActivitySearch? {
        guard let range, let usage else { return nil }
        return ActivitySearch.run(query, range: range, activities: activities, report: usage)
    }

    /// Time in one app or site over the visible week or month.
    func stat(for key: UsageKey) -> UsageStat? {
        switch key {
        case .app: usage?.apps.first { $0.key == key }
        case .site: usage?.sites.first { $0.key == key }
        }
    }

    func dayReport(for dayStart: Date) -> UsageReport? {
        guard let day = days.first(where: { $0.start == dayStart }) else { return nil }
        return UsageReport.compute(range: day, activities: activities)
    }

    func hourReport(dayStart: Date, hour: Int) -> UsageReport? {
        guard let dayUsage = hourlyDays.first(where: { $0.day.start == dayStart }),
              let bucket = dayUsage.hours.first(where: { $0.hour == hour })
        else { return nil }
        let hr = DayRange(start: Date(unix: bucket.startAt), end: Date(unix: max(bucket.endAt, bucket.startAt + 1)))
        return UsageReport.compute(range: hr, activities: activities)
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

    /// Move the selected day or hour with the arrow keys. False when nothing is selected.
    func moveSelection(_ key: NavigationKey) -> Bool {
        let dx = key == .left ? -1 : key == .right ? 1 : 0
        let dy = key == .up ? -1 : key == .down ? 1 : 0
        switch selection {
        case nil:
            return false
        case .day(let d):
            guard let i = days.firstIndex(where: { $0.start == d }) else { return false }
            if scope == .week, dx != 0 {
                // Step into the day's hours, from whichever end the arrow points away from.
                let active = hourlyDays[i].hours.filter { $0.totalSeconds > 0 }
                if let h = dx > 0 ? active.first : active.last { selection = .hour(d, h.hour) }
            } else {
                let j = i + dy * (scope == .month ? 7 : 1) + dx
                if days.indices.contains(j), days[j].start <= now { selection = .day(days[j].start) }
            }
        case .hour(let d, let h):
            guard let i = days.firstIndex(where: { $0.start == d }) else { return false }
            let slot = (i + dy) * 24 + h + dx
            let j = slot / 24
            if slot >= 0, hourlyDays.indices.contains(j), hourlyDays[j].hours[slot % 24].startAt <= now.unix {
                selection = .hour(days[j].start, slot % 24)
            }
        }
        return true
    }

    func load() {
        guard let app else { return }
        scope = app.reviewScope
        days = switch scope {
        case .week: DayRange.week(containing: app.reviewDay).days
        case .month: DayRange.month(containing: app.reviewDay).days
        }
        reloadLocal(app)
    }

    /// Per-app (browsers rolled up) seconds for one day, busiest first; `focus` splits it into that app or site and the rest.
    func daySlices(_ dayUsage: HourlyDayUsage) -> [(key: UsageKey, seconds: Double)] {
        var byKey: [UsageKey: Double] = [:]
        for h in dayUsage.hours { for s in h.slices { byKey[.app(s.appName), default: 0] += s.seconds } }
        return byKey.map { ($0.key, $0.value) }.sorted { a, b in
            if a.seconds != b.seconds { return a.seconds > b.seconds }
            return a.key.label < b.key.label
        }
    }

    /// Seconds one app or site got on one day.
    func seconds(of key: UsageKey, in dayUsage: HourlyDayUsage) -> Double {
        dayUsage.hours.reduce(0) { acc, h in acc + h.slices.filter { $0.matches(key) }.reduce(0) { $0 + $1.seconds } }
    }

    /// Reload everything that lives in the database.
    func reloadLocal(_ app: AppModel) {
        guard let range, let store = app.store else { return }
        now = Date()
        activities = (try? store.activities(from: range.start, to: range.end)) ?? []
        let report = UsageReport.compute(range: range, activities: activities)
        // Busiest apps first, so the ones you see most get their own colors.
        store.assignUsageColors((report.apps + report.sites).map(\.key.label))
        usage = report
        weekRank = Dictionary(uniqueKeysWithValues: (usage?.apps ?? []).enumerated().map { ($1.key, $0) })
        hourlyDays = HourlyDayUsage.compute(days: days, activities: activities)
        let earlier = range.previous(by: scope.granularity, now: now)
            .flatMap { try? store.usage($0) }?.trackedSeconds ?? 0
        previousSeconds = earlier > 0 ? earlier : nil
        if let sel = selection, !exists(sel) { selection = nil }
    }

    private func exists(_ s: Selection) -> Bool {
        switch s {
        case .day(let d): days.contains { $0.start == d }
        case .hour(let d, let h): scope == .week && days.contains { $0.start == d } && (0..<24).contains(h)
        }
    }
}
