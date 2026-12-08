import Foundation
import GRDB

public enum DatabaseRole: Sendable {
    /// TokieHelper: creates the database, sets file-level pragmas, runs migrations.
    case helper
    /// Tokie.app: reads and writes user edits (projects, rules, entries).
    case app
    /// `tokie` CLI: read-only unless `writable` (MCP write tools).
    case cli(writable: Bool)
}

public enum DatabaseError: Error, LocalizedError {
    case schemaTooNew(found: Int, supported: Int)
    case readOnly

    public var errorDescription: String? {
        switch self {
        case let .schemaTooNew(found, supported):
            return "The database uses schema v\(found) but this build only understands v\(supported). Update Tokie or restart TokieHelper."
        case .readOnly:
            return "The database is open read-only."
        }
    }
}

/// The only way any Tokie process opens `tokie.sqlite` (§4.1): every connection gets the same
/// per-connection pragmas, and the schema version gate is applied before anything else.
public final class DatabaseManager: Sendable {
    public static let supportedSchemaVersion = 1

    public let writer: any DatabaseWriter
    /// True when the schema on disk is newer than this binary understands, or the role is read-only.
    public let isReadOnly: Bool
    public let path: String

    public convenience init(role: DatabaseRole) throws {
        try TokiePaths.ensureSupportDirectory()
        try self.init(path: TokiePaths.databaseURL.path, role: role)
    }

    public init(path: String, role: DatabaseRole) throws {
        self.path = path
        var config = Configuration()
        config.foreignKeysEnabled = true
        config.busyMode = .timeout(5)
        config.label = "tokie"
        let wantsReadOnly: Bool
        if case let .cli(writable) = role { wantsReadOnly = !writable } else { wantsReadOnly = false }
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
            try db.execute(sql: "PRAGMA busy_timeout = 5000")
            try db.execute(sql: "PRAGMA synchronous = NORMAL")
        }

        let exists = FileManager.default.fileExists(atPath: path)
        if !exists {
            // File-level pragmas must be set before the first table is created.
            let q = try DatabaseQueue(path: path)
            try q.writeWithoutTransaction { db in
                try db.execute(sql: "PRAGMA auto_vacuum = INCREMENTAL")
                try db.execute(sql: "PRAGMA journal_mode = WAL")
            }
            try q.close()
        }

        let pool = try DatabasePool(path: path, configuration: config)
        let onDisk = try pool.read { db in try Int.fetchOne(db, sql: "PRAGMA user_version") ?? 0 }
        if onDisk > Self.supportedSchemaVersion {
            // Version gate: never write to a schema we do not understand.
            try pool.close()
            var ro = config
            ro.readonly = true
            self.writer = try DatabasePool(path: path, configuration: ro)
            self.isReadOnly = true
            return
        }
        if onDisk < Self.supportedSchemaVersion {
            // Only writable roles migrate. In practice TokieHelper gets here first; the app migrates
            // too so that a fresh install works even before the helper has been approved.
            if !wantsReadOnly {
                var migrator = DatabaseMigrator()
                Schema.registerMigrations(&migrator)
                try migrator.migrate(pool)
            }
        }
        if wantsReadOnly {
            try pool.close()
            var ro = config
            ro.readonly = true
            self.writer = try DatabasePool(path: path, configuration: ro)
            self.isReadOnly = true
        } else {
            self.writer = pool
            self.isReadOnly = false
        }
    }

    /// In-memory database for tests and previews.
    public init(inMemory: Void = ()) throws {
        var config = Configuration()
        config.foreignKeysEnabled = true
        let queue = try DatabaseQueue(configuration: config)
        var migrator = DatabaseMigrator()
        Schema.registerMigrations(&migrator)
        try migrator.migrate(queue)
        self.writer = queue
        self.isReadOnly = false
        self.path = ":memory:"
    }

    public func read<T>(_ block: (Database) throws -> T) throws -> T {
        try writer.read(block)
    }

    public func write<T>(_ block: (Database) throws -> T) throws -> T {
        if isReadOnly { throw DatabaseError.readOnly }
        return try writer.write(block)
    }
}
