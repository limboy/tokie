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
        try SampleData.seedDemoWeek(store, endingOn: Date(unix: 1_796_688_000))
        // Shuffle rule priorities to make sure order matters.
        let rules = try store.rules().filter { !$0.isExclusion }
        for (i, var r) in rules.reversed().enumerated() { r.priority = i + 1; try store.save(r) }
        try BatchReclassifier.reclassify(store.db)
        let engine = RuleEngine(rules: try store.rules())
        let all = try store.activities(from: Date(unix: 0), to: Date(unix: 2_000_000_000))
        #expect(!all.isEmpty)
        #expect(all.contains { $0.title == nil || $0.path == nil })
        for a in all { #expect(a.projectId == engine.classify(a.ruleContext)) }
    }

    @Test func lockedRowsAreKept() throws {
        let store = try makeStore()
        try SampleData.seedDemoWeek(store, endingOn: Date(unix: 1_796_688_000))
        let a = try #require(try store.activities(from: Date(unix: 0), to: Date(unix: 2_000_000_000)).first)
        let leisure = try #require(try store.projects().first { $0.title == "Leisure" }?.id)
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

@Suite struct ReportTests {
    func act(_ id: Int64, _ s: Double, _ e: Double, project: Int64?) -> Activity {
        Activity(id: id, startAt: s, endAt: e, appKey: "a", appName: "A", projectId: project)
    }

    @Test func entriesWinOverlapAndNothingDoubleCounts() {
        let range = DayRange(start: Date(unix: 0), end: Date(unix: 86400))
        let acts = [act(1, 1000, 1900, project: 1), act(2, 1900, 2800, project: 1)]
        let entry = TaskEntry(id: 1, deviceId: 1, startAt: 1500, endAt: 3000, title: "x", projectId: 2, source: .manualEntry)
        let tree = ProjectTree([Project(id: 1, title: "One", productivityScore: 1.0), Project(id: 2, title: "Two", productivityScore: 0.0)])
        let r = ReportQueryService.compute(range: range, activities: acts, entries: [entry], tree: tree)
        #expect(r.trackedSeconds == 1800)
        #expect(r.loggedSeconds == 1500)
        #expect(r.totalSeconds == 2000)
        #expect(r.byProject[1] == 500)
        #expect(r.byProject[2] == 1500)
        #expect(r.productivityScore == 25)
    }

    @Test func crossMidnightIsClipped() {
        let day = DayRange(start: Date(unix: 86400), end: Date(unix: 172800))
        let a = act(1, 86400 - 300, 86400 + 300, project: nil)
        let r = ReportQueryService.compute(range: day, activities: [a], entries: [], tree: ProjectTree([]))
        #expect(r.trackedSeconds == 300)
        #expect(r.productivityScore == nil)
    }

    @Test func runningTimerCountsToNow() {
        let range = DayRange(start: Date(unix: 0), end: Date(unix: 86400))
        let e = TaskEntry(id: 1, deviceId: 1, startAt: 1000, endAt: 1030, title: "t", source: .manualTimer, isRunning: true)
        let r = ReportQueryService.compute(range: range, activities: [], entries: [e], tree: ProjectTree([]), now: Date(unix: 4600))
        #expect(r.loggedSeconds == 3600)
    }
}

@Suite struct ClustererTests {
    func act(_ id: Int64, _ s: Double, _ e: Double, _ p: Int64?, app: String = "Xcode") -> Activity {
        Activity(id: id, startAt: s, endAt: e, appKey: app, appName: app, title: app, projectId: p)
    }

    @Test func absorbsShortInterruptions() {
        let acts = [act(1, 0, 600, 1), act(2, 600, 640, nil, app: "Slack"), act(3, 640, 1500, 1)]
        let blocks = BlockClusterer().cluster(activities: acts, entries: [])
        #expect(blocks.count == 1)
        #expect(blocks[0].startAt == 0 && blocks[0].endAt == 1500)
        #expect(blocks[0].dominantProjectId == 1)
    }

    @Test func longInterruptionSplits() {
        let acts = [act(1, 0, 600, 1), act(2, 600, 800, 2, app: "Figma"), act(3, 800, 1400, 1)]
        let blocks = BlockClusterer().cluster(activities: acts, entries: [])
        #expect(blocks.count == 2)
        #expect(blocks.allSatisfy { $0.dominantProjectId == 1 })
    }

    @Test func belowMinimumIsDropped() {
        #expect(BlockClusterer().cluster(activities: [act(1, 0, 200, 1)], entries: []).isEmpty)
    }

    @Test func uninformativeUncategorizedBlockIsDropped() {
        // Private Chrome window plus apps with no window titles: nothing to review.
        let acts = [Activity(id: 1, startAt: 0, endAt: 360, appKey: "c", appName: "Google Chrome", title: PrivacyConstants.privateTitle),
                    Activity(id: 2, startAt: 360, endAt: 480, appKey: "t", appName: "Tokie"),
                    Activity(id: 3, startAt: 480, endAt: 540, appKey: "f", appName: "Finder")]
        #expect(BlockClusterer().cluster(activities: acts, entries: []).isEmpty)
    }

    @Test func uncategorizedBlockWithTitlesIsKept() {
        let acts = [Activity(id: 1, startAt: 0, endAt: 600, appKey: "p", appName: "Preview", title: "invoice.pdf")]
        let blocks = BlockClusterer().cluster(activities: acts, entries: [])
        #expect(blocks.count == 1)
        #expect(blocks[0].dominantProjectId == nil)
    }

    @Test func coveredTimeIsExcluded() {
        let e = TaskEntry(id: 1, deviceId: 1, startAt: 0, endAt: 1500, title: "done", source: .manualEntry)
        #expect(BlockClusterer().cluster(activities: [act(1, 0, 1500, 1)], entries: [e]).isEmpty)
    }
}

@Suite struct RedactorTests {
    @Test func stripsQueryAndFragment() {
        #expect(PromptRedactor.stripURL("https://x.com/a?token=secret#frag") == "https://x.com/a")
        #expect(PromptRedactor.stripURL(NSHomeDirectory() + "/Projects/a.swift") == "~/Projects/a.swift")
    }

    @Test func privateNeverReachesPrompt() {
        let block = SuggestedBlock(startAt: 0, endAt: 1000, dominantProjectId: nil, confidence: 1, breakdown: [], activityIds: [])
        let acts = [Activity(id: 1, startAt: 0, endAt: 500, appKey: "s", appName: "Safari", title: "Private"),
                    Activity(id: 2, startAt: 500, endAt: 1000, appKey: "s", appName: "Safari", title: "Docs",
                             path: "https://site.dev/p?session=abc", domain: "site.dev")]
        let text = PromptRedactor.context(block: block, activities: acts, events: [], tree: ProjectTree([]), strict: false)
        #expect(!text.contains("session=abc"))
        #expect(text.contains("Private browsing"))
        let strict = PromptRedactor.context(block: block, activities: acts, events: [], tree: ProjectTree([]), strict: true)
        #expect(!strict.contains("Docs"))
    }

    @Test func parsesModelJSON() throws {
        let s = try AISummaryService.parse("Sure:\n{\"title\": \"Fix bug\", \"notes\": \"n\", \"suggested_project_id\": 4}")
        #expect(s.title == "Fix bug" && s.suggestedProjectId == 4)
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
