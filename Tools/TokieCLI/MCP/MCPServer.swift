import Foundation
import TokieCore

/// Local MCP server over stdio (JSON-RPC 2.0, newline-delimited). Three read-only tools.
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
                "instructions": "Tokie is the user's local time tracker. Times are local; durations are in minutes. Use get_usage or get_timeline for questions about what the user worked on.",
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
        ["name": "get_current_status", "description": "Current tracking state and the app and window in front.",
         "inputSchema": schema([:]), "annotations": ["readOnlyHint": true]],
        ["name": "get_usage", "description": "Time tracked for a date range, by app and by website, with each one's top window or page titles.",
         "inputSchema": schema(["from": dateProp, "to": dateProp]), "annotations": ["readOnlyHint": true]],
        ["name": "get_timeline", "description": "Merged Mac activity (app, website, window title) for one day, in order.",
         "inputSchema": schema(["date": dateProp]), "annotations": ["readOnlyHint": true]],
    ]

    func range(_ args: [String: Any]) -> DayRange {
        let from = (args["from"] as? String ?? args["date"] as? String).flatMap(TimeFormat.parseISODay) ?? Date()
        let to = (args["to"] as? String).flatMap(TimeFormat.parseISODay) ?? from
        return DayRange(start: Calendar.current.startOfDay(for: from), end: DayRange.day(containing: max(from, to)).end)
    }

    /// Drop query strings and fragments from URLs, and shorten home paths to ~.
    static func stripURL(_ s: String) -> String {
        var out = s
        if let q = out.firstIndex(where: { $0 == "?" || $0 == "#" }), out.contains("://") {
            out = String(out[..<q])
        }
        let home = NSHomeDirectory()
        if out.hasPrefix(home) { out = "~" + out.dropFirst(home.count) }
        return out
    }

    func usageJSON(_ s: UsageStat) -> [String: Any] {
        ["name": s.key.label, "kind": s.key.isSite ? "website" : "app", "minutes": Int((s.seconds / 60).rounded()),
         "top_titles": s.details.map { ["title": Self.stripURL($0.title), "minutes": Int(($0.seconds / 60).rounded())] }]
    }

    func call(_ name: String, _ a: [String: Any]) throws -> Any {
        switch name {
        case "get_current_status":
            var out: [String: Any] = ["helper_running": false]
            if let s = try? ControlSocketClient(timeout: 2).status() {
                out = ["helper_running": true, "paused": s.paused, "idle": s.idle, "in_call": s.inCall,
                       "current_app": s.currentApp as Any, "current_title": s.currentTitle as Any]
            }
            return out

        case "get_usage":
            let r = try store.usage(range(a))
            return ["from": TimeFormat.isoDay(r.range.start), "to": TimeFormat.isoDay(r.range.end.addingTimeInterval(-1)),
                    "tracked_minutes": Int((r.trackedSeconds / 60).rounded()),
                    "apps": r.apps.map(usageJSON), "websites": r.sites.map(usageJSON)]

        case "get_timeline":
            let r = range(a)
            let acts = try store.activities(from: r.start, to: r.end).filter { !$0.isIdle }
            var merged: [[String: Any]] = []
            var last: Activity?
            var lastStart = 0.0
            for act in acts {
                if let l = last, l.appKey == act.appKey, l.title == act.title, l.domain == act.domain,
                   l.path == act.path, l.isPrivate == act.isPrivate, act.startAt - l.endAt < 2 {
                    last = act
                    merged[merged.count - 1]["end"] = TimeFormat.hm(Date(unix: act.endAt))
                    merged[merged.count - 1]["minutes"] = Int((act.endAt - lastStart) / 60)
                    continue
                }
                last = act
                lastStart = act.startAt
                var row: [String: Any] = ["start": TimeFormat.hm(Date(unix: act.startAt)), "end": TimeFormat.hm(Date(unix: act.endAt)),
                                          "app": act.appName, "minutes": Int(act.duration / 60)]
                if act.isPrivate {
                    row["title"] = PrivacyConstants.privateTitle
                } else {
                    row["title"] = act.title ?? ""
                    if let d = act.domain { row["website"] = d }
                    if let p = act.path { row["url_or_path"] = Self.stripURL(p) }
                }
                merged.append(row)
            }
            return ["date": TimeFormat.isoDay(r.start), "activities": merged]

        default:
            throw ToolError("Unknown tool \(name)")
        }
    }
}
