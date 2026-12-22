import Foundation
import GRDB
import Testing
@testable import TokieCore

private func makeStore() throws -> TokieStore { TokieStore(try DatabaseManager(inMemory: ())) }

private func ctx(app: String = "Xcode", bundle: String = "com.apple.dt.Xcode", title: String? = nil, path: String? = nil,
                 at: Double = 0, tz: Int = 0) -> RuleContext {
    RuleContext(appKey: bundle, bundleId: bundle, appName: app, title: title, path: path,
                domain: DomainExtractor.domain(from: path), browserProfile: nil, timestamp: at, tzOffsetSeconds: tz)
}

@Suite struct SessionSlicerTests {
    @Test func splitsExactlyAt900() {
        let pieces = SessionSlicer.slice(start: 0, end: 920)
        #expect(pieces.count == 2)
        #expect(pieces[0].start == 0 && pieces[0].end == 900)
        #expect(pieces[1].start == 900 && pieces[1].end == 920)
    }

    @Test func shortRowIsOnePiece() {
        #expect(SessionSlicer.slice(start: 10, end: 40).count == 1)
    }

    @Test func recorderNeverWritesRowsOver900() throws {
        let store = try makeStore()
        let rec = try ActivityRecorder(store: store)
        let s = ActivitySample(appKey: "com.apple.dt.Xcode", bundleId: "com.apple.dt.Xcode", executablePath: nil,
                               appName: "Xcode", title: "A.swift", path: nil)
        let t0 = Date(unix: 1_000_000)
        // Observe every 2 s for 2000 s, flushing at uneven moments.
        for i in stride(from: 0, through: 2000, by: 2) {
            try rec.observe(s, at: t0.addingTimeInterval(Double(i)))
            if i == 890 || i == 920 { try rec.flush() }
        }
        try rec.close(at: t0.addingTimeInterval(2000))
        let rows = try store.activities(from: t0.addingTimeInterval(-10), to: t0.addingTimeInterval(3000))
        #expect(rows.allSatisfy { $0.duration <= 900 })
        #expect(abs(rows.reduce(0) { $0 + $1.duration } - 2000) < 0.001)
        #expect(rows.first?.startAt == t0.unix)
    }
}

@Suite struct RuleEngineTests {
    @Test func firstMatchWins() {
        let a = Rule(id: 1, projectId: 10, priority: 1, conditions: [RuleCondition(field: .appName, op: .equals, value: "xcode")])
        let b = Rule(id: 2, projectId: 20, priority: 2, conditions: [RuleCondition(field: .title, op: .contains, value: "tokie")])
        let engine = RuleEngine(rules: [b, a])
        #expect(engine.classify(ctx(title: "Tokie — main.swift")) == 10)
        #expect(engine.classify(ctx(app: "Cursor", bundle: "x", title: "tokie")) == 20)
        #expect(engine.classify(ctx(app: "Mail", bundle: "m", title: "Inbox")) == nil)
    }

    @Test func anyModeAndInOperator() {
        let r = Rule(id: 1, projectId: 5, matchMode: .any, conditions: [
            RuleCondition(field: .domain, op: .equals, value: "swift.org"),
            RuleCondition(field: .appName, op: .in, value: "Cursor, VS Code"),
        ])
        let e = RuleEngine(rules: [r])
        #expect(e.classify(ctx(app: "VS Code", bundle: "v")) == 5)
        #expect(e.classify(ctx(app: "Safari", bundle: "s", path: "https://www.swift.org/docs")) == 5)
        #expect(e.classify(ctx(app: "Safari", bundle: "s", path: "https://apple.com")) == nil)
    }

    @Test func exclusionsRunFirst() {
        let drop = Rule(id: 1, projectId: nil, isExclusion: true, exclusionAction: .drop,
                        conditions: [RuleCondition(field: .appName, op: .equals, value: "1Password")])
        let e = RuleEngine(rules: [drop])
        #expect(e.exclusion(for: ctx(app: "1Password", bundle: "op")) == .drop)
        #expect(e.exclusion(for: ctx()) == nil)
    }

    @Test func weekdayUsesRowTimezone() {
        // 2026-12-07 23:30 UTC is Monday in UTC but Tuesday in UTC+8.
        let t = Date(timeIntervalSince1970: 1_796_686_200).unix
        let r = Rule(id: 1, projectId: 1, conditions: [RuleCondition(field: .weekday, op: .in, values: ["2"])])
        let e = RuleEngine(rules: [r])
        #expect(e.classify(ctx(at: t, tz: 8 * 3600)) == 1)
        #expect(e.classify(ctx(at: t, tz: 0)) == nil)
    }

    @Test func regexAndNegation() {
        let r = Rule(id: 1, projectId: 3, conditions: [
            RuleCondition(field: .title, op: .regex, value: "^ACME-\\d+"),
            RuleCondition(field: .path, op: .notContains, value: "personal"),
        ])
        let e = RuleEngine(rules: [r])
        #expect(e.classify(ctx(title: "ACME-212 Export")) == 3)
        #expect(e.classify(ctx(title: "acme-212", path: "/personal/x")) == nil)
    }

    @Test func conditionJSONRoundTrip() {
        let conds = [RuleCondition(field: .appBundleId, op: .equals, value: "com.microsoft.VSCode"),
                     RuleCondition(field: .weekday, op: .in, values: ["1", "2", "3"])]
        let json = RuleCondition.encode(conds)
        #expect(json.contains("[1,2,3]"))
        #expect(RuleCondition.decode(json) == conds)
    }
}

@Suite struct ReclassifierTests {
    @Test func tupleBatchMatchesNaivePerRow() throws {
        let store = try makeStore()
        let coding = try store.save(Project(title: "Coding"))
        let browsing = try store.save(Project(title: "Browsing"))
        let comms = try store.save(Project(title: "Comms"))
        try store.save(Rule(projectId: coding.id, priority: 1, conditions: [RuleCondition(field: .appName, op: .in, value: "Xcode, Cursor")]))
        try store.save(Rule(projectId: browsing.id, priority: 2, conditions: [RuleCondition(field: .domain, op: .in, value: "linear.app, news.ycombinator.com")]))
        try store.save(Rule(projectId: comms.id, priority: 3, conditions: [RuleCondition(field: .appName, op: .in, value: "Slack, Mail")]))
        try SampleData.seedDemoWeek(store, endingOn: Date(unix: 1_796_688_000))
        // Shuffle rule priorities to make sure order matters.
        let rules = try store.rules().filter { !$0.isExclusion }
        for (i, var r) in rules.reversed().enumerated() { r.priority = i + 1; try store.save(r) }
        try BatchReclassifier.reclassify(store.db)
        let engine = RuleEngine(rules: try store.rules())
        let all = try store.activities(from: Date(unix: 0), to: Date(unix: 2_000_000_000))
        #expect(!all.isEmpty)
        #expect(all.contains { $0.projectId != nil })
        #expect(all.contains { $0.title == nil || $0.path == nil })
        for a in all { #expect(a.projectId == engine.classify(a.ruleContext)) }
    }

    @Test func lockedRowsAreKept() throws {
        let store = try makeStore()
        let coding = try store.save(Project(title: "Coding"))
        let leisure = try #require(try store.save(Project(title: "Leisure")).id)
        try SampleData.seedDemoWeek(store, endingOn: Date(unix: 1_796_688_000))
        let a = try #require(try store.activities(from: Date(unix: 0), to: Date(unix: 2_000_000_000)).first)
        try store.save(Rule(projectId: coding.id, priority: 1, conditions: [RuleCondition(field: .appName, op: .equals, value: a.appName)]))
        try store.assign(activityIds: [a.id], to: leisure)
        try BatchReclassifier.reclassify(store.db)
        let after = try store.activities(from: Date(unix: 0), to: Date(unix: 2_000_000_000)).first { $0.id == a.id }
        #expect(after?.projectId == leisure)
    }

    @Test func redactExclusionLeavesNoDictionaryStrings() throws {
        let store = try makeStore()
        try SampleData.seedDemoWeek(store, endingOn: Date(unix: 1_796_688_000))
        let rule = Rule(projectId: nil, isExclusion: true, exclusionAction: .redactTitle,
                        conditions: [RuleCondition(field: .title, op: .contains, value: "invoice")])
        let n = try BatchReclassifier.applyExclusionToHistory(rule, store.db)
        #expect(n > 0)
        try DictionaryGC.run(store.db)
        let leftovers = try store.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM titles WHERE value LIKE '%invoice%'") }
        #expect(leftovers == 0)
    }
}

@Suite struct SchemaTests {
    @Test func constraintsRejectBadRows() throws {
        let store = try makeStore()
        let device = try store.currentDeviceId()
        #expect(throws: (any Error).self) {
            try store.db.write { try $0.execute(sql: """
                INSERT INTO rules(uuid, is_exclusion, exclusion_action, conditions_json, created_at, updated_at)
                VALUES ('x', 1, 'foo', '{}', 0, 0)
                """) }
        }
        #expect(throws: (any Error).self) {
            try store.db.write { try $0.execute(sql: """
                INSERT INTO rules(uuid, is_exclusion, exclusion_action, project_id, conditions_json, created_at, updated_at)
                VALUES ('y', 1, 'drop', 1, '{}', 0, 0)
                """) }
        }
        try store.db.write { db in
            var e = TaskEntry(deviceId: device, startAt: 0, endAt: 0, title: "a", source: .manualTimer, isRunning: true)
            try e.insert(db)
        }
        #expect(throws: (any Error).self) {
            try store.db.write { db in
                var e = TaskEntry(deviceId: device, startAt: 0, endAt: 0, title: "b", source: .manualTimer, isRunning: true)
                try e.insert(db)
            }
        }
        #expect(throws: (any Error).self) {
            try store.db.write { db in
                try db.execute(sql: "INSERT INTO applications(app_key, display_name) VALUES ('a', 'A')")
                try db.execute(sql: "INSERT INTO app_activities(device_id, start_at, end_at, tz_offset_seconds, application_id) VALUES (?, 0, 901, 0, 1)", arguments: [device])
            }
        }
    }

    @Test func legacyRunningEntriesAreClosedAtLastHeartbeat() throws {
        let store = try makeStore()
        let device = try store.currentDeviceId()
        let saved = try store.save(TaskEntry(deviceId: device, startAt: 1000, endAt: 1600, title: "Old timer",
                                             source: .manualTimer, isRunning: true))
        #expect(try store.closeLegacyRunningEntries() == 1)
        let id = try #require(saved.id)
        let e = try #require(try store.entry(id: id))
        #expect(e.isRunning == false)
        #expect(e.endAt == 1600)
        #expect(try store.closeLegacyRunningEntries() == 0)
    }

    @Test func cascadeDeleteLogsChildren() throws {
        let store = try makeStore()
        let parent = try store.save(Project(title: "P"))
        let child = try store.save(Project(parentId: parent.id, title: "C"))
        try store.save(Rule(projectId: child.id, conditions: [RuleCondition(field: .appName, op: .equals, value: "X")]))
        try store.deleteProject(parent.id!)
        let deletes = try store.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM sync_changelog WHERE operation = 'delete'") }
        #expect(deletes == 3)
    }
}

@Suite struct UsageTests {
    let day = DayRange(start: Date(unix: 0), end: Date(unix: 86400))

    func act(_ id: Int64, _ s: Double, _ e: Double, app: String = "Xcode", title: String? = nil, domain: String? = nil,
             isPrivate: Bool = false, idle: Bool = false) -> Activity {
        Activity(id: id, startAt: s, endAt: e, appKey: app, appName: app,
                 title: isPrivate ? PrivacyConstants.privateTitle : title, path: isPrivate ? nil : domain.map { "https://\($0)/" },
                 domain: isPrivate ? nil : domain, isIdle: idle)
    }

    @Test func browserTabsCountTowardTheirSite() {
        let acts = [act(1, 0, 600, app: "Google Chrome", title: "PR #12", domain: "github.com"),
                    act(2, 600, 900, app: "Google Chrome", title: "HN", domain: "news.ycombinator.com"),
                    act(3, 900, 2100, title: "main.swift")]
        let r = UsageReport.compute(range: day, activities: acts)
        #expect(r.trackedSeconds == 2100)
        #expect(r.items.map(\.key) == [.app("Xcode"), .site("github.com"), .site("news.ycombinator.com")])
        #expect(r.apps.map(\.key) == [.app("Xcode"), .app("Google Chrome")])
        #expect(r.apps.first { $0.key == .app("Google Chrome") }?.seconds == 900)
        #expect(r.sites.count == 2)
        #expect(r.sites.first?.apps == ["Google Chrome"])
        #expect(r.sites.first?.details.first?.title == "PR #12")
        #expect(r.sitesByApp["Google Chrome"]?.map(\.key) == [.site("github.com"), .site("news.ycombinator.com")])
        #expect(r.sitesByApp["Xcode"] == nil)
    }

    @Test func sitesByAppSplitsSharedDomainsAndAppMatchesAllTabs() {
        let chromeSite = act(1, 0, 600, app: "Google Chrome", title: "PR #12", domain: "github.com")
        let chromePriv = act(2, 600, 900, app: "Google Chrome", isPrivate: true)
        let safariSite = act(3, 900, 1200, app: "Safari", title: "Repo", domain: "github.com")
        let r = UsageReport.compute(range: day, activities: [chromeSite, chromePriv, safariSite])

        #expect(r.trackedSeconds == 1200)
        #expect(r.apps.first { $0.key == .app("Google Chrome") }?.seconds == 900)
        #expect(r.sitesByApp["Google Chrome"]?.first?.seconds == 600)
        #expect(r.sitesByApp["Safari"]?.first?.seconds == 300)
        #expect(UsageKey.app("Google Chrome").matches(chromeSite))
        #expect(UsageKey.app("Google Chrome").matches(chromePriv))
        #expect(!UsageKey.app("Google Chrome").matches(safariSite))
        #expect(UsageKey.site("github.com").matches(chromeSite))
        #expect(!UsageKey.site("github.com").matches(chromePriv))
    }

    @Test func privateWindowsStayUnderTheApp() {
        let r = UsageReport.compute(range: day, activities: [act(1, 0, 300, app: "Safari", isPrivate: true)])
        #expect(r.items.map(\.key) == [.app("Safari")])
        #expect(r.sites.isEmpty)
        #expect(r.items.first?.details.first?.title == PrivacyConstants.privateTitle)
    }

    @Test func idleAndOverlapDoNotCount() {
        let acts = [act(1, 0, 600), act(2, 300, 900, app: "Mail"), act(3, 900, 2000, idle: true)]
        let r = UsageReport.compute(range: day, activities: acts)
        #expect(r.trackedSeconds == 900)
        #expect(r.items.contains { $0.key == .app("Xcode") && $0.seconds == 600 })
    }

    @Test func crossMidnightIsClipped() {
        let next = DayRange(start: Date(unix: 86400), end: Date(unix: 172800))
        let r = UsageReport.compute(range: next, activities: [act(1, 86400 - 300, 86400 + 300)])
        #expect(r.trackedSeconds == 300)
        #expect(r.byDay.first?.seconds == 300)
    }

    @Test func colorsAreStable() {
        #expect(UsageKey.site("github.com").colorHex == UsagePalette.hex(for: "github.com"))
        #expect(UsagePalette.hex(for: "Xcode") == UsagePalette.hex(for: "xcode"))
    }

    @Test func colorAssignmentKeepsTheFirstTenDistinct() {
        let names = ["Xcode", "Figma", "Google Chrome", "Cursor", "iA Writer", "Zoom", "Terminal", "Mail", "Preview", "Safari"]
        let map = UsagePalette.assigning(names, to: [:])
        #expect(Set(names.map { map[$0.lowercased()]! }).count == 10)
        // Existing slots never move, and an eleventh name reuses a slot instead of failing.
        let more = UsagePalette.assigning(["Slack", "xcode"], to: map)
        #expect(more["xcode"] == map["xcode"])
        #expect(more["slack"] != nil)
    }

    @Test func colorAssignmentsArePersisted() throws {
        let store = try makeStore()
        store.assignUsageColors(["Alpha", "Beta"])
        let json = try #require(try store.metadata("usage_colors"))
        let stored = try JSONDecoder().decode([String: Int].self, from: Data(json.utf8))
        #expect(stored["alpha"] != nil && stored["beta"] != nil)
        #expect(stored["alpha"] != stored["beta"])
    }

    @Test func exportSkipsPrivateTitles() {
        let acts = [act(1, 0, 300, app: "Safari", isPrivate: true), act(2, 300, 900, app: "Google Chrome", title: "PR", domain: "github.com")]
        let r = UsageReport.compute(range: day, activities: acts)
        var opts = ExportOptions()
        opts.includeActivities = true
        let csv = Exporter.csv(report: r, activities: acts, options: opts)
        #expect(csv.contains("site,github.com,10"))
        #expect(csv.contains("Safari,,Private,"))
        let json = Exporter.json(report: r, activities: acts, options: opts)
        #expect(json.contains("\"private\" : true"))
    }

    @Test func weekRangeAlwaysHasSevenDays() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let fmt = DateFormatter()
        fmt.calendar = cal
        fmt.timeZone = cal.timeZone
        fmt.dateFormat = "yyyy-MM-dd"

        for s in ["2026-12-08", "2026-12-31", "2027-01-01"] {
            let d = fmt.date(from: s)!
            let w = DayRange.week(containing: d, calendar: cal)
            #expect(w.days.count == 7)
            #expect(w.start <= d && d < w.end)
            let prev = DayRange.week(containing: cal.date(byAdding: .day, value: -7, to: d)!, calendar: cal)
            let next = DayRange.week(containing: cal.date(byAdding: .day, value: 7, to: d)!, calendar: cal)
            #expect(prev.end == w.start)
            #expect(w.end == next.start)
        }
    }

    @Test func monthRangeCoversTheWholeCalendarMonth() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let fmt = DateFormatter()
        fmt.calendar = cal
        fmt.timeZone = cal.timeZone
        fmt.dateFormat = "yyyy-MM-dd"

        let cases: [(String, String, Int)] = [
            ("2026-12-11", "2026-12-01", 31),
            ("2026-12-31", "2026-12-01", 31),
            ("2027-01-01", "2027-01-01", 31),
            ("2028-02-29", "2028-02-01", 29),
            ("2026-11-30", "2026-11-01", 30),
        ]
        for (s, first, count) in cases {
            let d = fmt.date(from: s)!
            let m = DayRange.month(containing: d, calendar: cal)
            #expect(m.start == fmt.date(from: first)!)
            #expect(Int(m.duration / 86400) == count)
            #expect(m.start <= d && d < m.end)
            let next = DayRange.month(containing: m.end, calendar: cal)
            #expect(m.end == next.start)
        }
    }

    @Test func hourlyDayUsageClipsHoursOverlapsAndFocus() {
        let h9: Double = 9 * 3600
        let h10: Double = 10 * 3600
        let h11: Double = 11 * 3600
        let acts = [
            // 09:40 -> 11:15 (20m in h9, 60m in h10, 15m in h11)
            act(1, h9 + 40 * 60, h11 + 15 * 60, app: "Xcode"),
            // Overlapping activity in h10 (10:15 -> 10:45) + Chrome site in h9 (09:00 -> 09:30)
            act(2, h10 + 15 * 60, h10 + 45 * 60, app: "Mail"),
            act(3, h9, h9 + 30 * 60, app: "Google Chrome", title: "Tokie repo", domain: "github.com"),
            // Idle activity in h12 must be ignored
            act(4, 12 * 3600, 12 * 3600 + 1800, app: "Xcode", idle: true),
        ]
        let out = HourlyDayUsage.compute(days: [day], activities: acts)
        #expect(out.count == 1)
        let d = out[0]
        #expect(d.hours.count == 24)
        #expect(d.hours[9].totalSeconds == 3000)
        #expect(d.hours[10].totalSeconds == 3600)
        let h10Sum = d.hours[10].slices.reduce(0) { $0 + $1.seconds }
        #expect(abs(h10Sum - 3600) < 0.001)
        #expect(d.hours[11].totalSeconds == 900)
        #expect(d.hours[12].totalSeconds == 0)

        let gh = d.hours[9].slices.first { $0.key == .site("github.com") }
        #expect(gh?.matches(.site("github.com")) == true)
        #expect(gh?.matches(.app("Google Chrome")) == true)
        #expect(gh?.matches(.app("Xcode")) == false)
    }
}

@Suite struct FormattingTests {
    @Test func compactDurations() {
        #expect(DurationFormat.compact(0) == "0m")
        #expect(DurationFormat.compact(12) == "<1m")
        #expect(DurationFormat.compact(45) == "1m")
        #expect(DurationFormat.compact(45 * 60) == "45m")
        #expect(DurationFormat.compact(2 * 3600) == "2h")
        #expect(DurationFormat.compact(3 * 3600 + 41 * 60) == "3h 41m")
    }
}

@Suite struct RecorderExclusionTests {
    private func sample(_ app: String, title: String?) -> ActivitySample {
        ActivitySample(appKey: app, bundleId: app, executablePath: nil, appName: app, title: title, path: nil)
    }

    @Test func redactedWindowStaysOneRowAndLosesNoTime() throws {
        let store = try makeStore()
        try store.addExclusion(try #require(Rule.exclusion(.title, "Bank", action: .redactTitle)))
        let rec = try ActivityRecorder(store: store)
        let t0 = Date(unix: 1_000_000)
        // Slightly under a second apart, as the helper's timer can be.
        for i in 0...100 { try rec.observe(sample("Safari", title: "My Bank"), at: t0.addingTimeInterval(Double(i) * 0.95)) }
        try rec.close(at: t0.addingTimeInterval(95))
        let rows = try store.activities(from: t0.addingTimeInterval(-10), to: t0.addingTimeInterval(200))
        #expect(rows.count == 1)
        #expect(abs(rows.reduce(0) { $0 + $1.duration } - 95) < 0.001)
        #expect(rows.allSatisfy { $0.title == nil })
    }

    @Test func newExclusionAppliesToTheWindowInFront() throws {
        let store = try makeStore()
        let rec = try ActivityRecorder(store: store)
        let t0 = Date(unix: 1_000_000)
        for i in 0...10 { try rec.observe(sample("Diary", title: "Secret"), at: t0.addingTimeInterval(Double(i))) }
        let rule = try store.addExclusion(try #require(Rule.exclusion(.app, "diary")))
        try rec.reloadRules()
        for i in 11...60 { try rec.observe(sample("Diary", title: "Secret"), at: t0.addingTimeInterval(Double(i))) }
        #expect(rec.currentSample == nil)
        try rec.close(at: t0.addingTimeInterval(60))
        func rows() throws -> [Activity] { try store.activities(from: t0.addingTimeInterval(-10), to: t0.addingTimeInterval(200)) }
        // What was saved before the exclusion stays until its history is removed too.
        #expect(try rows().allSatisfy { $0.endAt <= t0.unix + 10 })
        try BatchReclassifier.applyExclusionToHistory(rule, store.db)
        #expect(try rows().isEmpty)
    }

    @Test func unrelatedRuleChangeKeepsTheCurrentRow() throws {
        let store = try makeStore()
        let rec = try ActivityRecorder(store: store)
        let t0 = Date(unix: 1_000_000)
        for i in 0...40 {
            try rec.observe(sample("Xcode", title: "A"), at: t0.addingTimeInterval(Double(i)))
            if i == 20 {
                try store.addExclusion(try #require(Rule.exclusion(.app, "Mail")))
                try rec.reloadRules()
            }
        }
        try rec.close(at: t0.addingTimeInterval(40))
        let rows = try store.activities(from: t0.addingTimeInterval(-10), to: t0.addingTimeInterval(200))
        #expect(rows.count == 1 && rows.first?.duration == 40)
    }

    @Test func siteExclusionCoversSubdomainsOnly() throws {
        let rule = try #require(Rule.exclusion(.site, "https://www.Example.com/login"))
        #expect(rule.exclusionKind == .site && rule.exclusionSummary == "example.com")
        let e = RuleEngine(rules: [rule])
        #expect(e.exclusion(for: ctx(path: "https://example.com/a")) == .drop)
        #expect(e.exclusion(for: ctx(path: "https://mail.example.com/")) == .drop)
        #expect(e.exclusion(for: ctx(path: "https://notexample.com/")) == nil)
        #expect(e.exclusion(for: ctx(path: nil)) == nil)
        #expect(Rule.exclusion(.site, "not a site") == nil)
        #expect(Rule.exclusion(.app, "  ") == nil)
    }

    @Test func addingTheSameExclusionTwiceTurnsItBackOn() throws {
        let store = try makeStore()
        var first = try store.addExclusion(try #require(Rule.exclusion(.app, "Diary")))
        first.isEnabled = false
        try store.save(first)
        try store.addExclusion(try #require(Rule.exclusion(.app, "diary")))
        let all = try store.exclusions()
        #expect(all.count == 1 && all[0].isEnabled)
    }

    @Test func defaultExclusionsReadWellInAList() throws {
        let store = try makeStore()
        try SampleData.seedDefaultExclusionsIfEmpty(store)
        #expect(try store.exclusions().map(\.exclusionSummary)
            == ["1Password, Bitwarden, Passwords, KeePassXC", "Titles containing “Bank”"])
    }

    @Test func pauseSurvivesARestartUntilItRunsOut() throws {
        let store = try makeStore()
        #expect(store.pauseState() == nil)
        try store.savePauseState(PauseState(until: 1000))
        #expect(store.pauseState(now: Date(unix: 999)) == PauseState(until: 1000))
        #expect(store.pauseState(now: Date(unix: 1000)) == nil)
        try store.savePauseState(PauseState(until: nil))
        #expect(store.pauseState() == PauseState(until: nil))
        try store.savePauseState(nil)
        #expect(store.pauseState() == nil)
    }
}

@Suite struct PeriodTests {
    private func calendar(_ tz: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: tz)!
        return c
    }

    private func date(_ c: Calendar, _ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date {
        c.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    @Test func previousPeriodStopsAtTheSameMoment() {
        let c = calendar("UTC")
        let week = DayRange(start: date(c, 2026, 12, 21), end: date(c, 2026, 12, 28))
        #expect(week.previous(by: .weekOfYear, now: date(c, 2026, 12, 22, 13), calendar: c)
            == DayRange(start: date(c, 2026, 12, 14), end: date(c, 2026, 12, 15, 13)))
        #expect(week.previous(by: .weekOfYear, now: date(c, 2027, 1, 5), calendar: c)
            == DayRange(start: date(c, 2026, 12, 14), end: week.start))
        #expect(week.previous(by: .weekOfYear, now: date(c, 2026, 12, 1), calendar: c) == nil)
        // March 31 has no counterpart in February: compare with the whole month.
        let march = DayRange.month(containing: date(c, 2027, 3, 31), calendar: c)
        #expect(march.previous(by: .month, now: date(c, 2027, 3, 31, 12), calendar: c)
            == DayRange(start: date(c, 2027, 2, 1), end: date(c, 2027, 2, 28, 12)))
    }

    @Test func hoursFollowTheClockAcrossDaylightSaving() {
        let c = calendar("America/New_York")
        for (day, repeated, skipped) in [(date(c, 2026, 3, 8), nil, 2), (date(c, 2026, 11, 1), 1, nil)] as [(Date, Int?, Int?)] {
            let range = DayRange.day(containing: day, calendar: c)
            let noon = c.date(bySettingHour: 12, minute: 0, second: 0, of: day)!.unix
            let a = Activity(id: 1, startAt: noon, endAt: noon + 600, appKey: "x", appName: "X")
            let out = HourlyDayUsage.compute(days: [range], activities: [a], calendar: c)[0]
            #expect(out.hours.count == 24)
            #expect(out.hours[12].totalSeconds == 600)
            #expect(out.hours.reduce(0) { $0 + $1.totalSeconds } == 600)
            #expect(out.hours.first?.startAt == range.start.unix && out.hours.last?.endAt == range.end.unix)
            for h in out.hours {
                #expect(h.endAt - h.startAt == (h.hour == repeated ? 7200 : h.hour == skipped ? 0 : 3600))
            }
        }
    }

    @Test func searchFindsNamesTitlesAndSitesOnce() {
        let day = DayRange(start: Date(unix: 0), end: Date(unix: 86400))
        let acts = [
            Activity(id: 1, startAt: 0, endAt: 600, appKey: "f", bundleId: "com.figma.Desktop", appName: "Figma", title: "Acme — Dashboard"),
            Activity(id: 2, startAt: 300, endAt: 900, appKey: "c", appName: "Chrome", title: "ACME-212", path: "https://linear.app/acme", domain: "linear.app"),
            Activity(id: 3, startAt: 900, endAt: 1000, appKey: "x", appName: "Xcode", title: "main.swift"),
            Activity(id: 4, startAt: 1000, endAt: 1100, appKey: "c", appName: "Chrome", title: PrivacyConstants.privateTitle),
        ]
        let report = UsageReport.compute(range: day, activities: acts)
        #expect(report.bundleIds["Figma"] == "com.figma.Desktop")
        func search(_ q: String) -> ActivitySearch { ActivitySearch.run(q, range: day, activities: acts, report: report) }
        let acme = search(" acme ")
        #expect(acme.seconds == 900)
        #expect(acme.items.isEmpty)
        #expect(acme.windows.map(\.title) == ["ACME-212", "Acme — Dashboard"])
        #expect(search("linear").items.map(\.key) == [.site("linear.app")])
        #expect(search("chrome").seconds == 700)
        #expect(search("private").isEmpty && search("  ").isEmpty)
    }
}
