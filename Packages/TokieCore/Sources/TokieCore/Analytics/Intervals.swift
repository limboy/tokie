import Foundation

/// Half-open interval helpers used by reports and clustering.
public struct Interval: Sendable, Hashable {
    public var start: Double
    public var end: Double
    public init(_ start: Double, _ end: Double) { self.start = start; self.end = end }
    public var length: Double { max(0, end - start) }

    public func clipped(to r: Interval) -> Interval? {
        let s = max(start, r.start), e = min(end, r.end)
        return e > s ? Interval(s, e) : nil
    }
}

public enum Intervals {
    /// Sorted, non-overlapping union.
    public static func union(_ xs: [Interval]) -> [Interval] {
        let sorted = xs.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        var out: [Interval] = []
        for x in sorted {
            if var last = out.last, x.start <= last.end {
                last.end = max(last.end, x.end)
                out[out.count - 1] = last
            } else {
                out.append(x)
            }
        }
        return out
    }

    public static func total(_ xs: [Interval]) -> Double { union(xs).reduce(0) { $0 + $1.length } }

    /// `x` minus a sorted, non-overlapping `cover`.
    public static func subtract(_ x: Interval, _ cover: [Interval]) -> [Interval] {
        var out: [Interval] = []
        var cur = x.start
        for c in cover where c.end > x.start && c.start < x.end {
            if c.start > cur { out.append(Interval(cur, min(c.start, x.end))) }
            cur = max(cur, c.end)
            if cur >= x.end { break }
        }
        if cur < x.end { out.append(Interval(cur, x.end)) }
        return out
    }
}
