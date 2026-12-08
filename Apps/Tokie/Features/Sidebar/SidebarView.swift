import SwiftUI
import TokieCore
import UniformTypeIdentifiers

/// Payload for dragging activity segments from the timeline onto a project.
enum ActivityDrag {
    static let prefix = "tokie-activities:"
    static func encode(_ ids: [Int64]) -> String { prefix + ids.map(String.init).joined(separator: ",") }
    static func decode(_ s: String) -> [Int64]? {
        guard s.hasPrefix(prefix) else { return nil }
        return s.dropFirst(prefix.count).split(separator: ",").compactMap { Int64($0) }
    }
}

struct SidebarView: View {
    @EnvironmentObject var model: AppModel
    @State private var dropTarget: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Color.clear.frame(height: 18) // traffic lights
            HStack(spacing: 10) {
                LogoMark()
                Text("Tokie").font(.system(size: 16, weight: .bold)).tracking(-0.2)
            }
            .padding(.horizontal, 6)

            VStack(spacing: 2) {
                ForEach(AppModel.Screen.allCases) { s in
                    let on = model.screen == s
                    Button { model.screen = s } label: {
                        HStack(spacing: 10) {
                            Image(systemName: s.icon).font(.system(size: 13)).frame(width: 16)
                            Text(s.title).font(.system(size: 13, weight: on ? .semibold : .medium))
                            Spacer()
                        }
                        .foregroundStyle(on ? Theme.ink : Theme.ink2)
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 7).fill(on ? Theme.selectedRow : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                SectionLabel("Projects · today").padding(.horizontal, 10).padding(.bottom, 6)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(rows, id: \.id) { row in
                            projectRow(row)
                        }
                        if rows.isEmpty {
                            Text("Nothing tracked yet today.")
                                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
                        }
                    }
                }
                .scrollIndicators(.never)
            }

            Spacer(minLength: 0)
            HelperStatusCard()
        }
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .padding(.bottom, 16)
        .frame(width: 232)
        .frame(maxHeight: .infinity)
        .background(Theme.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(Theme.border).frame(width: 1) }
    }

    private struct Row { var id: Int64?; var name: String; var color: String; var seconds: Double; var depth: Int }

    /// Projects with time today, with subtree totals; children indented under parents.
    private var rows: [Row] {
        let byProject = model.todayByProject
        func total(_ id: Int64) -> Double { model.tree.subtree(id).reduce(0) { $0 + (byProject[$1] ?? 0) } }
        var out: [Row] = []
        for (p, depth) in model.tree.flattened(includeArchived: true) where depth <= 1 {
            guard let id = p.id else { continue }
            let t = total(id)
            if t >= 60 { out.append(Row(id: id, name: p.title, color: p.colorHex, seconds: t, depth: depth)) }
        }
        if let u = byProject[nil], u >= 60 { out.append(Row(id: nil, name: "Uncategorized", color: "#ADB5BD", seconds: u, depth: 0)) }
        return out
    }

    @ViewBuilder private func projectRow(_ row: Row) -> some View {
        HStack(spacing: 10) {
            ProjectDot(hex: row.color)
            Text(row.name).font(.system(size: 13)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            Text(DurationFormat.padded(row.seconds)).font(Theme.mono).foregroundStyle(Theme.muted)
        }
        .padding(.leading, 10 + CGFloat(row.depth) * 20)
        .padding(.trailing, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7).fill(dropTarget == row.id && row.id != nil ? Theme.accentBg : .clear))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(dropTarget == row.id && row.id != nil ? Theme.accent : .clear))
        .dropDestination(for: String.self) { items, _ in
            guard let pid = row.id, let ids = items.compactMap(ActivityDrag.decode).first, !ids.isEmpty else { return false }
            model.write { try $0.assign(activityIds: ids, to: pid) }
            return true
        } isTargeted: { on in
            dropTarget = on ? row.id : (dropTarget == row.id ? nil : dropTarget)
        }
    }
}

struct HelperStatusCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(dotColor).frame(width: 8, height: 8)
                Text(title).font(.system(size: 12, weight: .semibold))
            }
            Text(detail).font(.system(size: 11)).foregroundStyle(Theme.muted).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            if model.helper == nil {
                HStack(spacing: 8) {
                    Button("Start helper") { HelperManager.shared.ensureRunning(); HelperManager.shared.launchDirectly()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { model.refreshHelper() }
                    }
                    if HelperManager.shared.requiresApproval {
                        Button("Login Items…") { HelperManager.shared.openLoginItemsSettings() }
                    }
                }
                .controlSize(.small)
            } else if let h = model.helper, h.paused {
                Button("Resume tracking") { model.helperCall("resume") }.controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.canvas))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))
    }

    private var dotColor: Color {
        guard let h = model.helper else { return Theme.red }
        return h.paused ? Theme.amber : Theme.green
    }

    private var title: String {
        guard let h = model.helper else { return "Not tracking" }
        if h.paused { return h.pausedUntil.map { "Paused until \(TimeFormat.clock(Date(unix: $0)))" } ?? "Paused" }
        return h.idle ? "Idle" : "Tracking"
    }

    private var detail: String {
        guard let h = model.helper else {
            return "TokieHelper isn’t running, so nothing is being recorded."
        }
        var parts = ["TokieHelper running", String(format: "%.1f%% CPU", h.cpuPercent)]
        if let w = h.lastWriteAt {
            let ago = max(0, Int(Date().unix - w))
            parts.append(ago < 90 ? "last write \(ago)s ago" : "last write \(ago / 60)m ago")
        }
        return parts.joined(separator: " · ")
    }
}
