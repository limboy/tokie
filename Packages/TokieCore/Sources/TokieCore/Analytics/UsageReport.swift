import Foundation

/// What a slice of activity counts toward: the website for a browser tab, otherwise the app.
public enum UsageKey: Hashable, Sendable {
    case app(String)
    case site(String)

    public init(_ a: Activity) {
        if let d = a.domain, !d.isEmpty, !a.isPrivate { self = .site(d) } else { self = .app(a.appName) }
    }

    public var label: String {
        switch self {
        case .app(let n), .site(let n): n
        }
    }

    public var isSite: Bool {
        if case .site = self { return true }
        return false
    }

    public func matches(_ a: Activity) -> Bool {
        switch self {
        case .app(let n): a.appName == n
        case .site(let d): !a.isPrivate && a.domain == d
        }
    }

    /// Stable color for this app or site.
    public var colorHex: String { UsagePalette.hex(for: label) }
}

public enum UsagePalette {
    static let colors = ["#4C6EF5", "#F08C00", "#7048E8", "#2F9E44", "#E64980", "#1098AD",
                         "#D9480F", "#5C7CFA", "#AE3EC9", "#0CA678", "#E8590C", "#3B5BDB"]

    /// FNV-1a, so the same name gets the same color in every process and on every launch.
    public static func hex(for s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.lowercased().utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return colors[Int(h % UInt64(colors.count))]
    }
}

/// Time spent in one app or on one site.
public struct UsageStat: Sendable, Hashable, Identifiable {
    public struct Detail: Sendable, Hashable {
        public var title: String
        public var seconds: Double
    }

    public var key: UsageKey
    public var seconds: Double
    /// For a site, the browsers it was open in; for an app, the app itself.
    public var apps: [String]
    /// Window titles or page titles, longest first.
    public var details: [Detail]

    public var id: UsageKey { key }
}

/// Totals for a date range, grouped by app and website. Every surface (timeline, sidebar, Overview,
/// Reports, menu bar, CLI and MCP) uses this one implementation so the numbers always agree.
public struct UsageReport: Sendable {
    public var range: DayRange
    /// Union of non-idle activity, so overlapping rows never count twice.
    public var trackedSeconds: Double
    /// Apps and sites together (a browser tab counts toward its site), longest first.
    public var items: [UsageStat]
    /// Whole apps (a browser counts as one app), longest first.
    public var apps: [UsageStat]
    /// Websites only, longest first.
    public var sites: [UsageStat]
    /// Websites visited in each app (keyed by app name), longest first.
    public var sitesByApp: [String: [UsageStat]]
    public var byDay: [(day: Date, seconds: Double)]

    public static func compute(range: DayRange, activities: [Activity], detailLimit: Int = 8) -> UsageReport {
        let window = Interval(range.start.unix, range.end.unix)
        let live = activities.filter { !$0.isIdle }
        let intervals = live.compactMap { Interval($0.startAt, $0.endAt).clipped(to: window) }

        struct Acc { var seconds = 0.0; var apps: [String: Double] = [:]; var details: [String: Double] = [:] }
        var items: [UsageKey: Acc] = [:]
        var apps: [UsageKey: Acc] = [:]
        var appSites: [String: [UsageKey: Acc]] = [:]
        for a in live {
            guard let iv = Interval(a.startAt, a.endAt).clipped(to: window) else { continue }
            let secs = iv.length
            let detail = a.isPrivate ? PrivacyConstants.privateTitle : (a.title ?? a.path ?? "")
            func add(_ m: inout [UsageKey: Acc], _ key: UsageKey) {
                m[key, default: Acc()].seconds += secs
                m[key, default: Acc()].apps[a.appName, default: 0] += secs
                if !detail.isEmpty { m[key, default: Acc()].details[detail, default: 0] += secs }
            }
            add(&items, UsageKey(a))
            add(&apps, .app(a.appName))
            if !a.isPrivate, let d = a.domain, !d.isEmpty {
                add(&appSites[a.appName, default: [:]], .site(d))
            }
        }

        func stats(_ m: [UsageKey: Acc]) -> [UsageStat] {
            m.map { key, acc in
                UsageStat(key: key, seconds: acc.seconds,
                          apps: acc.apps.sorted { $0.value > $1.value }.map(\.key),
                          details: acc.details.sorted { $0.value > $1.value }.prefix(detailLimit)
                              .map { UsageStat.Detail(title: $0.key, seconds: $0.value) })
            }
            .sorted { ($0.seconds, $1.key.label) > ($1.seconds, $0.key.label) }
        }

        let itemStats = stats(items)
        let byDay = range.days.map { d -> (Date, Double) in
            let dw = Interval(d.start.unix, d.end.unix)
            return (d.start, Intervals.total(intervals.compactMap { $0.clipped(to: dw) }))
        }
        return UsageReport(range: range, trackedSeconds: Intervals.total(intervals), items: itemStats,
                           apps: stats(apps), sites: itemStats.filter(\.key.isSite),
                           sitesByApp: appSites.mapValues(stats), byDay: byDay)
    }
}

public extension TokieStore {
    func usage(_ range: DayRange) throws -> UsageReport {
        UsageReport.compute(range: range, activities: try activities(from: range.start, to: range.end))
    }
}
