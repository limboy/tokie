import Foundation
import GRDB

/// Seeds a realistic demo workday (the prototype's Dec 8 sample) plus starter projects and rules.
/// Used by "Load sample data" in Settings and by `tokie demo-seed`.
public enum SampleData {
    public static func seedProjectsIfEmpty(_ store: TokieStore) throws {
        let count = try store.db.read { try Project.fetchCount($0) }
        guard count == 0 else { return }
        _ = try seedProjects(store)
    }

    @discardableResult
    static func seedProjects(_ store: TokieStore) throws -> [String: Int64] {
        var ids: [String: Int64] = [:]
        func add(_ key: String, _ title: String, _ color: String, _ score: Double, parent: String? = nil,
                 rate: Double? = nil, billable: Bool = false) throws {
            let p = try store.save(Project(parentId: parent.flatMap { ids[$0] }, title: title, colorHex: color,
                                           productivityScore: score, hourlyRate: rate, isBillable: billable))
            ids[key] = p.id
        }
        try add("tokie", "Tokie", "#3B82F6", 1.0)
        try add("eng", "Engineering", "#3B82F6", 1.0, parent: "tokie")
        try add("design", "Design", "#4DABF7", 0.9, parent: "tokie")
        try add("acme", "Acme · Client", "#F08C00", 1.0, rate: 120, billable: true)
        try add("acme-dash", "Dashboard v3", "#F08C00", 1.0, parent: "acme", rate: 120, billable: true)
        try add("writing", "Writing", "#9C36B5", 0.9)
        try add("meet", "Meetings", "#0CA678", 0.7)
        try add("admin", "Admin & Email", "#868E96", 0.5)
        try add("leisure", "Leisure", "#E64980", 0.0)

        func rule(_ key: String, _ mode: MatchMode, _ conds: [RuleCondition]) throws {
            try store.save(Rule(projectId: ids[key], matchMode: mode, conditions: conds))
        }
        try rule("eng", .all, [RuleCondition(field: .appName, op: .equals, value: "Xcode")])
        try rule("eng", .all, [RuleCondition(field: .title, op: .contains, value: "tokie"),
                               RuleCondition(field: .appName, op: .in, value: "Cursor, VS Code, Terminal")])
        try rule("eng", .any, [RuleCondition(field: .domain, op: .equals, value: "developer.apple.com"),
                               RuleCondition(field: .domain, op: .equals, value: "swift.org"),
                               RuleCondition(field: .domain, op: .equals, value: "github.com")])
        try rule("acme-dash", .any, [RuleCondition(field: .title, op: .contains, value: "Acme"),
                                     RuleCondition(field: .path, op: .contains, value: "linear.app/acme")])
        try rule("meet", .any, [RuleCondition(field: .appName, op: .in, value: "Zoom, FaceTime"),
                                RuleCondition(field: .domain, op: .equals, value: "meet.google.com")])
        try rule("writing", .all, [RuleCondition(field: .appName, op: .in, value: "iA Writer, Ulysses, Pages")])
        try rule("admin", .all, [RuleCondition(field: .appName, op: .in, value: "Mail, Slack, Calendar")])
        try rule("leisure", .any, [RuleCondition(field: .domain, op: .in, value: "news.ycombinator.com, youtube.com, reddit.com")])

        try store.save(Rule(projectId: nil, isExclusion: true, exclusionAction: .drop,
                            conditions: [RuleCondition(field: .appName, op: .in, value: "1Password, Bitwarden, Passwords, KeePassXC")]))
        try store.save(Rule(projectId: nil, isExclusion: true, exclusionAction: .redactTitle,
                            conditions: [RuleCondition(field: .title, op: .contains, value: "Bank")]))
        return ids
    }

    /// Adds the sample workday on `day` (default: today) and a lighter history for the previous 6 days.
    public static func seedDemoWeek(_ store: TokieStore, endingOn day: Date = Date()) throws {
        var ids: [String: Int64] = [:]
        let existing = try store.projects()
        if existing.isEmpty {
            ids = try seedProjects(store)
        } else {
            for p in existing { ids[p.title.lowercased()] = p.id }
        }
        let cal = Calendar.current
        let today = cal.startOfDay(for: day)
        try seedDay(store, day: today, full: true)
        for offset in 1...6 {
            let d = cal.date(byAdding: .day, value: -offset, to: today)!
            let wd = cal.component(.weekday, from: d)
            try seedDay(store, day: d, full: false, light: wd == 1 || wd == 7, variant: offset)
        }
        _ = try BatchReclassifier.reclassify(store.db)

        // Entries on today, matching the prototype.
        let tree = try store.projectTree()
        func pid(_ title: String) -> Int64? { tree.projects.first { $0.title == title }?.id }
        let device = try store.currentDeviceId()
        func at(_ hm: String, _ base: Date = today) -> Double {
            let p = hm.split(separator: ":").map { Double($0)! }
            return base.addingTimeInterval(p[0] * 3600 + p[1] * 60).unix
        }
        try store.save(TaskEntry(deviceId: device, startAt: at("09:20"), endAt: at("11:30"),
                                 title: "Collector: AX observer + session buffer",
                                 notes: "Wired AXObserverHub to focused-window and title-change notifications; 30s upsert flush with 900s slicing.",
                                 projectId: pid("Engineering"), billingStatus: .nonBillable, source: .suggestedBlock))
        try store.save(TaskEntry(deviceId: device, startAt: at("11:30"), endAt: at("12:00"), title: "Acme weekly sync",
                                 notes: "Logged from the post-call prompt; title taken from the overlapping calendar event.",
                                 projectId: pid("Meetings"), billingStatus: .unbilled, source: .callPrompt))
        for offset in 1...6 {
            let d = cal.date(byAdding: .day, value: -offset, to: today)!
            let wd = cal.component(.weekday, from: d)
            if wd == 1 || wd == 7 { continue }
            try store.save(TaskEntry(deviceId: device, startAt: at("09:30", d), endAt: at("11:45", d),
                                     title: ["BlockClusterer gap tolerance", "Rule engine edge cases", "Report query service",
                                             "Timeline canvas zoom", "Settings permissions board", "Menu bar popover"][offset - 1],
                                     projectId: pid("Engineering"), billingStatus: .nonBillable, source: .suggestedBlock))
            try store.save(TaskEntry(deviceId: device, startAt: at("13:10", d), endAt: at("14:40", d),
                                     title: offset % 2 == 0 ? "Acme dashboard v3: wireframes" : "Acme support: export bug ACME-209",
                                     projectId: pid("Dashboard v3"), billingStatus: offset > 3 ? .billed : .unbilled, source: .manualEntry))
        }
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
