import Foundation

/// A slice of time attributed to one project, with where it came from.
public struct AttributedSegment: Sendable, Hashable {
    public enum Origin: Sendable, Hashable { case entry(Int64), activity(Int64) }
    public var interval: Interval
    public var projectId: Int64?
    public var origin: Origin
}

/// Aggregated numbers for a date range. Every surface (timeline, Overview, Reports, CLI, MCP) uses
/// this one implementation so totals always agree (§4.5).
public struct Report: Sendable {
    public struct AppStat: Sendable, Hashable { public var name: String; public var seconds: Double; public var projectId: Int64? }
    public struct DomainStat: Sendable, Hashable { public var domain: String; public var seconds: Double; public var projectId: Int64? }

    public var range: DayRange
    /// Union of non-idle activity.
    public var trackedSeconds: Double
    /// Sum of time entries (running timers count up to now), clipped to the range.
    public var loggedSeconds: Double
    /// tracked ∪ logged.
    public var totalSeconds: Double
    /// Project attribution: entries win where they overlap activity.
    public var byProject: [Int64?: Double]
    public var byDay: [(day: Date, byProject: [Int64?: Double])]
    public var topApps: [AppStat]
    public var topDomains: [DomainStat]
    public var productivityScore: Int?
    public var uncategorizedFraction: Double
    public var billableAmount: Double
    public var segments: [AttributedSegment]
}

public struct ReportQueryService: Sendable {
    public let store: TokieStore

    public init(store: TokieStore) { self.store = store }

    public func report(_ range: DayRange, now: Date = Date()) throws -> Report {
        let acts = try store.activities(from: range.start, to: range.end)
        let entries = try store.entries(from: range.start, to: range.end)
        let tree = try store.projectTree()
        let settings = store.settings()
        return Self.compute(range: range, activities: acts, entries: entries, tree: tree,
                            neutralUncategorized: settings.countUncategorizedAsNeutral, now: now)
    }

    /// Splits `[range]` into attributed segments with no second counted twice.
    public static func attribute(range: DayRange, activities: [Activity], entries: [TaskEntry], now: Date = Date()) -> [AttributedSegment] {
        let window = Interval(range.start.unix, range.end.unix)
        var segs: [AttributedSegment] = []
        // Entries, earliest first; later overlapping entries only get the uncovered remainder.
        var entryCover: [Interval] = []
        for e in entries.sorted(by: { $0.startAt < $1.startAt }) {
            guard let iv = Interval(e.startAt, e.effectiveEnd(now: now.unix)).clipped(to: window) else { continue }
            for piece in Intervals.subtract(iv, Intervals.union(entryCover)) {
                segs.append(AttributedSegment(interval: piece, projectId: e.projectId, origin: .entry(e.id ?? 0)))
            }
            entryCover.append(iv)
        }
        let cover = Intervals.union(entryCover)
        var actCover: [Interval] = []
        for a in activities.sorted(by: { $0.startAt < $1.startAt }) where !a.isIdle {
            guard let iv = Interval(a.startAt, a.endAt).clipped(to: window) else { continue }
            let free = Intervals.union(cover + actCover)
            for piece in Intervals.subtract(iv, free) {
                segs.append(AttributedSegment(interval: piece, projectId: a.projectId, origin: .activity(a.id)))
            }
            actCover.append(iv)
        }
        return segs.sorted { $0.interval.start < $1.interval.start }
    }

    public static func compute(range: DayRange, activities: [Activity], entries: [TaskEntry], tree: ProjectTree,
                               neutralUncategorized: Bool = false, now: Date = Date()) -> Report {
        let window = Interval(range.start.unix, range.end.unix)
        let segs = attribute(range: range, activities: activities, entries: entries, now: now)

        let actIntervals = activities.filter { !$0.isIdle }.compactMap { Interval($0.startAt, $0.endAt).clipped(to: window) }
        let entryIntervals = entries.compactMap { Interval($0.startAt, $0.effectiveEnd(now: now.unix)).clipped(to: window) }
        let tracked = Intervals.total(actIntervals)
        let logged = entryIntervals.reduce(0) { $0 + $1.length }
        let total = segs.reduce(0) { $0 + $1.interval.length }

        var byProject: [Int64?: Double] = [:]
        for s in segs { byProject[s.projectId, default: 0] += s.interval.length }

        var byDay: [(Date, [Int64?: Double])] = []
        for d in range.days {
            let dw = Interval(d.start.unix, d.end.unix)
            var m: [Int64?: Double] = [:]
            for s in segs { if let c = s.interval.clipped(to: dw) { m[s.projectId, default: 0] += c.length } }
            byDay.append((d.start, m))
        }

        // Top apps / domains from raw activity (clipped), labelled with their most common project.
        var appSecs: [String: Double] = [:], appProj: [String: [Int64?: Double]] = [:]
        var domSecs: [String: Double] = [:], domProj: [String: [Int64?: Double]] = [:]
        for a in activities where !a.isIdle {
            guard let iv = Interval(a.startAt, a.endAt).clipped(to: window) else { continue }
            appSecs[a.appName, default: 0] += iv.length
            appProj[a.appName, default: [:]][a.projectId, default: 0] += iv.length
            let dom = a.isPrivate ? PrivacyConstants.privateTitle : a.domain
            if let dom {
                domSecs[dom, default: 0] += iv.length
                domProj[dom, default: [:]][a.projectId, default: 0] += iv.length
            }
        }
        func dominant(_ m: [Int64?: Double]?) -> Int64? { m?.max { $0.value < $1.value }?.key ?? nil }
        let topApps = appSecs.sorted { $0.value > $1.value }.prefix(8).map { Report.AppStat(name: $0.key, seconds: $0.value, projectId: dominant(appProj[$0.key])) }
        let topDomains = domSecs.sorted { $0.value > $1.value }.prefix(8).map { Report.DomainStat(domain: $0.key, seconds: $0.value, projectId: dominant(domProj[$0.key])) }

        let score = ProductivityCalculator.score(byProject: byProject, tree: tree, neutralUncategorized: neutralUncategorized)
        let uncat = total > 0 ? (byProject[nil] ?? 0) / total : 0

        var billable = 0.0
        for (pid, secs) in byProject {
            guard let pid, let rate = ProductivityCalculator.billableRate(pid, tree) else { continue }
            billable += secs / 3600 * rate
        }

        return Report(range: range, trackedSeconds: tracked, loggedSeconds: logged, totalSeconds: total,
                      byProject: byProject, byDay: byDay, topApps: Array(topApps), topDomains: Array(topDomains),
                      productivityScore: score, uncategorizedFraction: uncat, billableAmount: billable, segments: segs)
    }
}

public enum ProductivityCalculator {
    /// Σ(duration × rating) / Σ(duration), 0–100. Uncategorized time is excluded unless counted as neutral (0.5).
    public static func score(byProject: [Int64?: Double], tree: ProjectTree, neutralUncategorized: Bool) -> Int? {
        var num = 0.0, den = 0.0
        for (pid, secs) in byProject {
            if let pid {
                let rating = tree.byId[pid]?.productivityScore ?? 0.5
                num += secs * rating; den += secs
            } else if neutralUncategorized {
                num += secs * 0.5; den += secs
            }
        }
        guard den > 0 else { return nil }
        return Int((num / den * 100).rounded())
    }

    /// Hourly rate for a billable project, inherited from its parent when unset.
    public static func billableRate(_ id: Int64, _ tree: ProjectTree) -> Double? {
        guard let p = tree.byId[id], p.isBillable else { return nil }
        if let r = p.hourlyRate { return r }
        if let parent = p.parentId { return tree.byId[parent]?.hourlyRate }
        return nil
    }
}
