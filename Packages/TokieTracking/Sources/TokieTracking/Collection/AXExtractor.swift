import AppKit
import ApplicationServices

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

    /// Firefox: depth-limited search for the URL bar text field (off by default; see Settings).
    public static func firefoxAddress(pid: pid_t, maxDepth: Int = 6) -> String? {
        guard isTrusted else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let window: AXUIElement = copy(app, kAXFocusedWindowAttribute) else { return nil }
        func walk(_ el: AXUIElement, _ depth: Int) -> String? {
            if depth > maxDepth { return nil }
            let role: String? = copy(el, kAXRoleAttribute)
            if role == kAXTextFieldRole as String || role == "AXComboBox" {
                if let v: String = copy(el, kAXValueAttribute), v.contains(".") && !v.contains(" ") { return v }
            }
            guard let kids: [AXUIElement] = copy(el, kAXChildrenAttribute) else { return nil }
            for k in kids.prefix(40) { if let found = walk(k, depth + 1) { return found } }
            return nil
        }
        return walk(window, 0)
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
