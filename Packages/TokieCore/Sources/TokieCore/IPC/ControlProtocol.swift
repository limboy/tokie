import Foundation

/// Versioned JSON-lines protocol over `helper.sock` (§5.7.2).
public enum ControlProtocol {
    public static let version = 1
}

public struct ControlRequest: Codable, Sendable {
    public var v: Int = ControlProtocol.version
    public var cmd: String
    public var args: [String: String]

    public init(_ cmd: String, _ args: [String: String] = [:]) { self.cmd = cmd; self.args = args }
}

public struct ControlResponse: Codable, Sendable {
    public var ok: Bool
    public var error: String?
    public var data: Data?

    public init(ok: Bool, error: String? = nil, data: Data? = nil) { self.ok = ok; self.error = error; self.data = data }

    public static func success<T: Encodable>(_ value: T) -> ControlResponse {
        ControlResponse(ok: true, data: try? JSONEncoder().encode(value))
    }
    public static func failure(_ message: String) -> ControlResponse { ControlResponse(ok: false, error: message) }

    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        guard ok else { throw ControlError.remote(error ?? "Unknown error") }
        guard let data else { throw ControlError.remote("Empty response") }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

public enum ControlError: Error, LocalizedError {
    case notRunning
    case remote(String)
    case io(String)

    public var errorDescription: String? {
        switch self {
        case .notRunning: "TokieHelper is not running."
        case let .remote(m): m
        case let .io(m): m
        }
    }
}

// MARK: Payloads

public struct HelperStatus: Codable, Sendable {
    public var version: String
    public var pid: Int32
    public var cpuPercent: Double
    public var lastWriteAt: Double?
    public var paused: Bool
    public var pausedUntil: Double?
    public var currentApp: String?
    public var currentTitle: String?
    public var currentProjectId: Int64?
    public var idle: Bool
    public var inCall: Bool
    public var bundlePath: String?
    public var launchedAt: Double?

    public init(version: String, pid: Int32, cpuPercent: Double, lastWriteAt: Double?, paused: Bool, pausedUntil: Double?,
                currentApp: String?, currentTitle: String?, currentProjectId: Int64?, idle: Bool, inCall: Bool,
                bundlePath: String? = nil, launchedAt: Double? = nil) {
        self.version = version; self.pid = pid; self.cpuPercent = cpuPercent; self.lastWriteAt = lastWriteAt
        self.paused = paused; self.pausedUntil = pausedUntil; self.currentApp = currentApp; self.currentTitle = currentTitle
        self.currentProjectId = currentProjectId; self.idle = idle; self.inCall = inCall
        self.bundlePath = bundlePath; self.launchedAt = launchedAt
    }
}

public enum PermissionState: String, Codable, Sendable {
    case granted, needsAttention = "needs_attention", denied, notDetermined = "not_determined", optionalOff = "optional_off"
}

public struct PermissionStatus: Codable, Sendable {
    public struct Browser: Codable, Sendable, Hashable {
        public var bundleId: String
        public var name: String
        public var state: PermissionState
        public var running: Bool
        public init(bundleId: String, name: String, state: PermissionState, running: Bool) {
            self.bundleId = bundleId; self.name = name; self.state = state; self.running = running
        }
    }

    public var accessibility: PermissionState
    public var automation: [Browser]
    public var screenRecording: PermissionState
    public var calendar: PermissionState
    public var fullDiskAccess: PermissionState

    public init(accessibility: PermissionState, automation: [Browser], screenRecording: PermissionState,
                calendar: PermissionState, fullDiskAccess: PermissionState) {
        self.accessibility = accessibility; self.automation = automation; self.screenRecording = screenRecording
        self.calendar = calendar; self.fullDiskAccess = fullDiskAccess
    }
}

public struct CalendarEventInfo: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var startAt: Double
    public var endAt: Double
    public var calendarTitle: String
    public var colorHex: String
    public var location: String?
    public var attendeeCount: Int
    public var isAllDay: Bool

    public init(id: String, title: String, startAt: Double, endAt: Double, calendarTitle: String, colorHex: String,
                location: String?, attendeeCount: Int, isAllDay: Bool) {
        self.id = id; self.title = title; self.startAt = startAt; self.endAt = endAt; self.calendarTitle = calendarTitle
        self.colorHex = colorHex; self.location = location; self.attendeeCount = attendeeCount; self.isAllDay = isAllDay
    }
}

public struct CalendarInfo: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var source: String
    public var colorHex: String
    public var enabled: Bool
    public init(id: String, title: String, source: String, colorHex: String, enabled: Bool) {
        self.id = id; self.title = title; self.source = source; self.colorHex = colorHex; self.enabled = enabled
    }
}

public struct Empty: Codable, Sendable { public init() {} }
