import Foundation

/// A dashed "suggested" block on the timeline (§5.5).
public struct SuggestedBlock: Sendable, Hashable, Identifiable {
    public struct Item: Sendable, Hashable {
        public var app: String
        public var detail: String
        public var seconds: Double
    }

    public var startAt: Double
    public var endAt: Double
    public var dominantProjectId: Int64?
    /// Share of the block's time on the dominant project, 0–1.
    public var confidence: Double
    /// Top `(app, file/domain/title)` items by time.
    public var breakdown: [Item]
    public var activityIds: [Int64]

    public var id: String { "\(Int(startAt))-\(Int(endAt))" }
    public var duration: Double { endAt - startAt }

    /// `Figma · Chrome` — the apps in the block, by time.
    public var appsTitle: String {
        var seen: [String] = []
        for i in breakdown where !seen.contains(i.app) { seen.append(i.app) }
        return seen.prefix(3).joined(separator: " · ")
    }

    /// A readable default title before any AI summary: the top item's detail, else the apps.
    public var defaultTitle: String {
        if let top = breakdown.first, !top.detail.isEmpty, top.detail != PrivacyConstants.privateTitle {
            return top.detail
        }
        return appsTitle
    }
}

public struct BlockClusterer: Sendable {
    public var minNoiseSeconds: Double = 5
    public var maxGapSeconds: Double = 120
    public var maxInterruptSeconds: Double = 60
    public var minBlockSeconds: Double = 300
    public var minDominantShare: Double = 0.6

    public init() {}

    struct Piece {
        var interval: Interval
        var projectId: Int64?
        var activity: Activity
    }

    /// Activities of one day → suggested blocks for time not already covered by entries.
    public func cluster(activities: [Activity], entries: [TaskEntry], now: Date = Date()) -> [SuggestedBlock] {
        let cover = Intervals.union(entries.map { Interval($0.startAt, $0.effectiveEnd(now: now.unix)) })
        var pieces: [Piece] = []
        for a in activities.sorted(by: { $0.startAt < $1.startAt }) where !a.isIdle {
            for iv in Intervals.subtract(Interval(a.startAt, a.endAt), cover) {
                pieces.append(Piece(interval: iv, projectId: a.projectId, activity: a))
            }
        }
        // Merge consecutive slices of the same context so 900 s row splits don't look like switches.
        var merged: [Piece] = []
        for p in pieces {
            if var last = merged.last, last.activity.appKey == p.activity.appKey, last.projectId == p.projectId,
               last.activity.title == p.activity.title, p.interval.start - last.interval.end < 2 {
                last.interval.end = p.interval.end
                merged[merged.count - 1] = last
            } else {
                merged.append(p)
            }
        }

        var blocks: [[Piece]] = []
        var i = 0
        while i < merged.count {
            let first = merged[i]
            if first.interval.length < minNoiseSeconds { i += 1; continue }
            let project = first.projectId
            var block = [first]
            var j = i + 1
            var pending: [Piece] = []
            var pendingSecs = 0.0
            while j < merged.count {
                let p = merged[j]
                let lastEnd = (pending.last ?? block.last!).interval.end
                if p.interval.start - lastEnd > maxGapSeconds { break }
                if p.projectId == project && p.interval.length >= minNoiseSeconds {
                    block.append(contentsOf: pending)
                    block.append(p)
                    pending.removeAll(); pendingSecs = 0
                } else {
                    pending.append(p)
                    pendingSecs += p.interval.length
                    if pendingSecs > maxInterruptSeconds { break }
                }
                j += 1
            }
            blocks.append(block)
            i += block.count
        }

        return blocks.compactMap { make($0) }
    }

    func make(_ pieces: [Piece]) -> SuggestedBlock? {
        guard let first = pieces.first, let last = pieces.last else { return nil }
        let start = first.interval.start, end = last.interval.end
        guard end - start >= minBlockSeconds else { return nil }
        var perProject: [Int64?: Double] = [:]
        var items: [String: (app: String, detail: String, secs: Double)] = [:]
        for p in pieces {
            perProject[p.projectId, default: 0] += p.interval.length
            let detail = Self.detail(for: p.activity)
            let key = p.activity.appName + "\u{1}" + detail
            items[key, default: (p.activity.appName, detail, 0)].secs += p.interval.length
        }
        let active = perProject.values.reduce(0, +)
        guard active > 0, let dom = perProject.max(by: { $0.value < $1.value }) else { return nil }
        let share = dom.value / active
        guard share >= minDominantShare else { return nil }
        // An uncategorized block with nothing to go on (only private windows or apps without titles,
        // e.g. before Accessibility is granted) can't be reviewed meaningfully, so don't suggest it.
        if dom.key == nil && !items.values.contains(where: { !$0.detail.isEmpty && $0.detail != PrivacyConstants.privateTitle }) {
            return nil
        }
        let breakdown = items.values.sorted { $0.secs > $1.secs }.prefix(6).map { SuggestedBlock.Item(app: $0.app, detail: $0.detail, seconds: $0.secs) }
        return SuggestedBlock(startAt: start, endAt: end, dominantProjectId: dom.key, confidence: share,
                              breakdown: Array(breakdown), activityIds: Array(Set(pieces.map(\.activity.id))).sorted())
    }

    /// File name, domain or title — whatever identifies the work best.
    public static func detail(for a: Activity) -> String {
        if a.isPrivate { return PrivacyConstants.privateTitle }
        if let d = a.domain { return d }
        if let p = a.path, p.hasPrefix("/") || p.hasPrefix("~") { return (p as NSString).lastPathComponent }
        return a.title ?? ""
    }
}
