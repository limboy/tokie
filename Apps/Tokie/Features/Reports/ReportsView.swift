import AppKit
import SwiftUI
import TokieCore
import UniformTypeIdentifiers

struct ReportsView: View {
    @EnvironmentObject var app: AppModel

    enum Period: String, CaseIterable, Identifiable {
        case last7 = "Last 7 days", thisMonth = "This month", lastMonth = "Last month", custom = "Custom…"
        var id: String { rawValue }
    }

    enum BillFilter: String, CaseIterable, Identifiable {
        case all = "All", unbilled = "Unbilled", billed = "Billed", nonBillable = "Non-billable"
        var id: String { rawValue }
        var status: BillingStatus? {
            switch self {
            case .all: nil
            case .unbilled: .unbilled
            case .billed: .billed
            case .nonBillable: .nonBillable
            }
        }
    }

    @State private var period: Period = .last7
    @State private var customFrom = Calendar.current.date(byAdding: .day, value: -6, to: Date()) ?? Date()
    @State private var customTo = Date()
    @State private var bill: BillFilter = .all
    @State private var hiddenRoots: Set<Int64?> = []
    @State private var entries: [TaskEntry] = []
    @State private var activities: [Activity] = []
    @State private var format: ExportFormat = .markdown
    @State private var options = ExportOptions()
    @State private var now = Date()

    private var range: DayRange {
        let cal = Calendar.current
        switch period {
        case .last7: return DayRange.days(endingOn: Date(), count: 7)
        case .thisMonth:
            let start = cal.date(from: cal.dateComponents([.year, .month], from: Date()))!
            return DayRange(start: start, end: DayRange.day(containing: Date()).end)
        case .lastMonth:
            let thisStart = cal.date(from: cal.dateComponents([.year, .month], from: Date()))!
            let start = cal.date(byAdding: .month, value: -1, to: thisStart)!
            return DayRange(start: start, end: thisStart)
        case .custom:
            let a = min(customFrom, customTo), b = max(customFrom, customTo)
            return DayRange(start: cal.startOfDay(for: a), end: DayRange.day(containing: b).end)
        }
    }

    private struct LoadKey: Hashable { var start: Date; var end: Date; var version: Int }

    private func root(_ id: Int64?) -> Int64? { id.map { app.tree.rootId($0) } }

    private var filtered: [TaskEntry] {
        entries.filter { e in
            !hiddenRoots.contains(root(e.projectId)) && (bill.status == nil || e.billingStatus == bill.status)
        }
        .sorted { $0.startAt > $1.startAt }
    }

    private var exportActivities: [Activity] {
        activities.filter { !hiddenRoots.contains(root($0.projectId)) }
    }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Reports").font(.system(size: 22, weight: .bold)).tracking(-0.3)
                    filters
                    chips
                    summary
                    table
                }
                .padding(.horizontal, 28).padding(.top, 30).padding(.bottom, 28)
            }
            Rectangle().fill(Theme.border).frame(width: 1)
            exportPanel.frame(width: 340).background(Theme.panel)
        }
        .task(id: LoadKey(start: range.start, end: range.end, version: app.dataVersion)) {
            now = Date()
            entries = (try? app.store.entries(from: range.start, to: range.end)) ?? []
            activities = (try? app.store.activities(from: range.start, to: range.end)) ?? []
        }
    }

    // MARK: Filters

    private var filters: some View {
        HStack(spacing: 12) {
            Picker("", selection: $period) {
                ForEach(Period.allCases) { p in
                    Text(p == .last7 ? DateText.range(DayRange.days(endingOn: Date(), count: 7)) : p.rawValue).tag(p)
                }
            }
            .labelsHidden().fixedSize()
            if period == .custom {
                DatePicker("", selection: $customFrom, displayedComponents: .date).labelsHidden().fixedSize()
                Text("–").foregroundStyle(Theme.muted)
                DatePicker("", selection: $customTo, displayedComponents: .date).labelsHidden().fixedSize()
            }
            Picker("", selection: .constant(0)) { Text("This Mac").tag(0) }
                .labelsHidden().fixedSize()
                .help("Screen Time import from iPhone and iPad arrives in a later release.")
            SegmentedPicker(options: BillFilter.allCases, selection: $bill, label: { $0.rawValue })
            Spacer()
        }
    }

    private var chips: some View {
        let roots: [Int64?] = {
            var seen: [Int64?] = []
            for e in entries {
                let r = root(e.projectId)
                if !seen.contains(r) { seen.append(r) }
            }
            let order = app.tree.children(of: nil).compactMap(\.id)
            return seen.sorted { ($0.flatMap { order.firstIndex(of: $0) } ?? Int.max) < ($1.flatMap { order.firstIndex(of: $0) } ?? Int.max) }
        }()
        return FlowRow(spacing: 8) {
            ForEach(roots, id: \.self) { r in
                let off = hiddenRoots.contains(r)
                Button {
                    if off { hiddenRoots.remove(r) } else { hiddenRoots.insert(r) }
                } label: {
                    HStack(spacing: 6) {
                        ProjectDot(hex: app.projectColor(r), size: 8)
                        Text(r == nil ? "No project" : app.projectName(r)).font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(Capsule().fill(off ? .clear : Theme.canvas))
                    .overlay(Capsule().stroke(off ? Theme.border2 : Theme.border2, style: StrokeStyle(lineWidth: 1, dash: off ? [3, 2] : [])))
                    .opacity(off ? 0.45 : 1)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var summary: some View {
        let rows = filtered
        let total = rows.reduce(0) { $0 + $1.duration(now: now.unix) }
        let amount = rows.reduce(0.0) { sum, e in
            guard e.billingStatus != .nonBillable, let pid = e.projectId,
                  let rate = ProductivityCalculator.billableRate(pid, app.tree) else { return sum }
            return sum + e.duration(now: now.unix) / 3600 * rate
        }
        return HStack(spacing: 16) {
            stat("Entries", "\(rows.count)")
            stat("Duration", DurationFormat.padded(total))
            stat("Billable amount", currency(amount))
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.muted)
            Text(value).font(.system(size: 22, weight: .bold)).tracking(-0.4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.canvas))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))
    }

    private var table: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Date").frame(width: 70, alignment: .leading)
                Text("Entry").frame(maxWidth: .infinity, alignment: .leading)
                Text("Project").frame(width: 190, alignment: .leading)
                Text("Status").frame(width: 110, alignment: .leading)
                Text("Duration").frame(width: 70, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
            .textCase(.uppercase)
            .padding(.horizontal, 14).frame(height: 34)
            .background(Theme.panel)
            Rectangle().fill(Theme.border).frame(height: 1)
            if filtered.isEmpty {
                Text("No time entries match these filters.").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity).padding(24)
            }
            ForEach(filtered) { e in
                HStack(spacing: 12) {
                    Text(DateText.short(Date(unix: e.startAt))).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink3)
                        .frame(width: 70, alignment: .leading)
                    Text(e.title).font(.system(size: 12, weight: .medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 6) {
                        ProjectDot(hex: app.projectColor(e.projectId), size: 8)
                        Text(app.projectName(e.projectId)).font(.system(size: 12)).lineLimit(1)
                    }
                    .frame(width: 190, alignment: .leading)
                    Menu {
                        ForEach(BillingStatus.allCases, id: \.self) { s in
                            Button(s.label) { var x = e; x.billingStatus = s; app.write { _ = try $0.save(x) } }
                        }
                    } label: { BillingBadge(status: e.billingStatus) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .frame(width: 110, alignment: .leading)
                    Text(DurationFormat.padded(e.duration(now: now.unix))).font(.system(size: 12, design: .monospaced))
                        .frame(width: 70, alignment: .trailing)
                }
                .padding(.horizontal, 14).frame(height: 38)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
                .contextMenu {
                    Button("Show in Review") { app.reviewDay = Calendar.current.startOfDay(for: Date(unix: e.startAt)); app.screen = .review }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.canvas))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))
    }

    // MARK: Export

    private var exportText: String {
        var opts = options
        if !opts.includeEntries && !opts.includeActivities { opts.includeEntries = true }
        return Exporter(tree: app.tree).export(format: format, range: range, entries: opts.includeEntries ? filtered.reversed() : [],
                                               activities: opts.includeActivities ? exportActivities : [], options: opts, now: now)
    }

    private var exportPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Export").font(.system(size: 16, weight: .bold)).padding(.top, 22)
            HStack(spacing: 6) {
                ForEach(ExportFormat.allCases) { f in
                    let on = format == f
                    Button { if f.isAvailable { format = f } } label: {
                        Text(f.label).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(on ? Theme.primaryButtonText : (f.isAvailable ? Theme.ink : Theme.muted))
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 7).fill(on ? Theme.primaryButton : Theme.canvas))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(on ? Theme.primaryButton : Theme.border2))
                    }
                    .buttonStyle(.plain)
                    .help(f.isAvailable ? "" : "\(f.label) export arrives in a later release.")
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel("Include")
                Toggle("Time entries", isOn: $options.includeEntries)
                Toggle("Raw app activity", isOn: $options.includeActivities)
                Toggle("Group by project", isOn: $options.groupByProject)
                Toggle("Strip window titles", isOn: $options.stripTitles)
            }
            .toggleStyle(.checkbox).font(.system(size: 12))
            SectionLabel("Preview")
            CodeBlock(text: String(exportText.prefix(6000)))
                .frame(maxHeight: .infinity)
            Button { save() } label: { Text("Export \(format.label)…").frame(maxWidth: .infinity) }
                .buttonStyle(PrimaryButtonStyle())
            HStack(spacing: 4) {
                Text("Same as").font(.system(size: 11)).foregroundStyle(Theme.muted)
                Text(cliHint).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).lineLimit(2)
            }
        }
        .padding(.horizontal, 18).padding(.bottom, 18)
    }

    private var cliHint: String {
        var s = "tokie export --format \(format == .markdown ? "md" : format.rawValue) --from \(TimeFormat.isoDay(range.start)) --to \(TimeFormat.isoDay(range.end.addingTimeInterval(-1)))"
        if options.includeActivities { s += " --activities" }
        if options.stripTitles { s += " --strip-titles" }
        if !options.groupByProject { s += " --no-group" }
        return s
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "tokie-\(TimeFormat.isoDay(range.start))-to-\(TimeFormat.isoDay(range.end.addingTimeInterval(-1))).\(format.fileExtension)"
        if let t = UTType(filenameExtension: format.fileExtension) { panel.allowedContentTypes = [t] }
        let text = exportText
        panel.begin { resp in
            guard resp == .OK, let url = panel.url else { return }
            do { try text.write(to: url, atomically: true, encoding: .utf8) } catch {
                Task { @MainActor in app.alert = AppAlert(title: "Export failed", message: error.localizedDescription) }
            }
        }
    }
}

/// Simple wrapping row layout for chips.
struct FlowRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { y += rowH + spacing; x = 0; rowH = 0 }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { y += rowH + spacing; x = bounds.minX; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}
