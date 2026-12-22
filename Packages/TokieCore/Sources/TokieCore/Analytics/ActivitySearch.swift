import Foundation

/// Time on anything whose app name, website, title or path contains some text.
public struct ActivitySearch: Sendable {
    public struct Window: Sendable, Hashable, Identifiable {
        public var key: UsageKey
        public var title: String
        public var seconds: Double
        public var id: Self { self }
    }

    /// Union of every matching activity, so nothing counts twice.
    public var seconds: Double
    /// Apps and websites whose own name matches, longest first.
    public var items: [UsageStat]
    /// Matching window and page titles, longest first.
    public var windows: [Window]

    public var isEmpty: Bool { seconds == 0 }

    public static func run(_ query: String, range: DayRange, activities: [Activity], report: UsageReport,
                           windowLimit: Int = 25) -> ActivitySearch {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return ActivitySearch(seconds: 0, items: [], windows: []) }
        // The same few strings repeat across thousands of rows, so each is only searched once.
        var seen: [String: Bool] = [:]
        func hit(_ s: String?) -> Bool {
            guard let s, !s.isEmpty else { return false }
            if let known = seen[s] { return known }
            let found = s.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            seen[s] = found
            return found
        }

        struct WindowKey: Hashable { var key: UsageKey; var title: String }
        let bounds = Interval(range.start.unix, range.end.unix)
        var intervals: [Interval] = []
        var windows: [WindowKey: Double] = [:]
        for a in activities where !a.isIdle {
            let inWindow = !a.isPrivate && (hit(a.title) || hit(a.path))
            guard inWindow || hit(a.appName) || (!a.isPrivate && hit(a.domain)),
                  let iv = Interval(a.startAt, a.endAt).clipped(to: bounds) else { continue }
            intervals.append(iv)
            if inWindow, let title = a.title ?? a.path { windows[WindowKey(key: UsageKey(a), title: title), default: 0] += iv.length }
        }
        return ActivitySearch(
            seconds: Intervals.total(intervals),
            items: (report.apps + report.sites).filter { hit($0.key.label) }.sorted { $0.seconds > $1.seconds },
            windows: windows.map { Window(key: $0.key.key, title: $0.key.title, seconds: $0.value) }
                .sorted { ($0.seconds, $1.title) > ($1.seconds, $0.title) }
                .prefix(windowLimit).map { $0 })
    }
}
