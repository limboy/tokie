import Foundation

public enum ExportFormat: String, Sendable, CaseIterable, Identifiable {
    case csv, json, markdown
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .csv: "CSV"
        case .json: "JSON"
        case .markdown: "Markdown"
        }
    }

    public var fileExtension: String { self == .markdown ? "md" : rawValue }
}

public struct ExportOptions: Sendable, Equatable {
    /// Every activity row, not just the per-app and per-site totals.
    public var includeActivities = false
    /// Leave out window titles, page titles and paths.
    public var stripTitles = false
    public init() {}
}

/// CSV / JSON / Markdown export of tracked time. Totals come from `UsageReport`, the same numbers the UI shows.
public enum Exporter {
    public static func export(format: ExportFormat, report: UsageReport, activities: [Activity], options: ExportOptions) -> String {
        switch format {
        case .csv: csv(report: report, activities: activities, options: options)
        case .json: json(report: report, activities: activities, options: options)
        case .markdown: markdown(report: report, activities: activities, options: options)
        }
    }

    // MARK: CSV

    public static func csv(report: UsageReport, activities: [Activity], options: ExportOptions) -> String {
        var lines = ["kind,name,minutes"]
        for s in report.items {
            lines.append([s.key.isSite ? "site" : "app", s.key.label, String(Int((s.seconds / 60).rounded()))]
                .map(csvField).joined(separator: ","))
        }
        if options.includeActivities {
            lines.append("")
            lines.append("date,start,end,app,site,title,path,duration_sec")
            for a in sorted(activities) {
                let start = Date(unix: a.startAt), end = Date(unix: a.endAt)
                let title = a.isPrivate ? PrivacyConstants.privateTitle : (a.title ?? "")
                lines.append([TimeFormat.isoDay(start), TimeFormat.hm(start), TimeFormat.hm(end), a.appName,
                              a.isPrivate ? "" : (a.domain ?? ""), options.stripTitles ? "" : title,
                              options.stripTitles ? "" : (a.path ?? ""), String(Int(a.duration.rounded()))]
                    .map(csvField).joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func csvField(_ s: String) -> String {
        if s.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    // MARK: JSON

    public static func json(report: UsageReport, activities: [Activity], options: ExportOptions) -> String {
        let range = report.range
        var root: [String: Any] = [
            "from": TimeFormat.isoDay(range.start),
            "to": TimeFormat.isoDay(range.end.addingTimeInterval(-1)),
            "tracked_min": Int((report.trackedSeconds / 60).rounded()),
            "apps": report.apps.map { usageJSON($0, options) },
            "sites": report.sites.map { usageJSON($0, options) },
        ]
        if options.includeActivities {
            let iso = ISO8601DateFormatter()
            root["activities"] = sorted(activities).map { a -> [String: Any] in
                var d: [String: Any] = [
                    "start": iso.string(from: Date(unix: a.startAt)),
                    "end": iso.string(from: Date(unix: a.endAt)),
                    "app": a.appName,
                    "duration_sec": Int(a.duration.rounded()),
                ]
                if let dom = a.domain, !a.isPrivate { d["site"] = dom }
                if a.isPrivate { d["private"] = true }
                if !options.stripTitles, !a.isPrivate {
                    if let t = a.title { d["title"] = t }
                    if let p = a.path { d["path"] = p }
                }
                return d
            }
        }
        let data = (try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    static func usageJSON(_ s: UsageStat, _ options: ExportOptions) -> [String: Any] {
        var d: [String: Any] = ["name": s.key.label, "minutes": Int((s.seconds / 60).rounded())]
        if s.key.isSite { d["browsers"] = s.apps }
        if !options.stripTitles {
            d["top_titles"] = s.details.map { ["title": $0.title, "minutes": Int(($0.seconds / 60).rounded())] }
        }
        return d
    }

    // MARK: Markdown

    public static func markdown(report: UsageReport, activities: [Activity], options: ExportOptions) -> String {
        let range = report.range
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        let lastDay = range.end.addingTimeInterval(-1)
        let heading = range.days.count == 1
            ? "## " + DateFormatter.localizedString(from: range.start, dateStyle: .full, timeStyle: .none)
            : "## \(f.string(from: range.start)) – \(f.string(from: lastDay)), \(Calendar.current.component(.year, from: lastDay))"
        var out = [heading, "", "**Tracked:** \(DurationFormat.padded(report.trackedSeconds))", ""]
        func section(_ title: String, _ stats: [UsageStat]) {
            guard !stats.isEmpty else { return }
            out.append("### \(title)")
            for s in stats {
                out.append("- \(s.key.label) — \(DurationFormat.padded(s.seconds))")
                if !options.stripTitles {
                    for d in s.details.prefix(3) { out.append("  - \(d.title) (\(DurationFormat.compact(d.seconds)))") }
                }
            }
            out.append("")
        }
        section("Apps", report.apps)
        section("Websites", report.sites)
        if options.includeActivities {
            out.append("### Activity")
            for a in sorted(activities) {
                let what = options.stripTitles || a.isPrivate ? (a.isPrivate ? PrivacyConstants.privateTitle : "") : (a.title ?? "")
                let site = a.isPrivate ? "" : (a.domain.map { " · \($0)" } ?? "")
                out.append("- \(TimeFormat.hm(Date(unix: a.startAt)))–\(TimeFormat.hm(Date(unix: a.endAt))) \(a.appName)\(site)\(what.isEmpty ? "" : " · \(what)")")
            }
            out.append("")
        }
        return out.joined(separator: "\n")
    }

    static func sorted(_ activities: [Activity]) -> [Activity] { activities.filter { !$0.isIdle }.sorted { $0.startAt < $1.startAt } }
}
