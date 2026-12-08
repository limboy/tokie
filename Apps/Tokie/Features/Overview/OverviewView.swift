import SwiftUI
import TokieCore

struct OverviewView: View {
    @EnvironmentObject var app: AppModel
    @State private var rangeKind: RangeKind = .week
    @State private var report: UsageReport?

    enum RangeKind: String, CaseIterable, Identifiable {
        case today = "Today", week = "7 days", month = "30 days"
        var id: String { rawValue }
        var days: Int { switch self { case .today: 1; case .week: 7; case .month: 30 } }
    }

    private var range: DayRange { DayRange.days(endingOn: Date(), count: rangeKind.days) }

    private struct LoadKey: Hashable { var range: RangeKind; var version: Int }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 28)
                .padding(.vertical, 14)
                .background(WindowDragArea())
            Rectangle().fill(Theme.border).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let r = report {
                        kpis(r)
                        if rangeKind != .today { trend(r) }
                        HStack(alignment: .top, spacing: 20) {
                            list("Top apps", r.apps, note: "A browser counts as one app here.").frame(maxWidth: .infinity)
                            list("Top websites", r.sites, note: "Private windows never show a site or URL.").frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 20)
                .padding(.bottom, 28)
            }
        }
        .task(id: LoadKey(range: rangeKind, version: app.dataVersion)) {
            report = try? app.store.usage(range)
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Overview").font(.system(size: 22, weight: .bold)).tracking(-0.3)
                Text("\(DateText.range(range)) · same totals as the timeline, reports, CLI and MCP")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            .allowsHitTesting(false)
            Spacer()
            SegmentedPicker(options: RangeKind.allCases, selection: $rangeKind, label: { $0.rawValue })
            Button("Export…") { app.screen = .reports }.buttonStyle(SmallBorderedButtonStyle())
        }
    }

    // MARK: KPIs

    private func kpis(_ r: UsageReport) -> some View {
        let activeDays = r.byDay.filter { $0.seconds >= 60 }.count
        return HStack(spacing: 16) {
            kpi("Total tracked", DurationFormat.padded(r.trackedSeconds), "Time with an app in front, idle excluded")
            kpi("Daily average", DurationFormat.padded(activeDays > 0 ? r.trackedSeconds / Double(activeDays) : 0),
                activeDays == 1 ? "Over 1 day with activity" : "Over \(activeDays) days with activity")
            kpi("Top app", r.apps.first?.key.label ?? "—", r.apps.first.map { DurationFormat.padded($0.seconds) } ?? "Nothing yet")
            kpi("Top website", r.sites.first?.key.label ?? "—", r.sites.first.map { DurationFormat.padded($0.seconds) } ?? "No browser sites yet")
        }
    }

    private func kpi(_ label: String, _ value: String, _ note: String) -> some View {
        KPICard {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.system(size: 12)).foregroundStyle(Theme.muted)
                Text(value).font(.system(size: 22, weight: .bold)).tracking(-0.5).lineLimit(1).truncationMode(.middle)
                Text(note).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(2)
            }
        }
    }

    // MARK: Trend

    private func trend(_ r: UsageReport) -> some View {
        let days = r.byDay
        let maxHours = max(1, Int(((days.map(\.seconds).max() ?? 0) / 3600).rounded(.up)))
        let scale = Double(maxHours) * 3600
        let chartH: CGFloat = 160
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Daily trend").font(.system(size: 14, weight: .bold))
                Spacer()
                Text("hours tracked per day").font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            HStack(alignment: .bottom, spacing: days.count > 10 ? 3 : 12) {
                VStack(alignment: .trailing) {
                    Text("\(maxHours)h"); Spacer(); Text(maxHours / 2 == 0 ? "" : "\(maxHours / 2)h"); Spacer(); Text("0")
                }
                .font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.muted)
                .frame(height: chartH).padding(.bottom, 18)
                ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                    let isToday = Calendar.current.isDateInToday(d.day)
                    VStack(spacing: 4) {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 3).fill(isToday ? Theme.accent : Theme.accent.opacity(0.45))
                                .frame(height: d.seconds > 0 ? max(2, CGFloat(d.seconds / scale) * chartH) : 0)
                        }
                        .frame(height: chartH)
                        .help("\(DateText.short(d.day)): \(DurationFormat.compact(d.seconds))")
                        Text(dayLabel(d.day, index: i, count: days.count))
                            .font(.system(size: 10, weight: isToday ? .bold : .medium))
                            .foregroundStyle(isToday ? Theme.ink : Theme.muted)
                            .frame(height: 14)
                            .fixedSize()
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .sectionCard(padding: 18)
    }

    private func dayLabel(_ d: Date, index: Int, count: Int) -> String {
        if count <= 10 { return DateText.weekdayShort(d) }
        return index % 5 == 4 || index == count - 1 ? String(Calendar.current.component(.day, from: d)) : ""
    }

    // MARK: Lists

    private func list(_ title: String, _ stats: [UsageStat], note: String) -> some View {
        let rows = Array(stats.prefix(8))
        let maxV = max(1, rows.first?.seconds ?? 1)
        return VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 14, weight: .bold))
            if rows.isEmpty {
                Text("Nothing tracked in this range yet.").font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            ForEach(rows) { s in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        UsageLabel(key: s.key, size: 12, weight: .semibold)
                        Spacer()
                        Text(DurationFormat.padded(s.seconds)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink3)
                    }
                    ValueBar(fraction: s.seconds / maxV, color: Color(hex: s.key.colorHex))
                    if let top = s.details.first {
                        Text(top.title).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
            Text(note).font(.system(size: 11)).foregroundStyle(Theme.muted)
        }
        .sectionCard(padding: 18)
    }
}
