import Foundation
import GRDB

/// Typed queries over `tokie.sqlite` shared by the app, the helper and the CLI.
public struct TokieStore: Sendable {
    public let db: DatabaseManager

    public init(_ db: DatabaseManager) { self.db = db }

    // MARK: Devices

    /// The row for this Mac, created on first use.
    public func currentDeviceId() throws -> Int64 {
        if let id = try db.read({ try Int64.fetchOne($0, sql: "SELECT id FROM devices WHERE is_current_device = 1 LIMIT 1") }) {
            return id
        }
        return try db.write { db in
            if let id = try Int64.fetchOne(db, sql: "SELECT id FROM devices WHERE is_current_device = 1 LIMIT 1") { return id }
            var d = Device(id: nil, uuid: UUID().uuidString, name: Host.current().localizedName ?? "This Mac",
                           platform: "macos", isCurrentDevice: true, lastSeenAt: Date().unix)
            try d.insert(db)
            return d.id!
        }
    }

    // MARK: Projects

    public func projects() throws -> [Project] {
        try db.read { try Project.order(Column("sort_order"), Column("id")).fetchAll($0) }
    }

    public func projectTree() throws -> ProjectTree { ProjectTree(try projects()) }

    @discardableResult
    public func save(_ project: Project) throws -> Project {
        var p = project
        p.updatedAt = Date().unix
        try db.write { db in
            if p.id == nil {
                let maxOrder = try Int.fetchOne(db, sql: "SELECT COALESCE(MAX(sort_order), -1) FROM projects WHERE parent_id IS ?", arguments: [p.parentId]) ?? -1
                p.sortOrder = maxOrder + 1
                try p.insert(db)
            } else {
                try p.update(db)
            }
        }
        return p
    }

    public func deleteProject(_ id: Int64) throws {
        _ = try db.write { try Project.deleteOne($0, key: id) }
    }

    /// Moves a project one slot up or down among its siblings.
    public func moveProject(_ id: Int64, by delta: Int) throws {
        try db.write { db in
            guard let p = try Project.fetchOne(db, key: id) else { return }
            var siblings = try Project.filter(Column("parent_id") == p.parentId).order(Column("sort_order"), Column("id")).fetchAll(db)
            guard let idx = siblings.firstIndex(where: { $0.id == id }) else { return }
            let target = max(0, min(siblings.count - 1, idx + delta))
            guard target != idx else { return }
            let item = siblings.remove(at: idx)
            siblings.insert(item, at: target)
            for (i, var s) in siblings.enumerated() where s.sortOrder != i {
                s.sortOrder = i
                s.updatedAt = Date().unix
                try s.update(db)
            }
        }
    }

    public func projectByName(_ name: String) throws -> Project? {
        let all = try projects()
        let tree = ProjectTree(all)
        let lower = name.lowercased()
        return all.first { $0.title.lowercased() == lower }
            ?? all.first { tree.displayName($0.id).lowercased() == lower || tree.path($0.id).lowercased() == lower }
    }

    // MARK: Rules

    public func rules() throws -> [Rule] {
        try db.read { try Rule.order(Column("priority"), Column("id")).fetchAll($0) }
    }

    @discardableResult
    public func save(_ rule: Rule) throws -> Rule {
        var r = rule
        r.updatedAt = Date().unix
        try db.write { db in
            if r.id == nil {
                if r.priority == 0 {
                    r.priority = (try Int.fetchOne(db, sql: "SELECT COALESCE(MAX(priority), 0) FROM rules WHERE is_exclusion = ?", arguments: [r.isExclusion]) ?? 0) + 1
                }
                try r.insert(db)
            } else {
                try r.update(db)
            }
        }
        return r
    }

    public func deleteRule(_ id: Int64) throws {
        _ = try db.write { try Rule.deleteOne($0, key: id) }
    }

    /// Swap priorities so the rule moves one slot in global evaluation order.
    public func moveRule(_ id: Int64, by delta: Int) throws {
        try db.write { db in
            guard let r = try Rule.fetchOne(db, key: id) else { return }
            var list = try Rule.filter(Column("is_exclusion") == r.isExclusion).order(Column("priority"), Column("id")).fetchAll(db)
            guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
            let target = max(0, min(list.count - 1, idx + delta))
            guard target != idx else { return }
            let item = list.remove(at: idx)
            list.insert(item, at: target)
            for (i, var x) in list.enumerated() where x.priority != i + 1 {
                x.priority = i + 1
                x.updatedAt = Date().unix
                try x.update(db)
            }
        }
    }

    /// Privacy exclusions only, in evaluation order.
    public func exclusions() throws -> [Rule] { try rules().filter(\.isExclusion) }

    /// Add an exclusion, or switch an identical one back on instead of duplicating it.
    @discardableResult
    public func addExclusion(_ rule: Rule) throws -> Rule {
        if var same = try exclusions().first(where: { $0.hasSameEffect(as: rule) }) {
            guard !same.isEnabled else { return same }
            same.isEnabled = true
            return try save(same)
        }
        return try save(rule)
    }

    /// Names of every app seen so far, for picking one to exclude.
    public func applicationNames() throws -> [String] {
        try db.read { try String.fetchAll($0, sql: "SELECT DISTINCT display_name FROM applications ORDER BY display_name COLLATE NOCASE") }
    }

    // MARK: Activities

    static let activitySelect = """
        SELECT a.id, a.start_at, a.end_at, a.tz_offset_seconds, a.application_id, a.title_id, a.path_id,
               a.browser_profile, a.project_id, a.is_project_locked, a.is_idle, a.source,
               ap.app_key, ap.bundle_id, ap.display_name, t.value AS title, p.value AS path, p.domain AS domain
        FROM app_activities a
        JOIN applications ap ON ap.id = a.application_id
        LEFT JOIN titles t ON t.id = a.title_id
        LEFT JOIN paths p ON p.id = a.path_id
        """

    /// Activities overlapping `[from, to)`. Rows are at most 900 s long, so the index range stays bounded (§4.3).
    public func activities(from: Date, to: Date, includeIdle: Bool = false) throws -> [Activity] {
        try db.read { db in
            try Activity.fetchAll(db, sql: Self.activitySelect + """
                 WHERE a.start_at >= ? AND a.start_at < ? AND a.end_at > ? \(includeIdle ? "" : "AND a.is_idle = 0")
                 ORDER BY a.start_at
                """, arguments: [from.unix - 900, to.unix, from.unix])
        }
    }

    public func latestActivity() throws -> Activity? {
        try db.read { db in
            try Activity.fetchOne(db, sql: Self.activitySelect + " ORDER BY a.end_at DESC LIMIT 1")
        }
    }

    /// Manually assign activities to a project and lock them against rule recalculation.
    public func assign(activityIds: [Int64], to projectId: Int64?) throws {
        guard !activityIds.isEmpty else { return }
        try db.write { db in
            try db.execute(sql: "UPDATE app_activities SET project_id = ?, is_project_locked = 1 WHERE id IN (\(activityIds.map { _ in "?" }.joined(separator: ",")))",
                           arguments: StatementArguments([projectId as (any DatabaseValueConvertible)?] + activityIds.map { $0 as (any DatabaseValueConvertible)? }))
        }
    }

    public func unlock(activityIds: [Int64]) throws {
        guard !activityIds.isEmpty else { return }
        try db.write { db in
            try db.execute(sql: "UPDATE app_activities SET is_project_locked = 0 WHERE id IN (\(activityIds.map { String($0) }.joined(separator: ",")))")
        }
    }

    // MARK: Task entries

    public func entries(from: Date, to: Date) throws -> [TaskEntry] {
        try db.read { db in
            // No 900 s trimming here: entries can be hours long (§4.3).
            try TaskEntry.fetchAll(db, sql: """
                SELECT * FROM task_entries
                WHERE start_at < ? AND (end_at > ? OR is_running = 1)
                ORDER BY start_at
                """, arguments: [to.unix, from.unix])
        }
    }

    public func entry(id: Int64) throws -> TaskEntry? {
        try db.read { try TaskEntry.fetchOne($0, key: id) }
    }

    @discardableResult
    public func save(_ entry: TaskEntry) throws -> TaskEntry {
        var e = entry
        e.updatedAt = Date().unix
        try db.write { db in
            if e.id == nil { try e.insert(db) } else { try e.update(db) }
        }
        return e
    }

    public func deleteEntry(_ id: Int64) throws {
        _ = try db.write { try TaskEntry.deleteOne($0, key: id) }
    }

    /// Tokie no longer has manual timers. Rows left running by older builds are closed
    /// at their last heartbeat so they stop growing. Returns the number of rows closed.
    @discardableResult
    public func closeLegacyRunningEntries() throws -> Int {
        try db.write { db in
            try db.execute(sql: "UPDATE task_entries SET is_running = 0, updated_at = ? WHERE is_running = 1", arguments: [Date().unix])
            return db.changesCount
        }
    }

    // MARK: Metadata / settings

    public func metadata(_ key: String) throws -> String? {
        try db.read { try String.fetchOne($0, sql: "SELECT value FROM app_metadata WHERE key = ?", arguments: [key]) }
    }

    public func setMetadata(_ key: String, _ value: String?) throws {
        try db.write { db in
            if let value {
                try db.execute(sql: "INSERT INTO app_metadata(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                               arguments: [key, value])
            } else {
                try db.execute(sql: "DELETE FROM app_metadata WHERE key = ?", arguments: [key])
            }
        }
    }

    /// The pause in effect, so a helper restart (reboot, update) doesn't silently resume tracking.
    /// A timed pause that has run out counts as not paused.
    public func pauseState(now: Date = Date()) -> PauseState? {
        guard let json = try? metadata(PauseState.metadataKey),
              let p = try? JSONDecoder().decode(PauseState.self, from: Data(json.utf8)) else { return nil }
        if let until = p.until, until <= now.unix { return nil }
        return p
    }

    public func savePauseState(_ p: PauseState?) throws {
        let json = try p.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        try setMetadata(PauseState.metadataKey, json)
    }

    public func settings() -> TokieSettings {
        guard let json = try? metadata(TokieSettings.metadataKey),
              let s = try? JSONDecoder().decode(TokieSettings.self, from: Data(json.utf8)) else { return TokieSettings() }
        return s
    }

    public func saveSettings(_ s: TokieSettings) throws {
        let data = try JSONEncoder().encode(s)
        try setMetadata(TokieSettings.metadataKey, String(decoding: data, as: UTF8.self))
    }

    // MARK: App & website colors

    /// Load stored color assignments so `UsageKey.colorHex` matches every other process.
    public func loadUsageColors() {
        guard let json = try? metadata(UsagePalette.metadataKey),
              let map = try? JSONDecoder().decode([String: Int].self, from: Data(json.utf8)) else { return }
        UsagePalette.apply(map)
    }

    /// Assign colors to names that don't have one yet (most important first) and store them.
    /// Cheap when nothing is new; read-only databases keep the in-memory assignment only.
    public func assignUsageColors(_ names: [String]) {
        let known = UsagePalette.current
        guard names.contains(where: { known[$0.lowercased()] == nil }) else { return }
        let merged: [String: Int]? = try? db.write { db in
            // Re-read inside the transaction so the app and the helper never overwrite each other's slots.
            let json = try String.fetchOne(db, sql: "SELECT value FROM app_metadata WHERE key = ?",
                                           arguments: [UsagePalette.metadataKey])
            let stored = json.flatMap { try? JSONDecoder().decode([String: Int].self, from: Data($0.utf8)) } ?? [:]
            let map = UsagePalette.assigning(names, to: stored)
            if map != stored {
                let data = try JSONEncoder().encode(map)
                try db.execute(sql: "INSERT INTO app_metadata(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                               arguments: [UsagePalette.metadataKey, String(decoding: data, as: UTF8.self)])
            }
            return map
        }
        UsagePalette.apply(merged ?? UsagePalette.assigning(names, to: known))
    }
}

/// Tracking is paused, until a moment or until resumed.
public struct PauseState: Codable, Sendable, Equatable {
    static let metadataKey = "pause"
    public var until: Double?
    public init(until: Double?) { self.until = until }
}

/// Preferences shared by the app and the helper (stored in `app_metadata`).
public struct TokieSettings: Codable, Sendable, Equatable {
    public static let metadataKey = "settings"

    public var idleThresholdMinutes: Int = 5
    public var detectCalls: Bool = true
    public var failClosedPrivateWindows: Bool = true
    public var readFirefoxAddressBar: Bool = false
    /// nil = forever
    public var retentionDays: Int? = nil

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TokieSettings()
        idleThresholdMinutes = (try? c.decode(Int.self, forKey: .idleThresholdMinutes)) ?? d.idleThresholdMinutes
        detectCalls = (try? c.decode(Bool.self, forKey: .detectCalls)) ?? d.detectCalls
        failClosedPrivateWindows = (try? c.decode(Bool.self, forKey: .failClosedPrivateWindows)) ?? d.failClosedPrivateWindows
        readFirefoxAddressBar = (try? c.decode(Bool.self, forKey: .readFirefoxAddressBar)) ?? d.readFirefoxAddressBar
        retentionDays = try? c.decode(Int.self, forKey: .retentionDays)
    }
}
