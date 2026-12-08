import SwiftUI
import TokieCore

struct OverviewView: View {
    @EnvironmentObject var app: AppModel
    @State private var rangeKind: RangeKind = .week
    @State private var report: Report?

    enum RangeKind: String, CaseIterable, Identifiable {
        case today = "Today", week = "7 days", month = "30 days"
        var id: String { rawValue }
        var days: Int { switch self { case .today: 1; case .week: 7; case .month: 30 } }
    }

    private var range: DayRange { DayRange.days(endingOn: Date(), count: rangeKind.days) }

    private struct LoadKey: Hashable { var range: RangeKind; var version: Int }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if let r = report {
                    kpis(r)
                    HStack(alignment: .top, spacing: 20) {
                        projects(r).frame(maxWidth: .infinity)
                        trend(r).frame(maxWidth: .infinity)
                    }
                    HStack(alignment: .top, spacing: 20) {
                        topApps(r).frame(maxWidth: .infinity)
                        topDomains(r).frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 30)
            .padding(.bottom, 28)
        }
        .task(id: LoadKey(range: rangeKind, version: app.dataVersion)) {
            report = try? ReportQueryService(store: app.store).report(range)
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Overview").font(.system(size: 22, weight: .bold)).tracking(-0.3)
                Text("\(DateText.range(range)) · same totals as the timeline, reports, CLI and MCP")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            Spacer()
            SegmentedPicker(options: RangeKind.allCases, selection: $rangeKind, label: { $0.rawValue })
            Button("Export…") { app.screen = .reports }.buttonStyle(SmallBorderedButtonStyle())
        }
    }

    // MARK: KPIs

    private func kpis(_ r: Report) -> some View {
        HStack(spacing: 16) {
            KPICard {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Total tracked").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    Text(DurationFormat.padded(r.totalSeconds)).font(.system(size: 26, weight: .bold)).tracking(-0.5)
                    Text("Mac activity ∪ time entries").font(.system(size: 11)).foregroundStyle(Theme.muted)
                }
            }
            KPICard {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Logged time entries").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    Text(DurationFormat.padded(r.loggedSeconds)).font(.system(size: 26, weight: .bold)).tracking(-0.5)
                    Text("\(r.totalSeconds > 0 ? Int((r.loggedSeconds / r.totalSeconds * 100).rounded()) : 0)% of tracked time")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                }
            }
            KPICard {
                HStack(spacing: 14) {
                    ScoreRing(score: r.productivityScore)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Productivity").font(.system(size: 12)).foregroundStyle(Theme.muted)
                        Text("Weighted by project rating. \(Int((r.uncategorizedFraction * 100).rounded()))% uncategorized, \(app.settings.countUncategorizedAsNeutral ? "counted as neutral" : "not counted").")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted).lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            KPICard {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Billable estimate").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    Text(currency(r.billableAmount)).font(.system(size: 26, weight: .bold)).tracking(-0.5)
                    Text(billableNote).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(2)
                }
            }
        }
    }

    private var billableNote: String {
        let billable = app.tree.projects.filter { $0.isBillable && $0.parentId == nil && !$0.isArchived }
        guard !billable.isEmpty else { return "No billable projects yet" }
        return billable.prefix(2).map { p in
            p.hourlyRate.map { "\(p.title) at \(currency($0))/h" } ?? p.title
        }.joined(separator: " · ")
    }

    // MARK: Projects

    private func projects(_ r: Report) -> some View {
        let rows = r.byProject.filter { $0.value >= 30 }.sorted { $0.value > $1.value }
        let maxV = rows.first?.value ?? 1
        return VStack(alignment: .leading, spacing: 12) {
            Text("Projects").font(.system(size: 14, weight: .bold))
            if rows.isEmpty { emptyText }
            ForEach(rows, id: \.key) { pid, secs in
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        ProjectDot(hex: app.projectColor(pid))
                        Text(app.projectName(pid)).font(.system(size: 12)).lineLimit(1)
                    }
                    .frame(width: 170, alignment: .leading)
                    ValueBar(fraction: secs / maxV, color: Color(hex: app.projectColor(pid)), height: 8)
                    Text(DurationFormat.padded(secs)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink3)
                        .frame(width: 64, alignment: .trailing)
                }
            }
        }
        .sectionCard(padding: 18)
    }

    // MARK: Trend

    private func trend(_ r: Report) -> some View {
        let days = r.byDay
        let totals = days.map { $0.byProject.values.reduce(0, +) }
        let maxHours = max(1, Int((((totals.max() ?? 0) / 3600)).rounded(.up)))
        let scale = Double(maxHours) * 3600
        let chartH: CGFloat = 180
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Daily trend").font(.system(size: 14, weight: .bold))
                Spacer()
                Text("hours per day, by project").font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            HStack(alignment: .bottom, spacing: days.count > 10 ? 3 : 12) {
                VStack(alignment: .trailing) {
                    Text("\(maxHours)h"); Spacer(); Text("\(maxHours / 2 == 0 ? "" : "\(maxHours / 2)h")"); Spacer(); Text("0")
                }
                .font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.muted)
                .frame(height: chartH).padding(.bottom, 18)
                ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                    let isToday = Calendar.current.isDateInToday(d.day)
                    VStack(spacing: 4) {
                        VStack(spacing: 1) {
                            Spacer(minLength: 0)
                            ForEach(stack(d.byProject), id: \.0) { root, secs in
                                Rectangle().fill(Color(hex: app.projectColor(root)))
                                    .frame(height: max(1, CGFloat(secs / scale) * chartH))
                            }
                        }
                        .frame(height: chartH)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        .help("\(DateText.short(d.day)): \(DurationFormat.compact(totals[i]))")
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

    /// Per-day totals grouped by top-level project, in a stable order (largest projects at the bottom).
    private func stack(_ byProject: [Int64?: Double]) -> [(Int64?, Double)] {
        var roots: [Int64?: Double] = [:]
        for (pid, s) in byProject { roots[pid.map { app.tree.rootId($0) }, default: 0] += s }
        let order = app.tree.children(of: nil).compactMap(\.id)
        let sorted = roots.filter { $0.value > 0 }.sorted { a, b in
            let ia = a.key.flatMap { order.firstIndex(of: $0) } ?? Int.max
            let ib = b.key.flatMap { order.firstIndex(of: $0) } ?? Int.max
            return ia > ib
        }
        return sorted.map { ($0.key, $0.value) }
    }

    private func dayLabel(_ d: Date, index: Int, count: Int) -> String {
        if count <= 10 { return DateText.weekdayShort(d) }
        return index % 5 == 4 || index == count - 1 ? String(Calendar.current.component(.day, from: d)) : ""
    }

    // MARK: Top apps / domains

    private func topApps(_ r: Report) -> some View {
        let rows = Array(r.topApps.prefix(6))
        let maxV = rows.first?.seconds ?? 1
        return VStack(alignment: .leading, spacing: 12) {
            Text("Top apps").font(.system(size: 14, weight: .bold))
            if rows.isEmpty { emptyText }
            ForEach(rows, id: \.self) { a in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        (Text(a.name).fontWeight(.semibold) + Text(" · \(app.projectName(a.projectId))").foregroundColor(Theme.muted))
                            .font(.system(size: 12)).lineLimit(1)
                        Spacer()
                        Text(DurationFormat.padded(a.seconds)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink3)
                    }
                    ValueBar(fraction: a.seconds / maxV, color: Color(hex: app.projectColor(a.projectId)))
                }
            }
        }
        .sectionCard(padding: 18)
    }

    private func topDomains(_ r: Report) -> some View {
        let rows = Array(r.topDomains.prefix(6))
        let maxV = rows.first?.seconds ?? 1
        return VStack(alignment: .leading, spacing: 12) {
            Text("Top domains").font(.system(size: 14, weight: .bold))
            if rows.isEmpty { emptyText }
            ForEach(rows, id: \.self) { d in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(d.domain).font(.system(size: 12, design: d.domain == PrivacyConstants.privateTitle ? .default : .monospaced)).lineLimit(1)
                        Spacer()
                        Text(DurationFormat.padded(d.seconds)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink3)
                    }
                    ValueBar(fraction: d.seconds / maxV, color: Color(hex: app.projectColor(d.projectId)))
                }
            }
            Text("Private windows are counted as “Private” and never show a URL.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted)
        }
        .sectionCard(padding: 18)
    }

    private var emptyText: some View {
        Text("Nothing tracked in this range yet.").font(.system(size: 12)).foregroundStyle(Theme.muted)
    }
}

struct ScoreRing: View {
    let score: Int?
    var body: some View {
        ZStack {
            Circle().stroke(Theme.track, lineWidth: 8)
            Circle().trim(from: 0, to: CGFloat(score ?? 0) / 100)
                .stroke(Theme.green, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(score.map(String.init) ?? "—").font(.system(size: 18, weight: .bold))
        }
        .frame(width: 64, height: 64)
        .padding(4)
        .accessibilityLabel("Productivity score \(score.map(String.init) ?? "unknown") of 100")
    }
}

func currency(_ v: Double) -> String {
    let f = NumberFormatter()
    f.numberStyle = .currency
    f.currencyCode = Locale.current.currency?.identifier ?? "USD"
    f.maximumFractionDigits = 0
    return f.string(from: NSNumber(value: v)) ?? "$\(Int(v))"
}
