import AppKit
import SwiftUI
import TokieCore
import UniformTypeIdentifiers

struct ReportsView: View {
    @EnvironmentObject var app: AppModel

    enum Period: String, CaseIterable, Identifiable {
        case today = "Today", last7 = "Last 7 days", thisMonth = "This month", lastMonth = "Last month", custom = "Custom…"
        var id: String { rawValue }
    }

    @State private var period: Period = .last7
    @State private var customFrom = Calendar.current.date(byAdding: .day, value: -6, to: Date()) ?? Date()
    @State private var customTo = Date()
    @State private var activities: [Activity] = []
    @State private var report: UsageReport?
    @State private var format: ExportFormat = .markdown
    @State private var options = ExportOptions()
    @State private var copied = false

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

    private var hasData: Bool {
        guard let report else { return false }
        return report.trackedSeconds > 0 || activities.contains { !$0.isIdle }
    }

    private var summaryText: String {
        guard let report else { return "Loading…" }
        guard hasData else { return "Nothing tracked in this range." }
        var parts = ["\(DurationFormat.compact(report.trackedSeconds)) tracked"]
        let appCount = report.apps.count
        if appCount > 0 { parts.append("\(appCount) \(appCount == 1 ? "app" : "apps")") }
        let siteCount = report.sites.count
        if siteCount > 0 { parts.append("\(siteCount) \(siteCount == 1 ? "website" : "websites")") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        SettingsForm {
            Section {
                Picker("Period", selection: $period) {
                    ForEach(Period.allCases) { p in
                        Text(p.rawValue).tag(p)
                    }
                }
                if period == .custom {
                    LabeledContent("Dates") {
                        HStack(spacing: 6) {
                            DatePicker("From", selection: $customFrom, displayedComponents: .date)
                                .labelsHidden()
                                .fixedSize()
                            Text("–").foregroundStyle(.secondary)
                            DatePicker("To", selection: $customTo, displayedComponents: .date)
                                .labelsHidden()
                                .fixedSize()
                        }
                    }
                }
                LabeledContent("Format") {
                    Picker("Format", selection: $format) {
                        ForEach(ExportFormat.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                Toggle("Include every activity row", isOn: $options.includeActivities)
                Toggle("Strip window titles and paths", isOn: $options.stripTitles)
            }

            Section {
                LabeledContent {
                    HStack(spacing: 8) {
                        Button(copied ? "Copied" : "Copy", action: copy)
                        Button("Export \(format.label)…", action: save)
                            .buttonStyle(.borderedProminent)
                    }
                    .disabled(!hasData)
                } label: {
                    Text(DateText.range(range))
                    Text(summaryText)
                }
            }
        }
        .toggleStyle(.switch)
        .onChange(of: customFrom) { _, newValue in
            if newValue > customTo { customTo = newValue }
        }
        .onChange(of: customTo) { _, newValue in
            if newValue < customFrom { customFrom = newValue }
        }
        .task(id: LoadKey(start: range.start, end: range.end, version: app.dataVersion)) {
            guard let store = app.store else {
                activities = []
                report = nil
                return
            }
            let loaded = (try? store.activities(from: range.start, to: range.end)) ?? []
            activities = loaded
            report = UsageReport.compute(range: range, activities: loaded)
        }
    }

    private func copy() {
        guard let report else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Exporter.export(format: format, report: report, activities: activities, options: options),
                                       forType: .string)
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
    }

    private func save() {
        guard let report else { return }
        let panel = NSSavePanel()
        let lastDay = report.range.end.addingTimeInterval(-1)
        let startDay = TimeFormat.isoDay(report.range.start)
        let endDay = TimeFormat.isoDay(lastDay)
        let stem = startDay == endDay ? "tokie-\(startDay)" : "tokie-\(startDay)-to-\(endDay)"
        panel.nameFieldStringValue = "\(stem).\(format.fileExtension)"
        if let t = UTType(filenameExtension: format.fileExtension) { panel.allowedContentTypes = [t] }
        let text = Exporter.export(format: format, report: report, activities: activities, options: options)
        panel.begin { resp in
            guard resp == .OK, let url = panel.url else { return }
            do { try text.write(to: url, atomically: true, encoding: .utf8) } catch {
                Task { @MainActor in app.alert = AppAlert(title: "Export failed", message: error.localizedDescription) }
            }
        }
    }
}
