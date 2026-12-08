import Foundation
import GRDB

/// Built-in privacy exclusions, plus a realistic demo week of Mac activity (the prototype's Dec 8 sample).
/// The demo is used by "Load sample week" in Settings and by `tokie demo-seed`.
public enum SampleData {
    /// Password managers are never recorded, and window titles mentioning "Bank" are redacted.
    /// Added once, when the rules table is empty.
    public static func seedDefaultExclusionsIfEmpty(_ store: TokieStore) throws {
        let count = try store.db.read { try Rule.fetchCount($0) }
        guard count == 0 else { return }
        try store.save(Rule(projectId: nil, isExclusion: true, exclusionAction: .drop,
                            conditions: [RuleCondition(field: .appName, op: .in, value: "1Password, Bitwarden, Passwords, KeePassXC")]))
        try store.save(Rule(projectId: nil, isExclusion: true, exclusionAction: .redactTitle,
                            conditions: [RuleCondition(field: .title, op: .contains, value: "Bank")]))
        DarwinNotifier.post(.rulesChanged)
    }

    /// Adds the sample workday on `day` (default: today) and a lighter history for the previous 6 days.
    public static func seedDemoWeek(_ store: TokieStore, endingOn day: Date = Date()) throws {
        let cal = Calendar.current
        let today = cal.startOfDay(for: day)
        try seedDay(store, day: today, full: true)
        for offset in 1...6 {
            let d = cal.date(byAdding: .day, value: -offset, to: today)!
            let wd = cal.component(.weekday, from: d)
            try seedDay(store, day: d, full: false, light: wd == 1 || wd == 7, variant: offset)
        }
        // Apply the exclusions to the sample rows too.
        _ = try BatchReclassifier.reclassify(store.db)
        DarwinNotifier.post(.dataChanged)
    }

    static let fullDay: [(String, String, String, String, String, String?)] = [
        ("09:00", "09:12", "Mail", "com.apple.mail", "Inbox — 14 unread", nil),
        ("09:12", "09:20", "Slack", "com.tinyspeck.slackmacgap", "#eng-tokie", nil),
        ("09:20", "10:25", "Xcode", "com.apple.dt.Xcode", "ActivityCollector.swift — Tokie", "~/Projects/tokie/Packages/TokieTracking/Sources/TokieTracking/Collection/ActivityCollector.swift"),
        ("10:25", "10:31", "Safari", "com.apple.Safari", "AXUIElementSetMessagingTimeout", "https://developer.apple.com/documentation/applicationservices"),
        ("10:31", "10:58", "Xcode", "com.apple.dt.Xcode", "SessionBuffer.swift — Tokie", "~/Projects/tokie/Packages/TokieCore/Sources/TokieCore/Storage/ActivityRecorder.swift"),
        ("10:58", "11:03", "Slack", "com.tinyspeck.slackmacgap", "#acme-design", nil),
        ("11:03", "11:30", "Terminal", "com.apple.Terminal", "swift test — tokie", nil),
        ("11:30", "12:00", "Zoom", "us.zoom.xos", "Zoom Meeting", nil),
        ("12:45", "13:05", "Google Chrome", "com.google.Chrome", "Hacker News", "https://news.ycombinator.com/"),
        ("13:05", "14:10", "Figma", "com.figma.Desktop", "Acme — Dashboard v3", nil),
        ("14:10", "14:20", "Google Chrome", "com.google.Chrome", "ACME-212 Export filters", "https://linear.app/acme/issue/ACME-212"),
        ("14:20", "14:50", "Figma", "com.figma.Desktop", "Acme — Dashboard v3", nil),
        ("14:50", "15:00", "Mail", "com.apple.mail", "Re: November invoice", nil),
        ("15:00", "15:30", "Google Chrome", "com.google.Chrome", "Meet — Design review", "https://meet.google.com/abc-defg-hij"),
        ("15:30", "16:40", "iA Writer", "pro.writer.mac", "Why local-first time tracking.md", "~/Writing/blog/local-first.md"),
        ("16:40", "16:48", "Safari", "com.apple.Safari", PrivacyConstants.privateTitle, nil),
        ("16:48", "17:05", "Preview", "com.apple.Preview", "invoice-acme-nov.pdf", "~/Downloads/invoice-acme-nov.pdf"),
        ("17:05", "17:50", "Cursor", "com.todesktop.230313mzl4w4u92", "RuleBuilderView.swift — tokie", nil),
    ]

    static func seedDay(_ store: TokieStore, day: Date, full: Bool, light: Bool = false, variant: Int = 0) throws {
        var rows = fullDay
        if !full {
            // Shift and thin the template so the week has some variety.
            rows = rows.enumerated().compactMap { i, r in
                if light && i % 3 != 0 { return nil }
                if !light && (i + variant) % 5 == 0 { return nil }
                return r
            }
        }
        let home = NSHomeDirectory()
        let tz = TimeZone.current.secondsFromGMT(for: day)
        let device = try store.currentDeviceId()
        try store.db.write { db in
            for (s, e, app, bundle, title, path) in rows {
                let start = Self.time(s, day), end = Self.time(e, day)
                try db.execute(sql: """
                    INSERT INTO applications(app_key, bundle_id, display_name) VALUES (?, ?, ?)
                    ON CONFLICT(app_key) DO NOTHING
                    """, arguments: [bundle, bundle, app])
                let appId = try Int64.fetchOne(db, sql: "SELECT id FROM applications WHERE app_key = ?", arguments: [bundle])!
                try db.execute(sql: "INSERT INTO titles(value) VALUES (?) ON CONFLICT(value) DO NOTHING", arguments: [title])
                let titleId = try Int64.fetchOne(db, sql: "SELECT id FROM titles WHERE value = ?", arguments: [title])
                var pathId: Int64?
                if let path {
                    let full = path.hasPrefix("~") ? home + path.dropFirst() : path
                    try db.execute(sql: "INSERT INTO paths(value, domain) VALUES (?, ?) ON CONFLICT(value) DO NOTHING",
                                   arguments: [full, DomainExtractor.domain(from: full)])
                    pathId = try Int64.fetchOne(db, sql: "SELECT id FROM paths WHERE value = ?", arguments: [full])
                }
                for piece in SessionSlicer.slice(start: start, end: end) {
                    try db.execute(sql: """
                        INSERT INTO app_activities(device_id, start_at, end_at, tz_offset_seconds, application_id, title_id, path_id, source)
                        VALUES (?, ?, ?, ?, ?, ?, ?, 'macos_tracker')
                        """, arguments: [device, piece.start, piece.end, tz, appId, titleId, pathId])
                }
            }
        }
    }

    static func time(_ hm: String, _ day: Date) -> Double {
        let p = hm.split(separator: ":").map { Double($0)! }
        return day.addingTimeInterval(p[0] * 3600 + p[1] * 60).unix
    }
}
