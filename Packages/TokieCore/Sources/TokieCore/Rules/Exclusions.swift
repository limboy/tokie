import Foundation

/// The three kinds of privacy exclusion people add by hand. Stored as ordinary exclusion rules.
public enum ExclusionKind: String, Sendable, CaseIterable, Identifiable {
    case app, site, title
    public var id: String { rawValue }
}

public extension Rule {
    /// Build an exclusion. A website also covers its subdomains.
    static func exclusion(_ kind: ExclusionKind, _ value: String, action: ExclusionAction = .drop) -> Rule? {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return nil }
        switch kind {
        case .app:
            return Rule(projectId: nil, isExclusion: true, exclusionAction: action,
                        conditions: [RuleCondition(field: .appName, op: .equals, value: v)])
        case .site:
            guard let host = DomainExtractor.domain(from: v)?.lowercased() else { return nil }
            return Rule(projectId: nil, isExclusion: true, exclusionAction: action, matchMode: .any,
                        conditions: [RuleCondition(field: .domain, op: .equals, value: host),
                                     RuleCondition(field: .domain, op: .endsWith, value: "." + host)])
        case .title:
            return Rule(projectId: nil, isExclusion: true, exclusionAction: action,
                        conditions: [RuleCondition(field: .title, op: .contains, value: v)])
        }
    }

    /// Same conditions and action, whatever the priority or on/off state. Case doesn't matter, as in matching.
    func hasSameEffect(as other: Rule) -> Bool {
        isExclusion == other.isExclusion && exclusionAction == other.exclusionAction && matchMode == other.matchMode
            && conditionsJSON.lowercased() == other.conditionsJSON.lowercased()
    }

    /// Which kind this rule is, or nil for a combination made some other way.
    var exclusionKind: ExclusionKind? {
        switch Set(conditions.map(\.field)) {
        case [.appName], [.appBundleId]: .app
        case [.domain]: .site
        case [.title]: .title
        default: nil
        }
    }

    /// What it covers, for a list: "1Password, Bitwarden", "example.com" or "Titles containing “Bank”".
    var exclusionSummary: String {
        let conds = conditions
        switch (exclusionKind, conds.first?.op) {
        case (.app, .in), (.app, .equals): return conds.map(\.value).joined(separator: ", ")
        case (.site, .equals): return conds[0].value
        case (.title, .contains) where conds.count == 1: return "Titles containing “\(conds[0].value)”"
        default: return conds.map(\.summary).joined(separator: matchMode == .all ? " and " : " or ")
        }
    }
}
