import AppKit
import TokieCore
import TokieTracking

@main
enum HelperMain {
    static func main() {
        // Single instance (§2.2 #5): whoever can't take the lock exits cleanly with 0.
        do { try TokiePaths.ensureSupportDirectory() } catch { exit(1) }
        let fd = open(TokiePaths.lockURL.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            NSLog("TokieHelper: another instance holds helper.lock; exiting.")
            exit(0)
        }
        _ = Unmanaged.passRetained(LockHolder(fd: fd))

        let app = NSApplication.shared
        let delegate = HelperAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    final class LockHolder { let fd: Int32; init(fd: Int32) { self.fd = fd } }
}

@MainActor
final class HelperAppDelegate: NSObject, NSApplicationDelegate {
    var db: DatabaseManager!
    var store: TokieStore!
    var collector: ActivityCollector!
    var server: ControlSocketServer!
    var statusController: StatusItemController!
    var darwinObserver: DarwinNotifier.Observer?
    var versionWatcher: Timer?
    var maintenanceTimer: Timer?
    let launchedVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    let launchedAt = Date()
    let launchedExecutableModDate: Date? = (try? Bundle.main.executableURL?.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? nil

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            db = try DatabaseManager(role: .helper)
            store = TokieStore(db)
            _ = try store.currentDeviceId()
            if db.isReadOnly {
                NSLog("TokieHelper: database schema is newer than this build; running read-only.")
            } else {
                try? SampleData.seedDefaultExclusionsIfEmpty(store)
            }
            collector = try ActivityCollector(store: store)
        } catch {
            NSLog("TokieHelper: failed to open database: \(error)")
            exit(1) // non-zero: launchd restarts us
        }

        statusController = StatusItemController(store: store, collector: collector, actions: self)

        if !db.isReadOnly {
            // Manual timers were removed; close any entry an older build left running.
            if (try? store.closeLegacyRunningEntries()) ?? 0 > 0 { DarwinNotifier.post(.dataChanged) }
            collector.start()
        }

        server = ControlSocketServer { [weak self] req in
            guard let self else { return .failure("Helper shutting down") }
            return self.handleControl(req)
        }
        do { try server.start() } catch { NSLog("TokieHelper: control socket failed: \(error)") }

        darwinObserver = DarwinNotifier.Observer([.rulesChanged, .settingsChanged, .trackingStateChanged]) { [weak self] name in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch name {
                case .rulesChanged: self.collector.reloadRules()
                case .settingsChanged: self.collector.reloadSettings()
                case .trackingStateChanged: self.statusController.updateIcon()
                default: break
                }
            }
        }

        // Restart on update (§4.1 step 3): when the bundle's version changes and settles, exit non-zero.
        versionWatcher = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkBundleVersion() }
        }
        maintenanceTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.runMaintenance() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.runMaintenance() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        collector?.stop()
        server?.stop()
    }

    // MARK: Lifecycle helpers

    func quit() {
        collector.flushAndClose()
        server.stop()
        exit(0) // clean exit: launchd's KeepAlive {SuccessfulExit=false} won't relaunch
    }

    func restartForUpdate() {
        NSLog("TokieHelper: restarting (\(launchedVersion)).")
        collector.flushAndClose()
        server.stop()
        exit(75) // non-zero: launchd relaunches from the new bundle
    }

    private func checkBundleVersion() {
        let plist = Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist")
        let versionChanged = (NSDictionary(contentsOf: plist)?["CFBundleVersion"] as? String).map { $0 != launchedVersion } ?? false
        let execMod = try? Bundle.main.executableURL?.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let binaryRebuilt = execMod.flatMap { m in launchedExecutableModDate.map { m != $0 } } ?? false
        guard versionChanged || binaryRebuilt else { return }
        let modified = max((try? plist.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast,
                           execMod ?? .distantPast)
        guard Date().timeIntervalSince(modified) > 5 else { return }
        restartForUpdate()
    }

    private func runMaintenance() {
        guard !db.isReadOnly else { return }
        let settings = store.settings()
        collector.withRecorderPaused {
            _ = try? DictionaryGC.applyRetention(days: settings.retentionDays, db)
            _ = try? DictionaryGC.run(db)
        }
    }

    // MARK: Control socket

    nonisolated func handleControl(_ req: ControlRequest) -> ControlResponse {
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var response = ControlResponse.failure("Unhandled")
        Task { @MainActor in
            response = await self.dispatch(req)
            sem.signal()
        }
        if sem.wait(timeout: .now() + 60) == .timedOut { return .failure("Timed out") }
        return response
    }

    private func dispatch(_ req: ControlRequest) async -> ControlResponse {
        switch req.cmd {
        case "ping":
            return .success(helperStatus())
        case "quit":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.quit() }
            return .success(Empty())
        case "restart":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.restartForUpdate() }
            return .success(Empty())
        case "permission_status":
            return .success(PermissionProbe.status())
        case "request_automation":
            guard let bundle = req.args["bundle_id"] else { return .failure("bundle_id required") }
            let state = await PermissionProbe.requestAutomation(bundleId: bundle)
            return .success(["state": state.rawValue])
        case "request_accessibility":
            PermissionProbe.requestAccessibility()
            return .success(Empty())
        case "request_screen_recording":
            _ = CGRequestScreenCaptureAccess()
            return .success(Empty())
        case "pause":
            let minutes = req.args["minutes"].flatMap(Double.init)
            // An unreadable or non-positive length must not turn into an open-ended (or instantly over) pause.
            if req.args["minutes"] != nil, !(minutes.map { $0.isFinite && $0 > 0 } ?? false) {
                return .failure("Pause length must be a positive number of minutes")
            }
            collector.setPaused(true, until: minutes.map { Date().addingTimeInterval($0 * 60) })
            return .success(Empty())
        case "resume":
            collector.setPaused(false)
            return .success(Empty())
        case "dictionary_gc":
            let result = collector.withRecorderPaused { try? DictionaryGC.run(db) }
            return .success(["titles": String(result?.titles ?? 0), "paths": String(result?.paths ?? 0)])
        case "reload_rules":
            collector.reloadRules()
            return .success(Empty())
        default:
            return .failure("Unknown command \(req.cmd)")
        }
    }

    func helperStatus() -> HelperStatus {
        let snap = collector.snapshot
        return HelperStatus(version: launchedVersion, pid: getpid(), cpuPercent: CPUMeter.shared.percent(),
                            lastWriteAt: snap.lastWrite?.unix, paused: snap.paused, pausedUntil: snap.pausedUntil?.unix,
                            currentApp: snap.app, currentTitle: snap.title, currentProjectId: snap.project,
                            idle: snap.idle, inCall: snap.inCall,
                            bundlePath: Bundle.main.bundlePath, launchedAt: launchedAt.unix)
    }
}

extension HelperAppDelegate: StatusItemActions {
    func openMainApp(path: String?) {
        let helperURL = Bundle.main.bundleURL
        // Tokie.app/Contents/Library/LoginItems/TokieHelper.app
        let appURL = helperURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        if let path, let url = URL(string: "tokie://\(path)") {
            let cfg = NSWorkspace.OpenConfiguration()
            if appURL.pathExtension == "app" {
                NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: cfg) { _, error in
                    guard let error else { return }
                    NSLog("TokieHelper: failed to open %@ via %@: %@", url.absoluteString, appURL.path, error.localizedDescription)
                    DispatchQueue.main.async {
                        NSWorkspace.shared.open(url)
                    }
                }
            } else {
                NSWorkspace.shared.open(url)
            }
            return
        }
        if appURL.pathExtension == "app" {
            NSWorkspace.shared.openApplication(at: appURL, configuration: .init())
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: TokieBundleID.app) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    func pause(minutes: Double?) { collector.setPaused(true, until: minutes.map { Date().addingTimeInterval($0 * 60) }) }
    func resume() { collector.setPaused(false) }
    func quitHelper() { quit() }
}

/// Process CPU usage, sampled between calls.
final class CPUMeter: @unchecked Sendable {
    static let shared = CPUMeter()
    private var lastCPU: Double = 0
    private var lastWall = Date()
    private let lock = NSLock()

    func percent() -> Double {
        lock.withLock {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            let cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
            let now = Date()
            let wall = now.timeIntervalSince(lastWall)
            defer { lastCPU = cpu; lastWall = now }
            guard wall > 0.5, lastCPU > 0 else { return 0 }
            return max(0, (cpu - lastCPU) / wall * 100)
        }
    }
}
