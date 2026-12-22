import Foundation

public enum DurationFormat {
    /// `3h 41m`, `45m`, `2h`, `<1m` — compact form used on the timeline.
    public static func compact(_ seconds: Double) -> String {
        // Don't show real but short time as "0m".
        if seconds > 0 && seconds < 30 { return "<1m" }
        let minutes = Int((max(0, seconds) / 60).rounded())
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// `3h 05m` — fixed-width form used in tables and dashboards.
    public static func padded(_ seconds: Double) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded())
        return "\(minutes / 60)h " + String(format: "%02dm", minutes % 60)
    }

    /// `00:42:15` — running timer clock.
    public static func clock(_ seconds: Double) -> String {
        let s = Int(max(0, seconds))
        return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
}

public enum TimeFormat {
    public static func clock(_ date: Date, tzOffset: Int? = nil) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mm a"
        if let tzOffset { f.timeZone = TimeZone(secondsFromGMT: tzOffset) }
        return f.string(from: date)
    }

    public static func hm(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    public static func isoDay(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    public static func parseISODay(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: s)
    }
}

public extension Date {
    var unix: Double { timeIntervalSince1970 }
    init(unix: Double) { self.init(timeIntervalSince1970: unix) }
}

public struct DayRange: Sendable, Hashable {
    public var start: Date
    public var end: Date
    public init(start: Date, end: Date) { self.start = start; self.end = end }

    public static func day(containing date: Date, calendar: Calendar = .current) -> DayRange {
        let s = calendar.startOfDay(for: date)
        return DayRange(start: s, end: calendar.date(byAdding: .day, value: 1, to: s)!)
    }

    /// The `count` days ending with (and including) the day containing `date`.
    public static func days(endingOn date: Date, count: Int, calendar: Calendar = .current) -> DayRange {
        let last = day(containing: date, calendar: calendar)
        return DayRange(start: calendar.date(byAdding: .day, value: -(count - 1), to: last.start)!, end: last.end)
    }

    /// The calendar week (7 days, respecting `calendar.firstWeekday`) containing `date`.
    public static func week(containing date: Date, calendar: Calendar = .current) -> DayRange {
        if let iv = calendar.dateInterval(of: .weekOfYear, for: date) {
            return DayRange(start: iv.start, end: iv.end)
        }
        return days(endingOn: date, count: 7, calendar: calendar)
    }

    /// The calendar month (first day through last day) containing `date`.
    public static func month(containing date: Date, calendar: Calendar = .current) -> DayRange {
        if let iv = calendar.dateInterval(of: .month, for: date) {
            return DayRange(start: iv.start, end: iv.end)
        }
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? calendar.startOfDay(for: date)
        return DayRange(start: start, end: calendar.date(byAdding: .month, value: 1, to: start)!)
    }

    /// Minutes from now until midnight, for "pause until tomorrow".
    public static func minutesLeftToday(now: Date = Date()) -> Double {
        max(1, day(containing: now).end.timeIntervalSince(now) / 60)
    }

    /// The stretch to compare this week or month with: the same one before it. While this range is still running,
    /// only as much of the earlier one as has passed so far, so a Tuesday isn't compared with a full week.
    public func previous(by unit: Calendar.Component, now: Date = Date(), calendar: Calendar = .current) -> DayRange? {
        guard let prevStart = calendar.date(byAdding: unit, value: -1, to: start) else { return nil }
        guard now < end else { return DayRange(start: prevStart, end: start) }
        guard now > start, let sameMoment = calendar.date(byAdding: unit, value: -1, to: now) else { return nil }
        return DayRange(start: prevStart, end: min(sameMoment, start))
    }

    public var days: [DayRange] {
        var out: [DayRange] = []
        var cur = start
        let cal = Calendar.current
        while cur < end {
            let next = cal.date(byAdding: .day, value: 1, to: cur)!
            out.append(DayRange(start: cur, end: min(next, end)))
            cur = next
        }
        return out
    }

    public var duration: Double { end.timeIntervalSince(start) }
}
