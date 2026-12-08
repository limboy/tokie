import AppKit
import SwiftUI
import TokieCore
import UniformTypeIdentifiers

struct ReportsView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.openWindow) private var openWindow

    enum Period: String, CaseIterable, Identifiable {
        case today = "Today", last7 = "Last 7 days", thisMonth = "This month", lastMonth = "Last month", custom = "Custom…"
        var id: String { rawValue }
    }

    enum Grouping: String, CaseIterable, Identifiable {
        case all = "Apps & websites", apps = "Apps", sites = "Websites"
        var id: String { rawValue }
    }

    @State private var period: Period = .last7
    @State private var customFrom = Calendar.current.date(byAdding: .day, value: -6, to: Date()) ?? Date()
    @State private var customTo = Date()
    @State private var grouping: Grouping = .apps
    @State private var activities: [Activity] = []
    @State private var report: UsageReport?
    @State private var expanded: Set<UsageKey> = []
    @State private var format: ExportFormat = .markdown
    @State private var options = ExportOptions()

    private var range: DayRange {
        let cal = Calendar.current
        switch period {
        case .today: return DayRange.day(containing: Date())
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

    private var rows: [UsageStat] {
        guard let r = report else { return [] }
        switch grouping {
        case .all: return r.items
        case .apps: return r.apps
        case .sites: return r.sites
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    filters
                    summary
                    table
                }
                .padding(.horizontal, 24).padding(.vertical, 20)
            }
            Rectangle().fill(Theme.border).frame(width: 1)
            exportPanel.frame(width: 340).background(Theme.panel)
        }
        .task(id: LoadKey(start: range.start, end: range.end, version: app.dataVersion)) {
            activities = (try? app.store.activities(from: range.start, to: range.end)) ?? []
            let r = UsageReport.compute(range: range, activities: activities)
            app.store.assignUsageColors((r.apps + r.sites).map(\.key.label))
            report = r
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
            SegmentedPicker(options: Grouping.allCases, selection: $grouping, label: { $0.rawValue })
            Spacer()
        }
    }

    private var summary: some View {
        HStack(spacing: 16) {
            stat("Tracked", DurationFormat.compact(report?.trackedSeconds ?? 0))
            stat("Apps", "\(report?.apps.count ?? 0)")
            stat("Websites", "\(report?.sites.count ?? 0)")
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.muted)
            Text(value).font(Theme.figures(22, weight: .bold)).tracking(-0.4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.canvas))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))
    }

    private var table: some View {
        let tracked = max(1, report?.trackedSeconds ?? 1)
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(grouping == .sites ? "Website" : grouping == .apps ? "App" : "App or website").frame(maxWidth: .infinity, alignment: .leading)
                Text("Share").frame(width: 160, alignment: .leading)
                Text("Time").frame(width: 70, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
            .textCase(.uppercase)
            .padding(.horizontal, 14).frame(height: 34)
            .background(Theme.panel)
            Rectangle().fill(Theme.border).frame(height: 1)
            if rows.isEmpty {
                Text("Nothing was tracked in this range.").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity).padding(24)
            }
            ForEach(rows) { s in
                let open = expanded.contains(s.key)
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        guard !s.details.isEmpty else { return }
                        withAnimation(.easeOut(duration: 0.15)) {
                            if open { expanded.remove(s.key) } else { expanded.insert(s.key) }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            HStack(spacing: 6) {
                                Image(systemName: open ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 10)
                                    .opacity(s.details.isEmpty ? 0 : 1)
                                UsageLabel(key: s.key, size: 12, weight: .medium)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            HStack(spacing: 8) {
                                ValueBar(fraction: s.seconds / tracked, color: Theme.usage(s.key), height: 6)
                                Text("\(Int((s.seconds / tracked * 100).rounded()))%").font(Theme.figures(11))
                                    .foregroundStyle(Theme.ink3).frame(width: 34, alignment: .trailing)
                            }
                            .frame(width: 160)
                            Text(DurationFormat.compact(s.seconds)).font(Theme.figures(12, weight: .medium))
                                .frame(width: 70, alignment: .trailing)
                        }
                        .padding(.horizontal, 14).frame(height: 38)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(TableRowStyle())
                    if open {
                        ForEach(s.details, id: \.self) { d in
                            HStack(spacing: 12) {
                                Text(d.title).font(.system(size: 12)).foregroundStyle(Theme.ink3).lineLimit(1).truncationMode(.middle)
                                    .help(d.title)
                                    .padding(.leading, 34).frame(maxWidth: .infinity, alignment: .leading)
                                Text(DurationFormat.compact(d.seconds)).font(Theme.figures(12)).foregroundStyle(Theme.ink3)
                                    .frame(width: 70, alignment: .trailing)
                            }
                            .padding(.horizontal, 14).frame(height: 28)
                        }
                        .padding(.bottom, 6)
                    }
                }
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
                .contextMenu {
                    Button("Highlight on timeline") { app.focus = s.key; openWindow(id: "main") }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.canvas))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))
    }

    // MARK: Export

    private var exportText: String {
        guard let report else { return "" }
        return Exporter.export(format: format, report: report, activities: activities, options: options)
    }

    private var exportPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Export").font(.system(size: 15, weight: .bold)).padding(.top, 18)
            HStack(spacing: 6) {
                ForEach(ExportFormat.allCases) { f in
                    let on = format == f
                    Button { format = f } label: {
                        Text(f.label).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(on ? Theme.primaryButtonText : Theme.ink)
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 7).fill(on ? Theme.primaryButton : Theme.canvas))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(on ? Theme.primaryButton : Theme.border2))
                    }
                    .buttonStyle(.plain)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel("Include")
                Toggle("Every activity row", isOn: $options.includeActivities)
                Toggle("Strip window titles and paths", isOn: $options.stripTitles)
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

/// Full-width table row with a hover wash and no rounded corners.
private struct TableRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { RowBody(configuration: configuration) }

    private struct RowBody: View {
        let configuration: Configuration
        @State private var hovered = false
        var body: some View {
            configuration.label
                .background(hovered || configuration.isPressed ? Theme.panel : .clear)
                .onHover { hovered = $0 }
        }
    }
}
