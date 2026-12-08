import SwiftUI
import TokieCore

/// Edits one rule and previews what it would match over the last 7 days before saving.
struct RuleBuilder: View {
    @EnvironmentObject var app: AppModel
    @Binding var rule: Rule
    let original: Rule?
    let priority: Int?
    let recent: [Activity]
    @Binding var applyToHistory: Bool
    let onRevert: () -> Void
    let onSave: () -> Void
    let onDelete: () -> Void

    private var conditions: Binding<[RuleCondition]> {
        Binding(get: { rule.conditions }, set: { rule.conditions = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(rule.isExclusion ? "Exclusion" : (priority.map { "Rule #\($0)" } ?? "New rule"))
                    .font(.system(size: 14, weight: .bold))
                Text("Match").font(.system(size: 12)).foregroundStyle(Theme.muted)
                Picker("", selection: $rule.matchMode) {
                    Text("all conditions").tag(MatchMode.all)
                    Text("any condition").tag(MatchMode.any)
                }
                .labelsHidden().fixedSize()
                Spacer()
                Toggle("Enabled", isOn: $rule.isEnabled).toggleStyle(.checkbox).font(.system(size: 12))
            }

            if !rule.isExclusion {
                HStack(spacing: 8) {
                    Text("Assign to").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    ProjectPickerChip(selection: $rule.projectId, allowNone: false)
                }
            }

            ForEach(conditions.wrappedValue.indices, id: \.self) { i in
                conditionRow(i)
            }
            Button("+ Condition") {
                conditions.wrappedValue.append(RuleCondition(field: .title, op: .contains, value: ""))
            }
            .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)

            if rule.isExclusion {
                HStack(spacing: 10) {
                    Text("Then").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    Picker("", selection: Binding(get: { rule.exclusionAction ?? .drop }, set: { rule.exclusionAction = $0 })) {
                        Text("drop the activity").tag(ExclusionAction.drop)
                        Text("record it without a title").tag(ExclusionAction.redactTitle)
                    }
                    .labelsHidden().fixedSize()
                }
                Toggle("Also apply to activity already recorded (removes titles and URLs from disk)", isOn: $applyToHistory)
                    .toggleStyle(.checkbox).font(.system(size: 12))
            }

            preview

            HStack(spacing: 8) {
                Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                    .buttonStyle(SecondaryButtonStyle(height: 32))
                    .help(rule.id == nil ? "Discard rule" : "Delete rule")
                Spacer()
                Button("Revert", action: onRevert).buttonStyle(SecondaryButtonStyle(height: 32))
                    .disabled(original == nil || original == rule)
                Button(rule.isExclusion ? "Save exclusion" : "Save & reclassify history", action: onSave)
                    .buttonStyle(PrimaryButtonStyle(height: 32))
                    .disabled(app.isReadOnly || rule.conditions.allSatisfy(\.isEmpty) || (!rule.isExclusion && rule.projectId == nil))
            }
        }
        .sectionCard(padding: 18)
    }

    private func conditionRow(_ i: Int) -> some View {
        let c = conditions[i]
        return HStack(spacing: 8) {
            Picker("", selection: c.field) {
                ForEach(RuleCondition.Field.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .labelsHidden().frame(width: 130)
            Picker("", selection: c.op) {
                ForEach(RuleCondition.Op.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .labelsHidden().frame(width: 140)
            TextField(placeholder(c.wrappedValue), text: Binding(get: { c.wrappedValue.value }, set: { v in
                c.wrappedValue = RuleCondition(field: c.wrappedValue.field, op: c.wrappedValue.op, value: v)
            }))
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12, design: .monospaced))
            Button {
                var list = conditions.wrappedValue
                if list.indices.contains(i) { list.remove(at: i) }
                conditions.wrappedValue = list
            } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.muted) }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove condition")
        }
    }

    private func placeholder(_ c: RuleCondition) -> String {
        switch c.field {
        case .weekday: "1,2,3,4,5 (Mon = 1)"
        case .timeOfDay: "09:00-17:30"
        case .domain: "github.com"
        case .path: "~/Projects/tokie"
        case .appBundleId: "com.apple.dt.Xcode"
        default: c.op == .in ? "Cursor, VS Code, Terminal" : "Value"
        }
    }

    // MARK: Preview

    private struct Match { var activity: Activity }

    private var matches: [Activity] {
        let active = rule.conditions.filter { !$0.isEmpty }
        guard !active.isEmpty else { return [] }
        var r = rule
        r.conditions = active
        return recent.filter { RuleEngine.matches(rule: r, $0.ruleContext) }
    }

    private var preview: some View {
        let m = matches
        let secs = m.reduce(0) { $0 + $1.duration }
        let moved = rule.isExclusion ? m.count : m.filter { $0.projectId != rule.projectId && !$0.isProjectLocked }.count
        let rows = topRows(m)
        return VStack(alignment: .leading, spacing: 8) {
            Group {
                if rule.isExclusion {
                    Text("This exclusion would match ") + Text("\(m.count) activities").bold() + Text(" (\(DurationFormat.padded(secs))) in the last 7 days.")
                } else {
                    Text("This rule would match ") + Text("\(m.count) activities").bold()
                        + Text(" (\(DurationFormat.padded(secs))) in the last 7 days, ") + Text("\(moved)").bold()
                        + Text(" of them currently in other projects.")
                }
            }
            .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            ForEach(rows.indices, id: \.self) { i in
                let r = rows[i]
                HStack(spacing: 10) {
                    Text(r.when).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.muted).frame(width: 74, alignment: .leading)
                    Text(r.app).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(r.title).font(.system(size: 12)).foregroundStyle(Theme.ink3).lineLimit(1)
                    Spacer()
                    Text(DurationFormat.compact(r.seconds)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.muted)
                }
            }
            if rule.conditions.contains(where: { $0.field.isTimeField }) {
                Text("Rules with weekday or time-of-day conditions are evaluated row by row, so saving can take a moment on large histories.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accentBg.opacity(0.5)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.accentBorder.opacity(0.6)))
    }

    private struct Row { var when: String; var app: String; var title: String; var seconds: Double }

    /// Largest matching (app, title) groups, labelled with their latest start time.
    private func topRows(_ m: [Activity]) -> [Row] {
        var groups: [String: Row] = [:]
        var latest: [String: Double] = [:]
        let f = DateFormatter(); f.dateFormat = "EEE HH:mm"
        for a in m {
            let key = a.appName + "\u{1}" + (a.title ?? "")
            var g = groups[key] ?? Row(when: "", app: a.appName, title: a.title ?? a.domain ?? "", seconds: 0)
            g.seconds += a.duration
            if a.startAt > latest[key] ?? 0 { latest[key] = a.startAt; g.when = f.string(from: Date(unix: a.startAt)) }
            groups[key] = g
        }
        return Array(groups.values.sorted { $0.seconds > $1.seconds }.prefix(6))
    }
}
