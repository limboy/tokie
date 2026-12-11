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

    private var expectedHelperVersion: String? {
        let helperPlist = helperURL.appendingPathComponent("Contents/Info.plist")
        if let v = NSDictionary(contentsOf: helperPlist)?["CFBundleVersion"] as? String { return v }
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    }

    private static let registeredVersionKey = "helperAgentRegisteredVersion"

    /// launchd keeps the job it was given at registration time. Once the app bundle has been replaced in place
    /// (an update), that job can fail to spawn (EX_CONFIG) while `status` still says `.enabled`, so the helper
    /// would no longer start at login. Re-register once per app build to give launchd a fresh job.
    private func registerAgent() async {
        guard devHome == nil else { return }
        let defaults = UserDefaults.standard
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        if service.status == .enabled, defaults.string(forKey: Self.registeredVersionKey) != build {
            do { try await service.unregister() } catch { NSLog("Tokie: helper unregistration failed: \(error.localizedDescription)") }
        }
        guard service.status != .enabled else { return }
        do {
            try service.register()
            defaults.set(build, forKey: Self.registeredVersionKey)
        } catch {
            NSLog("Tokie: helper registration failed: \(error.localizedDescription)")
        }
    }

    func ensureRunning() {
        Task {
            await registerAgent()
            let client = ControlSocketClient(timeout: 2)
            var status = try? await client.callAsync("ping", as: HelperStatus.self)
            if status == nil {
                // Give launchd a moment after register() before falling back to a direct launch.
                try? await Task.sleep(for: .seconds(1.5))
                status = try? await client.callAsync("ping", as: HelperStatus.self)
            }
            if let status {
                guard isStale(status) else { return }
                if devHome == nil, service.status == .enabled,
                   (try? await client.callAsync("restart", as: Empty.self)) != nil {
                    for _ in 0..<5 {
                        try? await Task.sleep(for: .milliseconds(500))
                        if let current = try? await client.callAsync("ping", as: HelperStatus.self), !isStale(current) {
                            return
                        }
                    }
                }
                if (try? await client.callAsync("quit", as: Empty.self)) == nil {
                    kill(status.pid, SIGTERM)
                }
                try? await Task.sleep(for: .milliseconds(600))
                if let current = try? await client.callAsync("ping", as: HelperStatus.self), !isStale(current) { return }
            }
            launchDirectly()
        }
    }

    private func isStale(_ status: HelperStatus) -> Bool {
        if status.bundlePath != helperURL.path { return true }
        if let expectedHelperVersion, status.version != expectedHelperVersion { return true }
        guard let launchedAt = status.launchedAt else { return true }
        let execURL = helperURL.appendingPathComponent("Contents/MacOS/TokieHelper")
        if let mod = try? execURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           mod.unix > launchedAt {
            return true
        }
        return false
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
