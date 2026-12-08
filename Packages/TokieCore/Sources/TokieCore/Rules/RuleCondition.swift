import Foundation

/// One predicate of a rule (§5.4). Stored as `{"conditions":[{field, op, value}]}`.
public struct RuleCondition: Codable, Sendable, Hashable {
    public enum Field: String, Codable, Sendable, CaseIterable {
        case appBundleId, appName, title, path, domain, browserProfile, weekday, timeOfDay

        public var label: String {
            switch self {
            case .appBundleId: "Bundle ID"
            case .appName: "App"
            case .title: "Window title"
            case .path: "Path / URL"
            case .domain: "Domain"
            case .browserProfile: "Browser profile"
            case .weekday: "Weekday"
            case .timeOfDay: "Time of day"
            }
        }

        public var shortLabel: String {
            switch self {
            case .appBundleId: "Bundle ID"
            case .appName: "App"
            case .title: "Title"
            case .path: "Path"
            case .domain: "Domain"
            case .browserProfile: "Profile"
            case .weekday: "Weekday"
            case .timeOfDay: "Time"
            }
        }

        public var isTimeField: Bool { self == .weekday || self == .timeOfDay }
    }

    public enum Op: String, Codable, Sendable, CaseIterable {
        case equals, notEquals, contains, notContains, startsWith, endsWith, regex, `in`

        public var label: String {
            switch self {
            case .equals: "equals"
            case .notEquals: "doesn’t equal"
            case .contains: "contains"
            case .notContains: "doesn’t contain"
            case .startsWith: "starts with"
            case .endsWith: "ends with"
            case .regex: "matches regex"
            case .in: "is any of"
            }
        }

        public var shortLabel: String {
            switch self {
            case .equals: "is"
            case .notEquals: "is not"
            case .contains: "contains"
            case .notContains: "doesn’t contain"
            case .startsWith: "starts with"
            case .endsWith: "ends with"
            case .regex: "matches"
            case .in: "is any of"
            }
        }

        public var isNegated: Bool { self == .notEquals || self == .notContains }
    }

    public var field: Field
    public var op: Op
    /// Values are kept as strings. `in` uses several; everything else uses the first.
    public var values: [String]

    public init(field: Field, op: Op, value: String) {
        self.field = field; self.op = op
        self.values = op == .in ? Self.splitList(value) : [value]
    }

    public init(field: Field, op: Op, values: [String]) {
        self.field = field; self.op = op; self.values = values
    }

    public var value: String {
        get { op == .in ? values.joined(separator: ", ") : (values.first ?? "") }
        set { values = op == .in ? Self.splitList(newValue) : [newValue] }
    }

    public var isEmpty: Bool { values.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }

    public var summary: String { "\(field.shortLabel) \(op.shortLabel) “\(value)”" }

    static func splitList(_ s: String) -> [String] {
        s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    // JSON: value may be a string, number, or array of strings/numbers.
    enum CodingKeys: String, CodingKey { case field, op, value }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        field = try c.decode(Field.self, forKey: .field)
        op = try c.decode(Op.self, forKey: .op)
        if let s = try? c.decode(String.self, forKey: .value) {
            values = [s]
        } else if let n = try? c.decode(Double.self, forKey: .value) {
            values = [Self.numberString(n)]
        } else if let arr = try? c.decode([String].self, forKey: .value) {
            values = arr
        } else if let arr = try? c.decode([Double].self, forKey: .value) {
            values = arr.map(Self.numberString)
        } else {
            values = []
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(field, forKey: .field)
        try c.encode(op, forKey: .op)
        if field == .weekday {
            let ints = values.compactMap { Int($0) }
            if op == .in || ints.count > 1 { try c.encode(ints, forKey: .value) }
            else if let i = ints.first { try c.encode(i, forKey: .value) }
            else { try c.encode(values.first ?? "", forKey: .value) }
        } else if op == .in {
            try c.encode(values, forKey: .value)
        } else {
            try c.encode(values.first ?? "", forKey: .value)
        }
    }

    private static func numberString(_ n: Double) -> String {
        n == n.rounded() ? String(Int(n)) : String(n)
    }

    struct Envelope: Codable { var conditions: [RuleCondition] }

    public static func encode(_ conditions: [RuleCondition]) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let data = (try? enc.encode(Envelope(conditions: conditions))) ?? Data("{\"conditions\":[]}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    public static func decode(_ json: String) -> [RuleCondition] {
        (try? JSONDecoder().decode(Envelope.self, from: Data(json.utf8)))?.conditions ?? []
    }
}

/// Everything a rule can look at for one activity.
public struct RuleContext: Sendable, Hashable {
    public var appKey: String
    public var bundleId: String?
    public var appName: String
    public var title: String?
    public var path: String?
    public var domain: String?
    public var browserProfile: String?
    public var timestamp: Double
    public var tzOffsetSeconds: Int

    public init(appKey: String, bundleId: String?, appName: String, title: String?, path: String?, domain: String?,
                browserProfile: String?, timestamp: Double, tzOffsetSeconds: Int) {
        self.appKey = appKey; self.bundleId = bundleId; self.appName = appName; self.title = title; self.path = path
        self.domain = domain; self.browserProfile = browserProfile; self.timestamp = timestamp
        self.tzOffsetSeconds = tzOffsetSeconds
    }

    /// ISO weekday (1 = Monday … 7 = Sunday) and minutes since local midnight, using the row's own offset.
    public var localWeekdayAndMinute: (weekday: Int, minute: Int) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: tzOffsetSeconds) ?? .current
        let d = Date(unix: timestamp)
        let wd = cal.component(.weekday, from: d) // 1 = Sunday
        let iso = wd == 1 ? 7 : wd - 1
        let comps = cal.dateComponents([.hour, .minute], from: d)
        return (iso, (comps.hour ?? 0) * 60 + (comps.minute ?? 0))
    }
}

public enum DomainExtractor {
    /// Host of a URL-ish string without `www.`; nil for file paths.
    public static func domain(from path: String?) -> String? {
        guard let path, !path.hasPrefix("/"), !path.hasPrefix("~") else { return nil }
        let candidate = path.contains("://") ? path : "https://" + path
        guard let url = URL(string: candidate), let host = url.host, host.contains(".") else { return nil }
        guard url.scheme == "http" || url.scheme == "https" else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
