import Foundation
import TokieCore

/// Local MCP server over stdio (JSON-RPC 2.0, newline-delimited). Twelve tools (§5.7 table).
/// Output goes through the same privacy rules as the timeline: private windows stay "Private",
/// URLs lose their query strings and fragments.
final class MCPServer {
    let store: TokieStore
    let protocolVersion = "2025-06-18"

    init(store: TokieStore) { self.store = store }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        while let line = readLine(strippingNewline: true) {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty,
                  let data = line.data(using: .utf8),
                  let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let reply = handle(msg) { send(reply) }
        }
    }

    func send(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return }
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data([0x0A]))
    }

    func handle(_ msg: [String: Any]) -> [String: Any]? {
        let id = msg["id"]
        let method = msg["method"] as? String ?? ""
        let params = msg["params"] as? [String: Any] ?? [:]
        guard id != nil else { return nil } // notifications
        func ok(_ result: [String: Any]) -> [String: Any] { ["jsonrpc": "2.0", "id": id!, "result": result] }
        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String
            return ok([
                "protocolVersion": requested ?? protocolVersion,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "tokie", "version": "0.1.0"],
                "instructions": "Tokie is the user's local time tracker. Times are local; durations are in minutes. Use get_report or get_timeline for questions about what the user worked on.",
            ])
        case "ping":
            return ok([:])
        case "tools/list":
            return ok(["tools": Self.tools])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            do {
                let result = try call(name, args)
                let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
                return ok(["content": [["type": "text", "text": String(decoding: data, as: UTF8.self)]], "isError": false])
            } catch {
                return ok(["content": [["type": "text", "text": "Error: \(error.localizedDescription)"]], "isError": true])
            }
        default:
            return ["jsonrpc": "2.0", "id": id!, "error": ["code": -32601, "message": "Method not found: \(method)"]]
        }
    }

    // MARK: Tools

    struct ToolError: LocalizedError { let errorDescription: String? ; init(_ m: String) { errorDescription = m } }

    static func schema(_ props: [String: [String: Any]], required: [String] = []) -> [String: Any] {
        ["type": "object", "properties": props, "required": required, "additionalProperties": false]
    }

    nonisolated(unsafe) static let dateProp: [String: Any] = ["type": "string", "description": "Local date, YYYY-MM-DD. Defaults to today."]
    nonisolated(unsafe) static let tools: [[String: Any]] = [
        ["name": "get_current_status", "description": "Current tracking state, foreground activity and running timer.",
         "inputSchema": schema([:]), "annotations": ["readOnlyHint": true]],
        ["name": "get_activity_hierarchy", "description": "Time per project, then per app, then per title/domain, for a date range.",
         "inputSchema": schema(["from": dateProp, "to": dateProp]), "annotations": ["readOnlyHint": true]],
        ["name": "get_timeline", "description": "Raw app activity (merged), suggested blocks and time entries for one day.",
         "inputSchema": schema(["date": dateProp]), "annotations": ["readOnlyHint": true]],
        ["name": "get_report", "description": "Totals, productivity score, billable estimate and time per project for a date range.",
         "inputSchema": schema(["from": dateProp, "to": dateProp, "project": ["type": "string", "description": "Optional project name to filter entries."]]),
         "annotations": ["readOnlyHint": true]],
        ["name": "list_projects", "description": "The project tree with ids, parents, colors, productivity ratings and billing.",
         "inputSchema": schema([:]), "annotations": ["readOnlyHint": true]],
        ["name": "create_project", "description": "Create a project.",
         "inputSchema": schema(["title": ["type": "string"], "parent_id": ["type": "integer"], "color_hex": ["type": "string"],
                                "productivity_score": ["type": "number", "minimum": 0, "maximum": 1], "hourly_rate": ["type": "number"],
                                "is_billable": ["type": "boolean"]], required: ["title"])],
        ["name": "update_project", "description": "Update a project's properties.",
         "inputSchema": schema(["id": ["type": "integer"], "title": ["type": "string"], "color_hex": ["type": "string"],
                                "productivity_score": ["type": "number", "minimum": 0, "maximum": 1], "hourly_rate": ["type": "number"],
                                "is_billable": ["type": "boolean"], "is_archived": ["type": "boolean"]], required: ["id"])],
        ["name": "create_time_entry", "description": "Create a time entry. Times are ISO 8601 or local 'YYYY-MM-DD HH:MM'.",
         "inputSchema": schema(["title": ["type": "string"], "start": ["type": "string"], "end": ["type": "string"],
                                "project_id": ["type": "integer"], "notes": ["type": "string"],
                                "billing_status": ["type": "string", "enum": ["unbilled", "billed", "non_billable"]]], required: ["title", "start", "end"])],
        ["name": "update_time_entry", "description": "Update a time entry.",
         "inputSchema": schema(["id": ["type": "integer"], "title": ["type": "string"], "start": ["type": "string"], "end": ["type": "string"],
                                "project_id": ["type": "integer"], "notes": ["type": "string"],
                                "billing_status": ["type": "string", "enum": ["unbilled", "billed", "non_billable"]]], required: ["id"])],
        ["name": "delete_time_entry", "description": "Delete a time entry.",
         "inputSchema": schema(["id": ["type": "integer"]], required: ["id"]), "annotations": ["destructiveHint": true]],
        ["name": "start_timer", "description": "Start a timer, stopping any running one.",
         "inputSchema": schema(["title": ["type": "string"], "project_id": ["type": "integer"]], required: ["title"])],
        ["name": "stop_timer", "description": "Stop the running timer.", "inputSchema": schema([:])],
    ]

    func range(_ args: [String: Any]) -> DayRange {
        let from = (args["from"] as? String ?? args["date"] as? String).flatMap(TimeFormat.parseISODay) ?? Date()
        let to = (args["to"] as? String).flatMap(TimeFormat.parseISODay) ?? from
        return DayRange(start: Calendar.current.startOfDay(for: from), end: DayRange.day(containing: max(from, to)).end)
    }

    func parseTime(_ s: String?) -> Date? {
        guard let s else { return nil }
        if let d = ISO8601DateFormatter().date(from: s) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss"] {
            f.dateFormat = fmt
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    func entryJSON(_ e: TaskEntry, _ tree: ProjectTree) -> [String: Any] {
        [
            "id": e.id ?? 0, "title": e.title, "notes": e.notes ?? "", "project_id": e.projectId as Any,
            "project": tree.path(e.projectId), "start": ISO8601DateFormatter().string(from: Date(unix: e.startAt)),
            "end": ISO8601DateFormatter().string(from: Date(unix: e.effectiveEnd())), "minutes": Int(e.duration() / 60),
            "billing_status": e.billingStatus.rawValue, "source": e.source.rawValue, "running": e.isRunning,
        ]
    }

    func projectJSON(_ p: Project) -> [String: Any] {
        ["id": p.id ?? 0, "title": p.title, "parent_id": p.parentId as Any, "color_hex": p.colorHex,
         "productivity_score": p.productivityScore, "hourly_rate": p.hourlyRate as Any, "is_billable": p.isBillable, "is_archived": p.isArchived]
    }

    func call(_ name: String, _ a: [String: Any]) throws -> Any {
        let tree = try store.projectTree()
        func int64(_ k: String) -> Int64? { (a[k] as? NSNumber)?.int64Value }
        switch name {
        case "get_current_status":
            var out: [String: Any] = ["helper_running": false]
            if let s = try? ControlSocketClient(timeout: 2).status() {
                out = ["helper_running": true, "paused": s.paused, "idle": s.idle, "in_call": s.inCall,
                       "current_app": s.currentApp as Any, "current_title": s.currentTitle as Any,
                       "current_project": tree.path(s.currentProjectId)]
            }
            out["timer"] = (try store.runningEntry()).map { entryJSON($0, tree) } as Any
            return out

        case "get_activity_hierarchy":
            let r = range(a)
            let report = try ReportQueryService(store: store).report(r)
            let acts = try store.activities(from: r.start, to: r.end)
            var byProject: [Int64?: [String: [String: Double]]] = [:]
            for act in acts {
                let detail = BlockClusterer.detail(for: act)
                let key = detail.isEmpty ? "(untitled)" : PromptRedactor.stripURL(detail)
                byProject[act.projectId, default: [:]][act.appName, default: [:]][key, default: 0] += act.duration
            }
            return report.byProject.sorted { $0.value > $1.value }.map { pid, secs -> [String: Any] in
                let apps = (byProject[pid] ?? [:]).map { app, details -> [String: Any] in
                    ["app": app, "minutes": Int(details.values.reduce(0, +) / 60),
                     "items": details.sorted { $0.value > $1.value }.prefix(10).map { ["title": $0.key, "minutes": Int($0.value / 60)] }]
                }.sorted { ($0["minutes"] as? Int ?? 0) > ($1["minutes"] as? Int ?? 0) }
                return ["project": tree.path(pid), "project_id": pid as Any, "minutes": Int(secs / 60), "apps": apps]
            }

        case "get_timeline":
            let r = range(a)
            let acts = try store.activities(from: r.start, to: r.end)
            let entries = try store.entries(from: r.start, to: r.end)
            let blocks = BlockClusterer().cluster(activities: acts, entries: entries)
            var merged: [[String: Any]] = []
            var last: Activity?
            var lastStart = 0.0
            for act in acts {
                if let l = last, l.appKey == act.appKey, l.title == act.title, act.startAt - l.endAt < 2 {
                    last = act
                    merged[merged.count - 1]["end"] = TimeFormat.hm(Date(unix: act.endAt))
                    merged[merged.count - 1]["minutes"] = Int((act.endAt - lastStart) / 60)
                    continue
                }
                last = act
                lastStart = act.startAt
                merged.append(["start": TimeFormat.hm(Date(unix: act.startAt)), "end": TimeFormat.hm(Date(unix: act.endAt)),
                               "app": act.appName, "title": act.title ?? "", "url_or_path": act.path.map(PromptRedactor.stripURL) ?? "",
                               "project": tree.path(act.projectId), "minutes": Int(act.duration / 60)])
            }
            return ["date": TimeFormat.isoDay(r.start), "activities": merged,
                    "suggested_blocks": blocks.map { ["start": TimeFormat.hm(Date(unix: $0.startAt)), "end": TimeFormat.hm(Date(unix: $0.endAt)),
                                                      "project": tree.path($0.dominantProjectId), "confidence": Int($0.confidence * 100),
                                                      "summary": $0.defaultTitle] },
                    "time_entries": entries.map { entryJSON($0, tree) }]

        case "get_report":
            let r = range(a)
            let report = try ReportQueryService(store: store).report(r)
            var entries = try store.entries(from: r.start, to: r.end)
            if let pname = a["project"] as? String {
                guard let p = try store.projectByName(pname), let pid = p.id else { throw ToolError("No project named \(pname)") }
                let ids = tree.subtree(pid)
                entries = entries.filter { $0.projectId.map(ids.contains) ?? false }
            }
            return ["from": TimeFormat.isoDay(r.start), "to": TimeFormat.isoDay(r.end.addingTimeInterval(-1)),
                    "tracked_minutes": Int(report.trackedSeconds / 60), "logged_minutes": Int(report.loggedSeconds / 60),
                    "total_minutes": Int(report.totalSeconds / 60), "productivity_score": report.productivityScore as Any,
                    "uncategorized_percent": Int(report.uncategorizedFraction * 100),
                    "billable_estimate": (report.billableAmount * 100).rounded() / 100,
                    "projects": report.byProject.sorted { $0.value > $1.value }.map { ["project": tree.path($0.key), "minutes": Int($0.value / 60)] },
                    "entries": entries.map { entryJSON($0, tree) }]

        case "list_projects":
            return tree.flattened().map { projectJSON($0.project) }

        case "create_project":
            guard let title = a["title"] as? String else { throw ToolError("title is required") }
            var p = Project(parentId: int64("parent_id"), title: title)
            if let c = a["color_hex"] as? String { p.colorHex = c }
            if let s = a["productivity_score"] as? Double { p.productivityScore = min(1, max(0, s)) }
            p.hourlyRate = a["hourly_rate"] as? Double
            p.isBillable = a["is_billable"] as? Bool ?? false
            let saved = try store.save(p)
            DarwinNotifier.post(.dataChanged)
            return projectJSON(saved)

        case "update_project":
            guard let id = int64("id"), var p = tree.byId[id] else { throw ToolError("No project with that id") }
            if let t = a["title"] as? String { p.title = t }
            if let c = a["color_hex"] as? String { p.colorHex = c }
            if let s = a["productivity_score"] as? Double { p.productivityScore = min(1, max(0, s)) }
            if let r = a["hourly_rate"] as? Double { p.hourlyRate = r }
            if let b = a["is_billable"] as? Bool { p.isBillable = b }
            if let b = a["is_archived"] as? Bool { p.isArchived = b }
            let saved = try store.save(p)
            DarwinNotifier.post(.dataChanged)
            return projectJSON(saved)

        case "create_time_entry":
            guard let title = a["title"] as? String, let start = parseTime(a["start"] as? String), let end = parseTime(a["end"] as? String), end >= start else {
                throw ToolError("title, start and end (after start) are required")
            }
            let pid = int64("project_id")
            let billable = pid.flatMap { tree.byId[$0]?.isBillable } ?? false
            let e = TaskEntry(deviceId: try store.currentDeviceId(), startAt: start.unix, endAt: end.unix, title: title,
                              notes: a["notes"] as? String, projectId: pid,
                              billingStatus: (a["billing_status"] as? String).flatMap(BillingStatus.init) ?? (billable ? .unbilled : .nonBillable),
                              source: .mcp)
            let saved = try store.save(e)
            DarwinNotifier.post(.dataChanged)
            return entryJSON(saved, tree)

        case "update_time_entry":
            guard let id = int64("id"), var e = try store.entry(id: id) else { throw ToolError("No entry with that id") }
            if let t = a["title"] as? String { e.title = t }
            if let s = parseTime(a["start"] as? String) { e.startAt = s.unix }
            if let s = parseTime(a["end"] as? String) { e.endAt = s.unix }
            if let p = int64("project_id") { e.projectId = p }
            if let n = a["notes"] as? String { e.notes = n }
            if let b = (a["billing_status"] as? String).flatMap(BillingStatus.init) { e.billingStatus = b }
            guard e.endAt >= e.startAt else { throw ToolError("end must be after start") }
            let saved = try store.save(e)
            DarwinNotifier.post(.dataChanged)
            return entryJSON(saved, tree)

        case "delete_time_entry":
            guard let id = int64("id") else { throw ToolError("id is required") }
            try store.deleteEntry(id)
            DarwinNotifier.post(.dataChanged)
            return ["deleted": id]

        case "start_timer":
            let e = try store.startTimer(title: a["title"] as? String ?? "Untitled", projectId: int64("project_id"), source: .mcp)
            DarwinNotifier.post(.timerChanged)
            return entryJSON(e, tree)

        case "stop_timer":
            guard let e = try store.stopTimer() else { return ["stopped": false] }
            DarwinNotifier.post(.timerChanged)
            return entryJSON(e, tree)

        default:
            throw ToolError("Unknown tool \(name)")
        }
    }
}
