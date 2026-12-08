import Foundation

/// Global exclusions first, then classification rules in `(priority, id)` order, first match wins (§5.4).
public struct RuleEngine: @unchecked Sendable {
    struct Compiled {
        let rule: Rule
        let conditions: [RuleCondition]
        let regexes: [Int: NSRegularExpression]
    }

    let exclusions: [Compiled]
    let classifiers: [Compiled]
    public let usesTimeFields: Bool

    static func compile(_ r: Rule) -> Compiled {
        let conds = r.conditions
        var rx: [Int: NSRegularExpression] = [:]
        for (i, c) in conds.enumerated() where c.op == .regex {
            rx[i] = try? NSRegularExpression(pattern: c.values.first ?? "", options: [.caseInsensitive])
        }
        return Compiled(rule: r, conditions: conds, regexes: rx)
    }

    public init(rules: [Rule]) {
        let compile = Self.compile
        let enabled = rules.filter { $0.isEnabled && !$0.conditions.isEmpty }
        let order: (Rule, Rule) -> Bool = { ($0.priority, $0.id ?? .max) < ($1.priority, $1.id ?? .max) }
        exclusions = enabled.filter(\.isExclusion).sorted(by: order).map(compile)
        classifiers = enabled.filter { !$0.isExclusion }.sorted(by: order).map(compile)
        usesTimeFields = classifiers.contains { $0.conditions.contains { $0.field.isTimeField } }
            || exclusions.contains { $0.conditions.contains { $0.field.isTimeField } }
    }

    public var isEmpty: Bool { exclusions.isEmpty && classifiers.isEmpty }

    public func exclusion(for ctx: RuleContext) -> ExclusionAction? {
        for c in exclusions where Self.matches(c, ctx) { return c.rule.exclusionAction }
        return nil
    }

    /// First matching classification rule's project, or nil.
    public func classify(_ ctx: RuleContext) -> Int64? {
        for c in classifiers where Self.matches(c, ctx) { return c.rule.projectId }
        return nil
    }

    public func matchingRule(_ ctx: RuleContext) -> Rule? {
        classifiers.first { Self.matches($0, ctx) }?.rule
    }

    /// Evaluate one rule on its own (used by the rule builder's live preview).
    public static func matches(rule: Rule, _ ctx: RuleContext) -> Bool {
        let c = compile(rule)
        guard !c.conditions.isEmpty else { return false }
        return matches(c, ctx)
    }

    static func matches(_ c: Compiled, _ ctx: RuleContext) -> Bool {
        let results = c.conditions.enumerated().lazy.map { i, cond in evaluate(cond, regex: c.regexes[i], ctx) }
        switch c.rule.matchMode {
        case .all: return results.allSatisfy { $0 }
        case .any: return results.contains(true)
        }
    }

    static func evaluate(_ cond: RuleCondition, regex: NSRegularExpression?, _ ctx: RuleContext) -> Bool {
        switch cond.field {
        case .weekday:
            let wd = ctx.localWeekdayAndMinute.weekday
            let set = Set(cond.values.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
            let hit = set.contains(wd)
            return cond.op.isNegated ? !hit : hit
        case .timeOfDay:
            let minute = ctx.localWeekdayAndMinute.minute
            let hit = cond.values.contains { range in
                guard let (a, b) = parseTimeRange(range) else { return false }
                return a <= b ? (minute >= a && minute < b) : (minute >= a || minute < b)
            }
            return cond.op.isNegated ? !hit : hit
        default:
            break
        }

        let subject: String?
        switch cond.field {
        case .appBundleId: subject = ctx.bundleId ?? ctx.appKey
        case .appName: subject = ctx.appName
        case .title: subject = ctx.title
        case .path: subject = ctx.path
        case .domain: subject = ctx.domain
        case .browserProfile: subject = ctx.browserProfile
        case .weekday, .timeOfDay: subject = nil
        }
        guard let s = subject?.lowercased() else {
            // Missing values never match positive predicates, and always satisfy negated ones.
            return cond.op.isNegated
        }
        let v = (cond.values.first ?? "").lowercased()
        switch cond.op {
        case .equals: return s == v
        case .notEquals: return s != v
        case .contains: return !v.isEmpty && s.contains(v)
        case .notContains: return v.isEmpty || !s.contains(v)
        case .startsWith: return !v.isEmpty && s.hasPrefix(v)
        case .endsWith: return !v.isEmpty && s.hasSuffix(v)
        case .in: return cond.values.contains { $0.lowercased() == s }
        case .regex:
            guard let regex, let original = subject else { return false }
            return regex.firstMatch(in: original, range: NSRange(original.startIndex..., in: original)) != nil
        }
    }

    /// `09:00-17:30` → (540, 1050)
    static func parseTimeRange(_ s: String) -> (Int, Int)? {
        let parts = s.split(whereSeparator: { $0 == "-" || $0 == "–" }).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let a = parseHM(parts[0]), let b = parseHM(parts[1]) else { return nil }
        return (a, b)
    }

    static func parseHM(_ s: String) -> Int? {
        let p = s.split(separator: ":")
        guard let h = Int(p.first ?? "") else { return nil }
        let m = p.count > 1 ? Int(p[1]) ?? 0 : 0
        return h * 60 + m
    }
}
