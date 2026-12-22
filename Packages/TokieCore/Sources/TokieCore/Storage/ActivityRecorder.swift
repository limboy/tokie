import Foundation
import GRDB

/// What the collector saw in the foreground at one instant.
public struct ActivitySample: Sendable, Equatable {
    public var appKey: String
    public var bundleId: String?
    public var executablePath: String?
    public var appName: String
    public var title: String?
    public var path: String?
    public var browserProfile: String?

    public init(appKey: String, bundleId: String?, executablePath: String?, appName: String,
                title: String?, path: String?, browserProfile: String? = nil) {
        self.appKey = appKey; self.bundleId = bundleId; self.executablePath = executablePath
        self.appName = appName; self.title = title; self.path = path; self.browserProfile = browserProfile
    }

    public var domain: String? { DomainExtractor.domain(from: path) }

    public func sameContext(as other: ActivitySample) -> Bool {
        appKey == other.appKey && title == other.title && path == other.path && browserProfile == other.browserProfile
    }
}

/// Unified slicer (§5.1 step 3): every writer splits at exactly `start + 900 s`, never at the flush time.
public enum SessionSlicer {
    public static let maxRowSeconds: Double = 900

    public static func slice(start: Double, end: Double, max: Double = maxRowSeconds) -> [(start: Double, end: Double)] {
        guard end > start else { return [(start, Swift.max(start, end))] }
        var out: [(Double, Double)] = []
        var s = start
        while end - s > max {
            out.append((s, s + max))
            s += max
        }
        out.append((s, end))
        return out
    }
}

/// In-memory merger + writer for the helper's activity stream (§5.1 `SessionBuffer`).
///
/// Not thread-safe: the helper drives it from one serial queue.
public final class ActivityRecorder {
    struct Current {
        /// What gets stored: `observed`, minus the title and path when a rule redacts them.
        var sample: ActivitySample
        /// What the collector reported. New observations are compared with this, so a redacted window
        /// (whose stored title is empty) still extends one row instead of starting a new one every second.
        var observed: ActivitySample
        var startAt: Double
        var lastSeenAt: Double
        /// Row being extended, and that row's start.
        var rowId: Int64?
        var rowStart: Double
        var projectId: Int64?
        var dropped: Bool
        var redacted: Bool
    }

    public let store: TokieStore
    public private(set) var engine: RuleEngine
    public private(set) var lastWriteAt: Date?
    public var mergeGapSeconds: Double = 5
    public var flushInterval: Double = 30

    private var deviceId: Int64
    private var current: Current?
    private var lastFlush: Double = 0
    private var appCache: [String: Int64] = [:]
    private var titleCache = LRUCache<String, Int64>(capacity: 2000)
    private var pathCache = LRUCache<String, Int64>(capacity: 2000)

    public init(store: TokieStore) throws {
        self.store = store
        self.deviceId = try store.currentDeviceId()
        self.engine = RuleEngine(rules: try store.rules())
    }

    /// Pick up edited rules. If the window in front is now treated differently, its row ends here and the next
    /// observation starts afresh, so a new exclusion applies at once rather than at the next window switch.
    public func reloadRules() throws {
        engine = RuleEngine(rules: try store.rules())
        guard let cur = current else { return }
        let exclusion = engine.exclusion(for: Self.context(cur.observed, at: cur.startAt))
        guard cur.dropped != (exclusion == .drop) || cur.redacted != (exclusion == .redactTitle) else { return }
        // Newly excluded: don't write the unsaved tail, which still carries the old title.
        if exclusion == nil { try flush() }
        current = nil
    }

    /// What is being recorded right now; nil when nothing is, or when the app in front is excluded.
    public var currentSample: ActivitySample? { current.flatMap { $0.dropped ? nil : $0.sample } }
    public var currentProjectId: Int64? { current?.projectId }
    public var currentStartAt: Double? { current?.startAt }

    /// Feed one observation (called ~1 Hz). `nil` means nothing worth recording (screen locked, etc.).
    public func observe(_ sample: ActivitySample?, at now: Date = Date()) throws {
        let t = now.unix
        if let cur = current {
            let gap = t - cur.lastSeenAt
            if let sample, sample.sameContext(as: cur.observed), gap < mergeGapSeconds {
                current!.lastSeenAt = t
                if t - lastFlush >= flushInterval { try flush() }
                return
            }
            // Context changed: the old row runs until now if continuous, else until it was last seen.
            current!.lastSeenAt = gap < mergeGapSeconds ? t : cur.lastSeenAt
            try flush()
            current = nil
        }
        guard let sample else { return }
        try begin(sample, at: t)
    }

    /// Close the current row at `date` (sleep, lock, idle start, quit).
    public func close(at date: Date = Date()) throws {
        guard current != nil else { return }
        current!.lastSeenAt = min(max(current!.startAt, date.unix), max(current!.lastSeenAt, date.unix))
        try flush()
        current = nil
    }

    /// Ends the current row at the last moment it was actually seen (used when idle began earlier).
    public func truncate(at date: Date) throws {
        guard current != nil else { return }
        current!.lastSeenAt = max(current!.startAt, min(current!.lastSeenAt, date.unix))
        try flush()
        current = nil
    }

    /// Drop cached dictionary ids (after `DictionaryGC`).
    public func invalidateCaches() {
        appCache.removeAll()
        titleCache.removeAll()
        pathCache.removeAll()
    }

    private static func context(_ sample: ActivitySample, at t: Double) -> RuleContext {
        RuleContext(appKey: sample.appKey, bundleId: sample.bundleId, appName: sample.appName, title: sample.title,
                    path: sample.path, domain: sample.domain, browserProfile: sample.browserProfile,
                    timestamp: t, tzOffsetSeconds: TimeZone.current.secondsFromGMT())
    }

    private func begin(_ sample: ActivitySample, at t: Double) throws {
        let ctx = Self.context(sample, at: t)
        let exclusion = engine.exclusion(for: ctx)
        var s = sample
        if exclusion == .redactTitle { s.title = nil; s.path = nil }
        current = Current(sample: s, observed: sample, startAt: t, lastSeenAt: t, rowId: nil, rowStart: t,
                          projectId: exclusion == .drop ? nil : engine.classify(ctx),
                          dropped: exclusion == .drop, redacted: exclusion == .redactTitle)
    }

    /// Upsert the current row, slicing at `rowStart + 900`.
    public func flush() throws {
        lastFlush = Date().unix
        guard var cur = current, !cur.dropped else { return }
        let end = max(cur.lastSeenAt, cur.rowStart)
        if cur.rowId == nil && end - cur.rowStart < 1 { return } // don't persist sub-second blips
        let pieces = SessionSlicer.slice(start: cur.rowStart, end: end)
        let tz = TimeZone.current.secondsFromGMT()
        try store.db.write { db in
            let appId = try appId(db, cur.sample)
            let titleId = try cur.sample.title.map { try dictId(db, table: "titles", value: $0, cache: &titleCache) }
            let pathId = try cur.sample.path.map { try pathDictId(db, $0) }
            for (i, piece) in pieces.enumerated() {
                if i == 0, let rowId = cur.rowId {
                    try db.execute(sql: "UPDATE app_activities SET end_at = ? WHERE id = ?", arguments: [piece.end, rowId])
                } else {
                    try db.execute(sql: """
                        INSERT INTO app_activities(device_id, start_at, end_at, tz_offset_seconds, application_id, title_id, path_id,
                                                   browser_profile, project_id, source)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'macos_tracker')
                        """, arguments: [deviceId, piece.start, piece.end, tz, appId, titleId, pathId, cur.sample.browserProfile, cur.projectId])
                    cur.rowId = db.lastInsertedRowID
                    cur.rowStart = piece.start
                }
            }
        }
        current = cur
        lastWriteAt = Date()
    }

    private func appId(_ db: Database, _ s: ActivitySample) throws -> Int64 {
        if let id = appCache[s.appKey] { return id }
        try db.execute(sql: """
            INSERT INTO applications(app_key, bundle_id, executable_path, display_name) VALUES (?, ?, ?, ?)
            ON CONFLICT(app_key) DO UPDATE SET display_name = excluded.display_name
            """, arguments: [s.appKey, s.bundleId, s.executablePath, s.appName])
        let id = try Int64.fetchOne(db, sql: "SELECT id FROM applications WHERE app_key = ?", arguments: [s.appKey])!
        appCache[s.appKey] = id
        return id
    }

    private func dictId(_ db: Database, table: String, value: String, cache: inout LRUCache<String, Int64>) throws -> Int64 {
        if let id = cache[value] { return id }
        try db.execute(sql: "INSERT INTO \(table)(value) VALUES (?) ON CONFLICT(value) DO NOTHING", arguments: [value])
        let id = try Int64.fetchOne(db, sql: "SELECT id FROM \(table) WHERE value = ?", arguments: [value])!
        cache[value] = id
        return id
    }

    private func pathDictId(_ db: Database, _ value: String) throws -> Int64 {
        if let id = pathCache[value] { return id }
        try db.execute(sql: "INSERT INTO paths(value, domain) VALUES (?, ?) ON CONFLICT(value) DO NOTHING",
                       arguments: [value, DomainExtractor.domain(from: value)])
        let id = try Int64.fetchOne(db, sql: "SELECT id FROM paths WHERE value = ?", arguments: [value])!
        pathCache[value] = id
        return id
    }
}

/// Tiny LRU used for the dictionary caches.
public struct LRUCache<Key: Hashable, Value> {
    private var dict: [Key: Value] = [:]
    private var order: [Key] = []
    public let capacity: Int

    public init(capacity: Int) { self.capacity = capacity }

    public subscript(key: Key) -> Value? {
        get { dict[key] }
        set {
            if let newValue {
                if dict[key] == nil { order.append(key) }
                dict[key] = newValue
                if order.count > capacity {
                    let evict = order.removeFirst()
                    dict[evict] = nil
                }
            } else {
                dict[key] = nil
                order.removeAll { $0 == key }
            }
        }
    }

    public mutating func removeAll() { dict.removeAll(); order.removeAll() }
}
