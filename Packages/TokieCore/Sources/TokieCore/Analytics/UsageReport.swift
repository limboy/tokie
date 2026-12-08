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

public struct HourlySlice: Sendable, Hashable {
    public var key: UsageKey
    public var appName: String
    public var seconds: Double

    public init(key: UsageKey, appName: String, seconds: Double) {
        self.key = key; self.appName = appName; self.seconds = seconds
    }

    public func matches(_ focus: UsageKey) -> Bool {
        switch focus {
        case .app(let n): appName == n
        case .site(let d): key == .site(d)
        }
    }
}

public struct HourBucket: Sendable, Hashable, Identifiable {
    public var hour: Int
    public var startAt: Double
    public var endAt: Double
    public var totalSeconds: Double
    /// Non-idle slices clipped to this hour, scaled if needed so their sum equals `totalSeconds` (<= 3600).
    public var slices: [HourlySlice]
    public var id: Int { hour }

    public init(hour: Int, startAt: Double, endAt: Double, totalSeconds: Double, slices: [HourlySlice]) {
        self.hour = hour; self.startAt = startAt; self.endAt = endAt; self.totalSeconds = totalSeconds; self.slices = slices
    }
}

public struct HourlyDayUsage: Sendable, Hashable, Identifiable {
    public var day: DayRange
    public var totalSeconds: Double
    /// Always 24 buckets (`hour` 0...23).
    public var hours: [HourBucket]
    public var id: Date { day.start }

    public init(day: DayRange, totalSeconds: Double, hours: [HourBucket]) {
        self.day = day; self.totalSeconds = totalSeconds; self.hours = hours
    }

    public static func compute(days: [DayRange], activities: [Activity]) -> [HourlyDayUsage] {
        let live = activities.filter { !$0.isIdle }
        return days.map { day in
            let dayWindow = Interval(day.start.unix, day.end.unix)
            let dayActs = live.filter { $0.endAt > dayWindow.start && $0.startAt < dayWindow.end }
            let dayTotal = Intervals.total(dayActs.compactMap { Interval($0.startAt, $0.endAt).clipped(to: dayWindow) })

            var buckets: [HourBucket] = []
            buckets.reserveCapacity(24)
            for h in 0..<24 {
                let hs = day.start.unix + Double(h) * 3600
                let he = h == 23 ? day.end.unix : min(day.end.unix, hs + 3600)
                guard he > hs else {
                    buckets.append(HourBucket(hour: h, startAt: hs, endAt: hs, totalSeconds: 0, slices: []))
                    continue
                }
                let hw = Interval(hs, he)
                var clipped: [Interval] = []
                struct SliceKey: Hashable { var key: UsageKey; var appName: String }
                var acc: [SliceKey: Double] = [:]
                for a in dayActs {
                    guard let iv = Interval(a.startAt, a.endAt).clipped(to: hw) else { continue }
                    clipped.append(iv)
                    acc[SliceKey(key: UsageKey(a), appName: a.appName), default: 0] += iv.length
                }
                let unionSecs = min(3600.0, Intervals.total(clipped))
                let rawSum = acc.values.reduce(0, +)
                let scale = (rawSum > unionSecs && rawSum > 0) ? (unionSecs / rawSum) : 1.0
                let slices = acc
                    .map { HourlySlice(key: $0.key.key, appName: $0.key.appName, seconds: $0.value * scale) }
                    .filter { $0.seconds > 0 }
                    .sorted { ($0.seconds, $1.key.label) > ($1.seconds, $0.key.label) }
                buckets.append(HourBucket(hour: h, startAt: hs, endAt: he, totalSeconds: unionSecs, slices: slices))
            }
            return HourlyDayUsage(day: day, totalSeconds: dayTotal, hours: buckets)
        }
    }
}
