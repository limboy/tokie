import Foundation

public enum AIProviderKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case anthropic, openai, local
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .anthropic: "Anthropic"
        case .openai: "OpenAI"
        case .local: "Local (Ollama)"
        }
    }

    public var defaultModel: String {
        switch self {
        case .anthropic: "claude-haiku-5-5"
        case .openai: "gpt-4.1-mini"
        case .local: "llama3.1:8b"
        }
    }

    public var needsKey: Bool { self != .local }
}

public struct AISummary: Codable, Sendable, Hashable {
    public var title: String
    public var notes: String
    public var suggestedProjectId: Int64?

    enum CodingKeys: String, CodingKey {
        case title, notes
        case suggestedProjectId = "suggested_project_id"
    }

    public init(title: String, notes: String, suggestedProjectId: Int64?) {
        self.title = title; self.notes = notes; self.suggestedProjectId = suggestedProjectId
    }
}

public enum AIError: Error, LocalizedError {
    case missingKey
    case http(Int, String)
    case refused
    case badResponse(String)

    public var errorDescription: String? {
        switch self {
        case .missingKey: "Add an API key in Settings → AI first."
        case let .http(code, body): "The provider returned HTTP \(code): \(body.prefix(200))"
        case .refused: "The model declined to summarize this block."
        case let .badResponse(m): "Unexpected response: \(m)"
        }
    }
}

/// Builds the redacted prompt (§5.6). Nothing excluded or private ever reaches it, query strings and
/// fragments are stripped, the home folder is replaced with `~`, and strict mode drops titles entirely.
public enum PromptRedactor {
    public static func stripURL(_ s: String) -> String {
        var out = s
        if let q = out.firstIndex(where: { $0 == "?" || $0 == "#" }), out.contains("://") || out.contains(".") && !out.hasPrefix("/") {
            out = String(out[..<q])
        }
        let home = NSHomeDirectory()
        if out.hasPrefix(home) { out = "~" + out.dropFirst(home.count) }
        return out
    }

    public static func context(block: SuggestedBlock, activities: [Activity], events: [CalendarEventInfo],
                               tree: ProjectTree, strict: Bool) -> String {
        let window = Interval(block.startAt, block.endAt)
        var items: [String: Double] = [:]
        var privateSecs = 0.0
        for a in activities {
            guard let iv = Interval(a.startAt, a.endAt).clipped(to: window) else { continue }
            if a.isPrivate { privateSecs += iv.length; continue }
            let detail: String
            if strict {
                detail = a.domain ?? ""
            } else if let p = a.path {
                detail = (a.title.map { $0 + " — " } ?? "") + stripURL(p)
            } else {
                detail = a.title ?? ""
            }
            items[a.appName + (detail.isEmpty ? "" : " · " + detail), default: 0] += iv.length
        }
        var lines = ["\(TimeFormat.hm(Date(unix: block.startAt)))–\(TimeFormat.hm(Date(unix: block.endAt)))"]
        for (k, v) in items.sorted(by: { $0.value > $1.value }).prefix(15) {
            lines.append("  \(k)   \(DurationFormat.compact(v))")
        }
        if privateSecs > 0 { lines.append("  Private browsing   \(DurationFormat.compact(privateSecs))") }
        let overlapping = events.filter { $0.startAt < block.endAt && $0.endAt > block.startAt && !$0.isAllDay }
        if overlapping.isEmpty {
            lines.append("Calendar: none overlapping")
        } else if strict {
            lines.append("Calendar: \(overlapping.count) overlapping event(s), titles hidden")
        } else {
            lines.append("Calendar: " + overlapping.map(\.title).joined(separator: "; "))
        }
        let projects = tree.flattened(includeArchived: false).map { "\($0.project.id ?? 0)=\(tree.path($0.project.id))" }
        lines.append("Projects: " + projects.joined(separator: ", "))
        return lines.joined(separator: "\n")
    }

    static let instructions = """
    You summarize one block of computer activity from a personal time tracker into a time entry.
    Reply with only a JSON object: {"title": string, "notes": string, "suggested_project_id": number or null}.
    The title is a short, specific description of the work (at most 8 words, no trailing period).
    The notes are one or two plain sentences about what was done. Pick suggested_project_id from the
    listed project ids, or null if none fits. Do not invent details that are not in the activity.
    """
}

/// BYOK summarizer for suggested blocks: Anthropic, OpenAI, or any OpenAI-compatible local endpoint.
public struct AISummaryService: Sendable {
    public var provider: AIProviderKind
    public var model: String
    public var apiKey: String?
    public var endpoint: String

    public init(provider: AIProviderKind, model: String, apiKey: String?, endpoint: String) {
        self.provider = provider; self.model = model; self.apiKey = apiKey; self.endpoint = endpoint
    }

    public func summarize(context: String) async throws -> AISummary {
        let text = try await complete(system: PromptRedactor.instructions, user: context)
        return try Self.parse(text)
    }

    /// Minimal round trip for "Test connection".
    public func test() async throws -> String {
        try await complete(system: "Reply with the single word OK.", user: "ping")
    }

    func complete(system: String, user: String) async throws -> String {
        switch provider {
        case .anthropic: return try await anthropic(system: system, user: user)
        case .openai: return try await openAICompatible(base: "https://api.openai.com/v1", system: system, user: user)
        case .local: return try await openAICompatible(base: endpoint, system: system, user: user)
        }
    }

    func anthropic(system: String, user: String) async throws -> String {
        guard let key = apiKey, !key.isEmpty else { throw AIError.missingKey }
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 1024,
            "system": system,
            "messages": [["role": "user", "content": user]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        try Self.check(resp, data)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIError.badResponse("not JSON")
        }
        if (json["stop_reason"] as? String) == "refusal" { throw AIError.refused }
        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { ($0["type"] as? String) == "text" }.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else { throw AIError.badResponse("no text content") }
        return text
    }

    func openAICompatible(base: String, system: String, user: String) async throws -> String {
        let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
        guard let url = URL(string: trimmed + "/chat/completions") else { throw AIError.badResponse("bad endpoint") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        if provider == .openai {
            guard let key = apiKey, !key.isEmpty else { throw AIError.missingKey }
            req.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
        } else if let key = apiKey, !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
        }
        let body: [String: Any] = [
            "model": model,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        try Self.check(resp, data)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any],
              let text = msg["content"] as? String else { throw AIError.badResponse("no choices") }
        return text
    }

    static func check(_ resp: URLResponse, _ data: Data) throws {
        guard let http = resp as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            throw AIError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
    }

    /// Pulls the first `{...}` object out of the reply and decodes it.
    public static func parse(_ text: String) throws -> AISummary {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else {
            throw AIError.badResponse("no JSON object")
        }
        let slice = Data(text[start...end].utf8)
        guard let obj = try JSONSerialization.jsonObject(with: slice) as? [String: Any] else {
            throw AIError.badResponse("invalid JSON")
        }
        let title = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { throw AIError.badResponse("missing title") }
        let notes = (obj["notes"] as? String) ?? ""
        var pid: Int64?
        if let n = obj["suggested_project_id"] as? NSNumber { pid = n.int64Value }
        else if let s = obj["suggested_project_id"] as? String { pid = Int64(s) }
        return AISummary(title: title, notes: notes, suggestedProjectId: pid)
    }
}
