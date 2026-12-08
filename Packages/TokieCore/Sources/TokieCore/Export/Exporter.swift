import Foundation

public enum ExportFormat: String, Sendable, CaseIterable, Identifiable {
    case csv, json, markdown, pdf, xlsx
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .csv: "CSV"
        case .json: "JSON"
        case .markdown: "Markdown"
        case .pdf: "PDF"
        case .xlsx: "XLSX"
        }
    }

    public var fileExtension: String { self == .markdown ? "md" : rawValue }
    /// PDF and XLSX are scheduled for M7.
    public var isAvailable: Bool { self == .csv || self == .json || self == .markdown }
}

public struct ExportOptions: Sendable, Equatable {
    public var includeEntries = true
    public var includeActivities = false
    public var groupByProject = true
    public var stripTitles = false
    public init() {}
}

/// CSV / JSON / Markdown exporters (§M5). Numbers come from the same `ReportQueryService` as the UI.
public struct Exporter: Sendable {
    public let tree: ProjectTree
    public init(tree: ProjectTree) { self.tree = tree }

    public func export(format: ExportFormat, range: DayRange, entries: [TaskEntry], activities: [Activity],
                       options: ExportOptions, now: Date = Date()) -> String {
        switch format {
        case .csv: return csv(entries: entries, activities: activities, options: options, now: now)
        case .json: return json(range: range, entries: entries, activities: activities, options: options, now: now)
        case .markdown, .pdf, .xlsx: return markdown(range: range, entries: entries, activities: activities, options: options, now: now)
        }
    }

    // MARK: CSV

    public func csv(entries: [TaskEntry], activities: [Activity], options: ExportOptions, now: Date = Date()) -> String {
        var lines: [String] = []
        if options.includeEntries {
            lines.append("date,start,end,title,project,billing_status,duration_min,notes")
            for e in sorted(entries) {
                let start = Date(unix: e.startAt), end = Date(unix: e.effectiveEnd(now: now.unix))
                lines.append([TimeFormat.isoDay(start), TimeFormat.hm(start), TimeFormat.hm(end),
                              options.stripTitles ? "" : e.title, tree.path(e.projectId), e.billingStatus.rawValue,
                              String(Int((e.duration(now: now.unix) / 60).rounded())), options.stripTitles ? "" : (e.notes ?? "")]
                    .map(Self.csvField).joined(separator: ","))
            }
        }
        if options.includeActivities {
            if !lines.isEmpty { lines.append("") }
            lines.append("date,start,end,app,title,path,project,duration_sec")
            for a in activities {
                let start = Date(unix: a.startAt), end = Date(unix: a.endAt)
                lines.append([TimeFormat.isoDay(start), TimeFormat.hm(start), TimeFormat.hm(end), a.appName,
                              options.stripTitles ? "" : (a.title ?? ""), options.stripTitles ? "" : (a.path ?? ""),
                              tree.path(a.projectId), String(Int(a.duration.rounded()))]
                    .map(Self.csvField).joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func csvField(_ s: String) -> String {
        if s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    // MARK: JSON

    public func json(range: DayRange, entries: [TaskEntry], activities: [Activity], options: ExportOptions, now: Date = Date()) -> String {
        var root: [String: Any] = [
            "from": TimeFormat.isoDay(range.start),
            "to": TimeFormat.isoDay(range.end.addingTimeInterval(-1)),
        ]
        if options.includeEntries {
            root["entries"] = sorted(entries).map { e -> [String: Any] in
                var d: [String: Any] = [
                    "date": TimeFormat.isoDay(Date(unix: e.startAt)),
                    "start": ISO8601DateFormatter().string(from: Date(unix: e.startAt)),
                    "end": ISO8601DateFormatter().string(from: Date(unix: e.effectiveEnd(now: now.unix))),
                    "project": tree.path(e.projectId),
                    "billing_status": e.billingStatus.rawValue,
                    "duration_min": Int((e.duration(now: now.unix) / 60).rounded()),
                    "source": e.source.rawValue,
                    "running": e.isRunning,
                ]
                if !options.stripTitles {
                    d["title"] = e.title
                    if let n = e.notes { d["notes"] = n }
                }
                return d
            }
        }
        if options.includeActivities {
            root["activities"] = activities.map { a -> [String: Any] in
                var d: [String: Any] = [
                    "start": ISO8601DateFormatter().string(from: Date(unix: a.startAt)),
                    "end": ISO8601DateFormatter().string(from: Date(unix: a.endAt)),
                    "app": a.appName,
                    "project": tree.path(a.projectId),
                    "duration_sec": Int(a.duration.rounded()),
                ]
                if !options.stripTitles {
                    if let t = a.title { d["title"] = t }
                    if let p = a.path { d["path"] = p }
                }
                return d
            }
        }
        let data = (try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    // MARK: Markdown

    public func markdown(range: DayRange, entries: [TaskEntry], activities: [Activity], options: ExportOptions, now: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        let lastDay = range.end.addingTimeInterval(-1)
        let heading = range.days.count == 1
            ? "## " + DateFormatter.localizedString(from: range.start, dateStyle: .full, timeStyle: .none)
            : "## \(f.string(from: range.start)) – \(f.string(from: lastDay)), \(Calendar.current.component(.year, from: lastDay))"
        var out = [heading, ""]
        let list = sorted(entries)
        let total = list.reduce(0) { $0 + $1.duration(now: now.unix) }
        out.append("**Total:** \(DurationFormat.padded(total))")
        out.append("")
        func line(_ e: TaskEntry) -> String {
            let title = options.stripTitles ? "(entry)" : e.title
            return "- \(title) (\(DurationFormat.padded(e.duration(now: now.unix))))"
        }
        if options.includeEntries {
            if options.groupByProject {
                var groups: [Int64?: [TaskEntry]] = [:]
                for e in list { groups[e.projectId, default: []].append(e) }
                let ordered = groups.sorted { a, b in
                    a.value.reduce(0) { $0 + $1.duration(now: now.unix) } > b.value.reduce(0) { $0 + $1.duration(now: now.unix) }
                }
                for (pid, es) in ordered {
                    let secs = es.reduce(0) { $0 + $1.duration(now: now.unix) }
                    out.append("### \(tree.displayName(pid)) — \(DurationFormat.padded(secs))")
                    out.append(contentsOf: es.map(line))
                    out.append("")
                }
            } else {
                out.append(contentsOf: list.map(line))
                out.append("")
            }
        }
        if options.includeActivities {
            out.append("### Raw activity")
            var apps: [String: Double] = [:]
            for a in activities { apps[a.appName, default: 0] += a.duration }
            for (app, secs) in apps.sorted(by: { $0.value > $1.value }) {
                out.append("- \(app) — \(DurationFormat.padded(secs))")
            }
            out.append("")
        }
        return out.joined(separator: "\n")
    }

    func sorted(_ entries: [TaskEntry]) -> [TaskEntry] { entries.sorted { $0.startAt < $1.startAt } }
}
