import AppKit
import ApplicationServices
import TokieCore

/// L1: focused window title and document via the Accessibility API, with a 300 ms messaging timeout (§5.1).
public enum AXExtractor {
    public struct WindowInfo: Sendable, Equatable {
        public var title: String?
        public var document: String?
    }

    public static var isTrusted: Bool { AXIsProcessTrusted() }

    public static func focusedWindow(pid: pid_t) -> WindowInfo? {
        guard isTrusted else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let window: AXUIElement = copy(app, kAXFocusedWindowAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(window, 0.3)
        let title: String? = copy(window, kAXTitleAttribute)
        var document: String? = copy(window, kAXDocumentAttribute)
        if let d = document, d.hasPrefix("file://"), let url = URL(string: d) { document = url.path }
        return WindowInfo(title: title.flatMap { $0.isEmpty ? nil : $0 }, document: document.flatMap { $0.isEmpty ? nil : $0 })
    }

    static func isAddressValue(_ raw: String) -> Bool {
        let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty, !v.contains(" "), !v.hasPrefix("/"), !v.hasPrefix("~") else { return false }
        guard v.contains("://") || !v.contains("@") else { return false }
        guard let domain = DomainExtractor.domain(from: v) else { return false }
        return v.contains("://") || domain.rangeOfCharacter(from: .letters) != nil
    }

    /// Breadth-first search over browser chrome for an address bar field.
    public static func addressBar(pid: pid_t, maxDepth: Int = 6) -> String? {
        guard isTrusted else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let window: AXUIElement = copy(app, kAXFocusedWindowAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(window, 0.3)

        var queue: [(AXUIElement, Int)] = [(window, 0)]
        var idx = 0
        var visited = 0
        let maxNodes = 200
        var fallback: String?

        while idx < queue.count, visited < maxNodes {
            let (el, depth) = queue[idx]
            idx += 1
            visited += 1

            let role: String? = copy(el, kAXRoleAttribute)
            if role == "AXWebArea" { continue }

            if role == (kAXTextFieldRole as String) || role == "AXComboBox" {
                let placeholder: String? = copy(el, kAXPlaceholderValueAttribute)
                let desc: String? = copy(el, kAXDescriptionAttribute)
                let axTitle: String? = copy(el, kAXTitleAttribute)
                let hint = [placeholder, desc, axTitle].compactMap { $0?.lowercased() }.joined(separator: " ")

                if !hint.contains("find"),
                   let raw: String = copy(el, kAXValueAttribute) {
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if isAddressValue(trimmed) {
                        if hint.contains("address") || hint.contains("url") || hint.contains("location") {
                            return trimmed
                        }
                        if fallback == nil { fallback = trimmed }
                    }
                }
            }

            if depth < maxDepth, let kids: [AXUIElement] = copy(el, kAXChildrenAttribute) {
                for k in kids.prefix(40) {
                    queue.append((k, depth + 1))
                }
            }
        }
        return fallback
    }

    /// Firefox: depth-limited search for the URL bar text field (off by default; see Settings).
    public static func firefoxAddress(pid: pid_t, maxDepth: Int = 6) -> String? {
        addressBar(pid: pid, maxDepth: maxDepth)
    }

    static func copy<T>(_ el: AXUIElement, _ attr: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &value) == .success, let value else { return nil }
        return value as? T
    }
}

/// L3: CGWindow title fallback, only with Screen Recording permission.
public enum CGWindowExtractor {
    public static var hasScreenRecording: Bool { CGPreflightScreenCaptureAccess() }

    public static func frontWindowTitle(pid: pid_t) -> String? {
        guard hasScreenRecording,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == pid, (w[kCGWindowLayer as String] as? Int) == 0 else { continue }
            if let name = w[kCGWindowName as String] as? String, !name.isEmpty { return name }
        }
        return nil
    }
}

/// Parses Electron editor titles (VS Code / Cursor: `● file — folder — App`) into an inferred path.
public enum TitleParser {
    public static func inferredPath(appBundle: String?, title: String?) -> String? {
        guard let title, let bundle = appBundle else { return nil }
        let editors = ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.visualstudio.code.oss", "dev.zed.Zed"]
        guard editors.contains(bundle) else { return nil }
        let parts = title.replacingOccurrences(of: "● ", with: "").components(separatedBy: " — ")
        guard parts.count >= 2 else { return nil }
        let file = parts[0].trimmingCharacters(in: .whitespaces)
        let folder = parts[1].trimmingCharacters(in: .whitespaces)
        guard !file.isEmpty, !folder.isEmpty, !folder.contains("Visual Studio Code"), folder != "Cursor" else { return nil }
        return "\(folder)/\(file)"
    }
}
