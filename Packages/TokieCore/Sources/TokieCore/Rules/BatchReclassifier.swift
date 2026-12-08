import Foundation
import GRDB

/// Recomputes `project_id` for every unlocked activity against the full rule list (§5.4).
///
/// Context-only rule lists are evaluated once per distinct `(application, title, path, profile)` tuple and
/// written back with a null-safe `IS` join. If any rule uses a time field, rows are evaluated one by one.
public enum BatchReclassifier {
    public struct Result: Sendable { public var tuples: Int; public var rowsChanged: Int }

    @discardableResult
    public static func reclassify(_ manager: DatabaseManager) throws -> Result {
        let rules = try manager.read { try Rule.order(Column("priority"), Column("id")).fetchAll($0) }
        let engine = RuleEngine(rules: rules)
        if engine.usesTimeFields { return try perRow(manager, engine) }

        return try manager.write { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT DISTINCT a.application_id, a.title_id, a.path_id, a.browser_profile,
                       ap.app_key, ap.bundle_id, ap.display_name, t.value AS title, p.value AS path, p.domain AS domain
                FROM app_activities a
                JOIN applications ap ON ap.id = a.application_id
                LEFT JOIN titles t ON t.id = a.title_id
                LEFT JOIN paths p ON p.id = a.path_id
                WHERE a.is_project_locked = 0
                """)
            try db.execute(sql: """
                CREATE TEMP TABLE IF NOT EXISTS tmp_tuple_project (
                    application_id INTEGER NOT NULL, title_id INTEGER, path_id INTEGER, browser_profile TEXT, project_id INTEGER)
                """)
            try db.execute(sql: "DELETE FROM tmp_tuple_project")
            let insert = try db.makeStatement(sql: "INSERT INTO tmp_tuple_project VALUES (?, ?, ?, ?, ?)")
            for row in rows {
                let ctx = RuleContext(appKey: row["app_key"], bundleId: row["bundle_id"], appName: row["display_name"],
                                      title: row["title"], path: row["path"], domain: row["domain"],
                                      browserProfile: row["browser_profile"], timestamp: 0, tzOffsetSeconds: 0)
                let pid = engine.classify(ctx)
                try insert.execute(arguments: [row["application_id"] as Int64, row["title_id"] as Int64?, row["path_id"] as Int64?,
                                               row["browser_profile"] as String?, pid])
            }
            try db.execute(sql: """
                UPDATE app_activities AS a SET project_id = t.project_id
                FROM tmp_tuple_project AS t
                WHERE a.is_project_locked = 0
                  AND a.application_id = t.application_id
                  AND a.title_id IS t.title_id
                  AND a.path_id IS t.path_id
                  AND a.browser_profile IS t.browser_profile
                  AND a.project_id IS NOT t.project_id
                """)
            let changed = db.changesCount
            try db.execute(sql: "DROP TABLE tmp_tuple_project")
            return Result(tuples: rows.count, rowsChanged: changed)
        }
    }

    static func perRow(_ manager: DatabaseManager, _ engine: RuleEngine) throws -> Result {
        try manager.write { db in
            let acts = try Activity.fetchAll(db, sql: TokieStore.activitySelect + " WHERE a.is_project_locked = 0")
            let update = try db.makeStatement(sql: "UPDATE app_activities SET project_id = ? WHERE id = ?")
            var changed = 0
            for a in acts {
                let pid = engine.classify(a.ruleContext)
                if pid != a.projectId {
                    try update.execute(arguments: [pid, a.id])
                    changed += 1
                }
            }
            return Result(tuples: acts.count, rowsChanged: changed)
        }
    }

    /// Retroactively apply an exclusion rule (§4.4): `drop` deletes matching rows, `redact_title` clears title/path.
    @discardableResult
    public static func applyExclusionToHistory(_ rule: Rule, _ manager: DatabaseManager) throws -> Int {
        guard rule.isExclusion, let action = rule.exclusionAction else { return 0 }
        return try manager.write { db in
            let acts = try Activity.fetchAll(db, sql: TokieStore.activitySelect)
            let ids = acts.filter { RuleEngine.matches(rule: rule, $0.ruleContext) }.map(\.id)
            for chunk in stride(from: 0, to: ids.count, by: 500) {
                let slice = ids[chunk..<min(ids.count, chunk + 500)].map(String.init).joined(separator: ",")
                switch action {
                case .drop: try db.execute(sql: "DELETE FROM app_activities WHERE id IN (\(slice))")
                case .redactTitle: try db.execute(sql: "UPDATE app_activities SET title_id = NULL, path_id = NULL WHERE id IN (\(slice))")
                }
            }
            return ids.count
        }
    }
}

/// Removes dictionary strings no activity references any more (§4.4). Run only inside TokieHelper,
/// serialized with the recorder, after invalidating its caches.
public enum DictionaryGC {
    @discardableResult
    public static func run(_ manager: DatabaseManager) throws -> (titles: Int, paths: Int) {
        let result = try manager.write { db -> (Int, Int) in
            try db.execute(sql: "DELETE FROM titles WHERE id NOT IN (SELECT title_id FROM app_activities WHERE title_id IS NOT NULL)")
            let t = db.changesCount
            try db.execute(sql: "DELETE FROM paths WHERE id NOT IN (SELECT path_id FROM app_activities WHERE path_id IS NOT NULL)")
            return (t, db.changesCount)
        }
        try manager.writer.writeWithoutTransaction { db in try db.execute(sql: "PRAGMA incremental_vacuum") }
        return result
    }

    /// Deletes raw activity older than the retention window. Time entries are never touched.
    @discardableResult
    public static func applyRetention(days: Int?, _ manager: DatabaseManager, now: Date = Date()) throws -> Int {
        guard let days, days > 0 else { return 0 }
        let cutoff = now.addingTimeInterval(-Double(days) * 86400).unix
        return try manager.write { db in
            try db.execute(sql: "DELETE FROM app_activities WHERE end_at < ?", arguments: [cutoff])
            return db.changesCount
        }
    }
}
