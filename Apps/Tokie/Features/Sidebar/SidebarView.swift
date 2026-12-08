import SwiftUI
import TokieCore

struct SidebarView: View {
    @EnvironmentObject var model: AppModel
    @State private var collapsed: Set<String> = []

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
                SectionLabel("Today").padding(.horizontal, 10).padding(.bottom, 6)
                ScrollView {
                    let hasExpandable = rows.contains { !sites(for: $0).isEmpty }
                    VStack(spacing: 0) {
                        ForEach(rows) { stat in
                            let childSites = sites(for: stat)
                            appRow(stat, sites: childSites, reserveChevron: hasExpandable)
                            if !childSites.isEmpty && !collapsed.contains(stat.key.label) {
                                ForEach(childSites) { site in
                                    siteRow(site, reserveChevron: hasExpandable)
                                }
                            }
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

    /// Apps with at least a minute today, longest first (websites appear nested under their browser).
    private var rows: [UsageStat] {
        Array((model.today?.apps ?? []).filter { $0.seconds >= 60 }.prefix(12))
    }

    private func sites(for appStat: UsageStat) -> [UsageStat] {
        Array((model.today?.sitesByApp[appStat.key.label] ?? []).filter { $0.seconds >= 60 }.prefix(6))
    }

    private func appRow(_ stat: UsageStat, sites: [UsageStat], reserveChevron: Bool) -> some View {
        let on = model.focus == stat.key && model.screen == .review
        let isOpen = !collapsed.contains(stat.key.label)
        return HStack(spacing: 2) {
            if !sites.isEmpty {
                Button {
                    if isOpen { collapsed.insert(stat.key.label) } else { collapsed.remove(stat.key.label) }
                } label: {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.muted)
                        .frame(width: 12, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isOpen ? "Hide websites" : "Show websites")
            } else if reserveChevron {
                Color.clear.frame(width: 12, height: 24)
            }
            Button { model.toggleFocus(stat.key) } label: {
                HStack(spacing: 4) {
                    UsageLabel(key: stat.key, weight: on ? .semibold : .regular)
                    Spacer(minLength: 4)
                    Text(DurationFormat.padded(stat.seconds)).font(Theme.mono).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(on ? "Show all activity" : "Show only \(stat.key.label) on today’s timeline")
        }
        .padding(.leading, reserveChevron ? 4 : 8)
        .padding(.trailing, 8)
        .background(RoundedRectangle(cornerRadius: 7).fill(on ? Theme.selectedRow : .clear))
    }

    private func siteRow(_ site: UsageStat, reserveChevron: Bool) -> some View {
        let on = model.focus == site.key && model.screen == .review
        return Button { model.toggleFocus(site.key) } label: {
            HStack(spacing: 4) {
                UsageLabel(key: site.key, size: 12, weight: on ? .semibold : .regular)
                Spacer(minLength: 4)
                Text(DurationFormat.compact(site.seconds)).font(Theme.mono).foregroundStyle(Theme.muted)
            }
            .padding(.leading, reserveChevron ? 24 : 18)
            .padding(.trailing, 8)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 7).fill(on ? Theme.selectedRow : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(on ? "Show all activity" : "Show only \(site.key.label) on today’s timeline")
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
        var parts = [String(format: "%.1f%% CPU", h.cpuPercent)]
        if let w = h.lastWriteAt {
            let ago = max(0, Int(Date().unix - w))
            parts.append(ago < 90 ? "last write \(ago)s ago" : "last write \(ago / 60)m ago")
        }
        return parts.joined(separator: " · ")
    }
}
