import AppKit
import Foundation
import ServiceManagement
import TokieCore

/// Registers TokieHelper as a LaunchAgent (SMAppService.agent) and falls back to launching it directly,
/// e.g. for unsigned development builds where launchd registration needs approval first.
@MainActor
final class HelperManager {
    static let shared = HelperManager()

    private var service: SMAppService { SMAppService.agent(plistName: TokieBundleID.launchAgentPlist) }

    var helperURL: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LoginItems/TokieHelper.app") }

    var statusText: String {
        switch service.status {
        case .enabled: "Registered with launchd"
        case .requiresApproval: "Needs approval in System Settings › Login Items"
        case .notRegistered: "Not registered"
        case .notFound: "Launch agent not found in the app bundle"
        @unknown default: "Unknown"
        }
    }

    var requiresApproval: Bool { service.status == .requiresApproval }

    /// Development override: with TOKIE_HOME set, never touch launchd; launch the helper with the same data folder.
    private var devHome: String? {
        let v = ProcessInfo.processInfo.environment["TOKIE_HOME"]
        return (v?.isEmpty ?? true) ? nil : v
    }

    func ensureRunning() {
        if devHome == nil, service.status != .enabled {
            do { try service.register() } catch { NSLog("Tokie: helper registration failed: \(error.localizedDescription)") }
        }
        // Give launchd a moment, then launch directly if the helper still isn't answering.
        Task {
            try? await Task.sleep(for: .seconds(2))
            if (try? await ControlSocketClient(timeout: 1).callAsync("ping", as: HelperStatus.self)) == nil {
                launchDirectly()
            }
        }
    }

    func launchDirectly() {
        guard FileManager.default.fileExists(atPath: helperURL.path) else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = false
        cfg.addsToRecentItems = false
        if let devHome { cfg.environment = ["TOKIE_HOME": devHome] }
        NSWorkspace.shared.openApplication(at: helperURL, configuration: cfg) { _, error in
            if let error { NSLog("Tokie: could not launch helper: \(error.localizedDescription)") }
        }
    }

    func openLoginItemsSettings() { SMAppService.openSystemSettingsLoginItems() }
}
