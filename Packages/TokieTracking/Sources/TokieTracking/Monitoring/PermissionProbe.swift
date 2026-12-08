import AppKit
import TokieCore

/// Real TCC state as seen by TokieHelper (the GUI cannot check this for itself, §2.4).
public enum PermissionProbe {
    public static func status(calendar: CalendarService) -> PermissionStatus {
        let browsers: [PermissionStatus.Browser] = BrowserExtractor.known.compactMap { b in
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: b.bundleId) != nil else { return nil }
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier: b.bundleId).isEmpty
            if b.family == .firefox {
                // Firefox is read through Accessibility, not Apple Events.
                return .init(bundleId: b.bundleId, name: b.name, state: AXExtractor.isTrusted ? .granted : .needsAttention, running: running)
            }
            let state: PermissionState
            switch BrowserExtractor.permission(bundleId: b.bundleId, ask: false) {
            case .granted: state = .granted
            case .denied: state = .denied
            case .needsConsent: state = .needsAttention
            case .notRunning, .unknown: state = .notDetermined
            }
            return .init(bundleId: b.bundleId, name: b.name, state: state, running: running)
        }
        return PermissionStatus(
            accessibility: AXExtractor.isTrusted ? .granted : .denied,
            automation: browsers,
            screenRecording: CGWindowExtractor.hasScreenRecording ? .granted : .optionalOff,
            calendar: calendar.authorization,
            fullDiskAccess: hasFullDiskAccess ? .granted : .optionalOff
        )
    }

    /// FDA can only be inferred by trying to read a protected file.
    public static var hasFullDiskAccess: Bool {
        let path = NSHomeDirectory() + "/Library/Application Support/Knowledge/knowledgeC.db"
        if FileManager.default.fileExists(atPath: path) { return FileManager.default.isReadableFile(atPath: path) }
        let tcc = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
        return FileManager.default.isReadableFile(atPath: tcc)
    }

    /// Triggers the Automation prompt for one browser (only from an explicit user action).
    public static func requestAutomation(bundleId: String) async -> PermissionState {
        switch BrowserExtractor.permission(bundleId: bundleId, ask: false) {
        case .granted: return .granted
        case .denied: return .denied
        case .notRunning:
            let launched = await MainActor.run { () -> Bool in
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return false }
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = false
                cfg.addsToRecentItems = false
                NSWorkspace.shared.openApplication(at: url, configuration: cfg)
                return true
            }
            if launched {
                for _ in 0..<20 {
                    try? await Task.sleep(for: .milliseconds(250))
                    if BrowserExtractor.permission(bundleId: bundleId, ask: false) != .notRunning { break }
                }
            }
        case .needsConsent, .unknown:
            break
        }
        return await Task.detached {
            switch BrowserExtractor.permission(bundleId: bundleId, ask: true) {
            case .granted: .granted
            case .denied: .denied
            case .needsConsent: .needsAttention
            case .notRunning, .unknown: .notDetermined
            }
        }.value
    }

    public static func requestAccessibility() {
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }
}
