import Foundation
import GRDB

// MARK: - Device

public struct Device: Codable, Sendable, Hashable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "devices"
    public var id: Int64?
    public var uuid: String
    public var name: String
    public var platform: String
    public var isCurrentDevice: Bool
    public var lastSeenAt: Double

    enum CodingKeys: String, CodingKey {
        case id, uuid, name, platform
        case isCurrentDevice = "is_current_device"
        case lastSeenAt = "last_seen_at"
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

// MARK: - Project

public struct Project: Codable, Sendable, Hashable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "projects"
    public var id: Int64?
    public var uuid: String
    public var parentId: Int64?
    public var title: String
    public var colorHex: String
    public var productivityScore: Double
    public var hourlyRate: Double?
    public var isBillable: Bool
    public var isArchived: Bool
    public var sortOrder: Int
    public var createdAt: Double
    public var updatedAt: Double

    enum CodingKeys: String, CodingKey {
        case id, uuid, title
        case parentId = "parent_id"
        case colorHex = "color_hex"
        case productivityScore = "productivity_score"
        case hourlyRate = "hourly_rate"
        case isBillable = "is_billable"
        case isArchived = "is_archived"
        case sortOrder = "sort_order"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(id: Int64? = nil, uuid: String = UUID().uuidString, parentId: Int64? = nil, title: String,
                colorHex: String = "#3B82F6", productivityScore: Double = 1.0, hourlyRate: Double? = nil,
                isBillable: Bool = false, isArchived: Bool = false, sortOrder: Int = 0,
                createdAt: Double = Date().unix, updatedAt: Double = Date().unix) {
        self.id = id; self.uuid = uuid; self.parentId = parentId; self.title = title
        self.colorHex = colorHex; self.productivityScore = productivityScore; self.hourlyRate = hourlyRate
        self.isBillable = isBillable; self.isArchived = isArchived; self.sortOrder = sortOrder
        self.createdAt = createdAt; self.updatedAt = updatedAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

// MARK: - Rule

public enum MatchMode: String, Codable, Sendable, CaseIterable { case all, any }
public enum ExclusionAction: String, Codable, Sendable, CaseIterable {
    case drop
    case redactTitle = "redact_title"
}

public struct Rule: Codable, Sendable, Hashable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "rules"
    public var id: Int64?
    public var uuid: String
    public var projectId: Int64?
    public var isExclusion: Bool
    public var exclusionAction: ExclusionAction?
    public var priority: Int
    public var matchMode: MatchMode
    public var conditionsJSON: String
    public var isEnabled: Bool
    public var createdAt: Double
    public var updatedAt: Double

    enum CodingKeys: String, CodingKey {
        case id, uuid, priority
        case projectId = "project_id"
        case isExclusion = "is_exclusion"
        case exclusionAction = "exclusion_action"
        case matchMode = "match_mode"
        case conditionsJSON = "conditions_json"
        case isEnabled = "is_enabled"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(id: Int64? = nil, uuid: String = UUID().uuidString, projectId: Int64?, isExclusion: Bool = false,
                exclusionAction: ExclusionAction? = nil, priority: Int = 0, matchMode: MatchMode = .all,
                conditions: [RuleCondition], isEnabled: Bool = true) {
        self.id = id; self.uuid = uuid; self.projectId = projectId; self.isExclusion = isExclusion
        self.exclusionAction = exclusionAction; self.priority = priority; self.matchMode = matchMode
        self.conditionsJSON = RuleCondition.encode(conditions); self.isEnabled = isEnabled
        self.createdAt = Date().unix; self.updatedAt = Date().unix
    }

    public var conditions: [RuleCondition] {
        get { RuleCondition.decode(conditionsJSON) }
        set { conditionsJSON = RuleCondition.encode(newValue) }
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

// MARK: - Task entry

public enum BillingStatus: String, Codable, Sendable, CaseIterable {
    case unbilled, billed
    case nonBillable = "non_billable"

    public var label: String {
        switch self {
        case .unbilled: "Unbilled"
        case .billed: "Billed"
        case .nonBillable: "Non-billable"
        }
    }
}

public enum EntrySource: String, Codable, Sendable, CaseIterable {
    case manualTimer = "manual_timer"
    case manualEntry = "manual_entry"
    case suggestedBlock = "suggested_block"
    case callPrompt = "call_prompt"
    case calendar
    case idlePrompt = "idle_prompt"
    case mcp
    case applescript
}

public struct TaskEntry: Codable, Sendable, Hashable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "task_entries"
    public var id: Int64?
    public var uuid: String
    public var deviceId: Int64
    public var startAt: Double
    public var endAt: Double
    public var tzOffsetSeconds: Int
    public var title: String
    public var notes: String?
    public var projectId: Int64?
    public var billingStatus: BillingStatus
    public var source: EntrySource
    public var isRunning: Bool
    public var aiGenerated: Bool
    public var createdAt: Double
    public var updatedAt: Double

    enum CodingKeys: String, CodingKey {
        case id, uuid, title, notes, source
        case deviceId = "device_id"
        case startAt = "start_at"
        case endAt = "end_at"
        case tzOffsetSeconds = "tz_offset_seconds"
        case projectId = "project_id"
        case billingStatus = "billing_status"
        case isRunning = "is_running"
        case aiGenerated = "ai_generated"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(id: Int64? = nil, uuid: String = UUID().uuidString, deviceId: Int64, startAt: Double, endAt: Double,
                tzOffsetSeconds: Int = TimeZone.current.secondsFromGMT(), title: String, notes: String? = nil,
                projectId: Int64? = nil, billingStatus: BillingStatus = .unbilled, source: EntrySource,
                isRunning: Bool = false, aiGenerated: Bool = false) {
        self.id = id; self.uuid = uuid; self.deviceId = deviceId; self.startAt = startAt; self.endAt = endAt
        self.tzOffsetSeconds = tzOffsetSeconds; self.title = title; self.notes = notes; self.projectId = projectId
        self.billingStatus = billingStatus; self.source = source; self.isRunning = isRunning
        self.aiGenerated = aiGenerated; self.createdAt = Date().unix; self.updatedAt = Date().unix
    }

    /// End time for reporting: a running timer counts up to now.
    public func effectiveEnd(now: Double = Date().unix) -> Double { isRunning ? max(endAt, now) : endAt }
    public func duration(now: Double = Date().unix) -> Double { effectiveEnd(now: now) - startAt }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

// MARK: - Activity (read model)

public enum ActivitySource: String, Codable, Sendable {
    case macosTracker = "macos_tracker"
    case iosScreentime = "ios_screentime"
    case callDetector = "call_detector"
    case idleResolved = "idle_resolved"
}

/// One `app_activities` row joined with its dictionary values.
public struct Activity: Sendable, Hashable, Identifiable, FetchableRecord {
    public var id: Int64
    public var startAt: Double
    public var endAt: Double
    public var tzOffsetSeconds: Int
    public var applicationId: Int64
    public var titleId: Int64?
    public var pathId: Int64?
    public var appKey: String
    public var bundleId: String?
    public var appName: String
    public var title: String?
    public var path: String?
    public var domain: String?
    public var browserProfile: String?
    public var projectId: Int64?
    public var isProjectLocked: Bool
    public var isIdle: Bool
    public var source: String

    public init(row: Row) {
        id = row["id"]; startAt = row["start_at"]; endAt = row["end_at"]; tzOffsetSeconds = row["tz_offset_seconds"]
        applicationId = row["application_id"]; titleId = row["title_id"]; pathId = row["path_id"]
        appKey = row["app_key"]; bundleId = row["bundle_id"]; appName = row["display_name"]
        title = row["title"]; path = row["path"]; domain = row["domain"]; browserProfile = row["browser_profile"]
        projectId = row["project_id"]; isProjectLocked = row["is_project_locked"]; isIdle = row["is_idle"]
        source = row["source"]
    }

    public init(id: Int64, startAt: Double, endAt: Double, tzOffsetSeconds: Int = 0, applicationId: Int64 = 0,
                titleId: Int64? = nil, pathId: Int64? = nil, appKey: String, bundleId: String? = nil, appName: String,
                title: String? = nil, path: String? = nil, domain: String? = nil, browserProfile: String? = nil,
                projectId: Int64? = nil, isProjectLocked: Bool = false, isIdle: Bool = false, source: String = "macos_tracker") {
        self.id = id; self.startAt = startAt; self.endAt = endAt; self.tzOffsetSeconds = tzOffsetSeconds
        self.applicationId = applicationId; self.titleId = titleId; self.pathId = pathId; self.appKey = appKey
        self.bundleId = bundleId; self.appName = appName; self.title = title; self.path = path; self.domain = domain
        self.browserProfile = browserProfile; self.projectId = projectId; self.isProjectLocked = isProjectLocked
        self.isIdle = isIdle; self.source = source
    }

    public var duration: Double { endAt - startAt }
    public var isPrivate: Bool { title == PrivacyConstants.privateTitle && path == nil }

    public var ruleContext: RuleContext {
        RuleContext(appKey: appKey, bundleId: bundleId, appName: appName, title: title, path: path,
                    domain: domain, browserProfile: browserProfile, timestamp: startAt, tzOffsetSeconds: tzOffsetSeconds)
    }
}

public enum PrivacyConstants {
    public static let privateTitle = "Private"
}

// MARK: - Project tree helpers

public struct ProjectTree: Sendable {
    public let projects: [Project]
    public let byId: [Int64: Project]

    public init(_ projects: [Project]) {
        self.projects = projects
        var map: [Int64: Project] = [:]
        for p in projects { if let id = p.id { map[id] = p } }
        byId = map
    }

    public func children(of parent: Int64?) -> [Project] {
        projects.filter { $0.parentId == parent }.sorted { ($0.sortOrder, $0.id ?? 0) < ($1.sortOrder, $1.id ?? 0) }
    }

    /// Depth-first flattened order with depth, for tree lists.
    public func flattened(includeArchived: Bool = true) -> [(project: Project, depth: Int)] {
        var out: [(Project, Int)] = []
        func walk(_ parent: Int64?, _ depth: Int) {
            for p in children(of: parent) where includeArchived || !p.isArchived {
                out.append((p, depth))
                walk(p.id, depth + 1)
            }
        }
        walk(nil, 0)
        return out
    }

    /// `Tokie · Engineering` style name (parent · child).
    public func displayName(_ id: Int64?) -> String {
        guard let id, let p = byId[id] else { return "Uncategorized" }
        if let parent = p.parentId, let pp = byId[parent] { return "\(pp.title) · \(p.title)" }
        return p.title
    }

    public func path(_ id: Int64?) -> String {
        guard let id, let p = byId[id] else { return "Uncategorized" }
        var parts = [p.title]
        var cur = p.parentId
        while let c = cur, let pp = byId[c] { parts.insert(pp.title, at: 0); cur = pp.parentId }
        return parts.joined(separator: "/")
    }

    public func color(_ id: Int64?) -> String { id.flatMap { byId[$0]?.colorHex } ?? "#ADB5BD" }

    /// All descendants including self.
    public func subtree(_ id: Int64) -> Set<Int64> {
        var out: Set<Int64> = [id]
        for c in children(of: id) { if let cid = c.id { out.formUnion(subtree(cid)) } }
        return out
    }

    public func rootId(_ id: Int64) -> Int64 {
        var cur = id
        while let p = byId[cur]?.parentId { cur = p }
        return cur
    }
}
