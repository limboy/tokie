import AppKit
import TokieCore
import TokieTracking
import UserNotifications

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
final class HelperAppDelegate: NSObject, NSApplicationDelegate, ActivityCollectorDelegate, UNUserNotificationCenterDelegate {
    var db: DatabaseManager!
    var store: TokieStore!
    var collector: ActivityCollector!
    var server: ControlSocketServer!
    let calendar = CalendarService()
    var statusController: StatusItemController!
    var model: HelperModel!
    var panels: PanelController!
    var darwinObserver: DarwinNotifier.Observer?
    var versionWatcher: Timer?
    var maintenanceTimer: Timer?
    let launchedVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            db = try DatabaseManager(role: .helper)
            store = TokieStore(db)
            _ = try store.currentDeviceId()
            if db.isReadOnly { NSLog("TokieHelper: database schema is newer than this build; running read-only.") }
            collector = try ActivityCollector(store: store)
        } catch {
            NSLog("TokieHelper: failed to open database: \(error)")
            exit(1) // non-zero: launchd restarts us
        }

        collector.delegate = self
        model = HelperModel(store: store, collector: collector)
        panels = PanelController(store: store, calendar: calendar)
        statusController = StatusItemController(model: model, actions: self)

        if !db.isReadOnly { collector.start() }

        server = ControlSocketServer { [weak self] req in
            guard let self else { return .failure("Helper shutting down") }
            return self.handleControl(req)
        }
        do { try server.start() } catch { NSLog("TokieHelper: control socket failed: \(error)") }

        darwinObserver = DarwinNotifier.Observer([.rulesChanged, .settingsChanged, .timerChanged, .dataChanged]) { [weak self] name in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch name {
                case .rulesChanged: self.collector.reloadRules()
                case .settingsChanged: self.collector.reloadSettings()
                default: break
                }
                self.model.refresh(full: true)
            }
        }

        UNUserNotificationCenter.current().delegate = self
        registerNotificationCategories()

        // Restart on update (§4.1 step 3): when the bundle's version changes and settles, exit non-zero.
        versionWatcher = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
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

    private func checkBundleVersion() {
        let plist = Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: plist), let v = dict["CFBundleVersion"] as? String, v != launchedVersion else { return }
        let modified = (try? plist.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        guard Date().timeIntervalSince(modified) > 5 else { return }
        NSLog("TokieHelper: bundle updated \(launchedVersion) → \(v); restarting.")
        collector.flushAndClose()
        server.stop()
        exit(75) // non-zero: launchd relaunches from the new bundle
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
        if sem.wait(timeout: .now() + 30) == .timedOut { return .failure("Timed out") }
        return response
    }

    private func dispatch(_ req: ControlRequest) async -> ControlResponse {
        switch req.cmd {
        case "ping":
            return .success(helperStatus())
        case "permission_status":
            return .success(await PermissionProbe.status(calendar: calendar))
        case "request_automation":
            guard let bundle = req.args["bundle_id"] else { return .failure("bundle_id required") }
            let state = await Task.detached { PermissionProbe.requestAutomation(bundleId: bundle) }.value
            return .success(["state": state.rawValue])
        case "request_accessibility":
            PermissionProbe.requestAccessibility()
            return .success(Empty())
        case "request_screen_recording":
            _ = CGRequestScreenCaptureAccess()
            return .success(Empty())
        case "request_calendar":
            let ok = await calendar.requestAccess()
            return .success(["granted": ok ? "1" : "0"])
        case "request_notifications":
            let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
            return .success(["granted": ok ? "1" : "0"])
        case "calendars":
            return .success(calendar.calendars(enabled: store.settings().calendarIdentifiers))
        case "calendar_events":
            guard let from = req.args["from"].flatMap(Double.init), let to = req.args["to"].flatMap(Double.init) else {
                return .failure("from/to required")
            }
            return .success(calendar.events(from: Date(unix: from), to: Date(unix: to), calendarIds: store.settings().calendarIdentifiers))
        case "pause":
            let minutes = req.args["minutes"].flatMap(Double.init)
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
        case "show_idle_prompt_demo":
            panels.showIdle(start: Date().addingTimeInterval(-33 * 60), end: Date())
            return .success(Empty())
        case "show_call_prompt_demo":
            panels.showCall(.init(appName: "Zoom", bundleId: "us.zoom.xos", start: Date().addingTimeInterval(-32 * 60), end: Date()))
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
                            idle: snap.idle, inCall: snap.inCall)
    }

    // MARK: ActivityCollectorDelegate

    nonisolated func collectorIdleReturned(start: Date, end: Date) {
        MainActor.assumeIsolated { panels.showIdle(start: start, end: end) }
    }

    nonisolated func collectorCallEnded(_ call: CallDetector.Call) {
        MainActor.assumeIsolated {
            let minutes = Int((call.end.timeIntervalSince(call.start) / 60).rounded())
            let content = UNMutableNotificationContent()
            content.title = "\(call.appName) call ended"
            content.body = "Detected a \(minutes)-minute call. Click to log it as a time entry."
            content.categoryIdentifier = "call"
            content.userInfo = ["app": call.appName, "bundle": call.bundleId, "start": call.start.unix, "end": call.end.unix]
            Task { @MainActor in
                let settings = await UNUserNotificationCenter.current().notificationSettings()
                let authorized = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
                if authorized {
                    let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
                    try? await UNUserNotificationCenter.current().add(req)
                } else {
                    self.panels.showCall(call)
                }
            }
        }
    }

    nonisolated func collectorTimerGap(entry: TaskEntry, lastHeartbeat: Date) {
        MainActor.assumeIsolated {
            let content = UNMutableNotificationContent()
            content.title = "Timer stopped at \(TimeFormat.clock(lastHeartbeat))"
            content.body = "“\(entry.title)” was paused while your Mac was asleep or off. Choose Continue to count the gap."
            content.categoryIdentifier = "timer-gap"
            content.userInfo = ["entry": entry.id ?? 0]
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            model.refresh(full: true)
        }
    }

    // MARK: Notifications

    private func registerNotificationCategories() {
        let log = UNNotificationAction(identifier: "log", title: "Log time", options: [.foreground])
        let call = UNNotificationCategory(identifier: "call", actions: [log], intentIdentifiers: [])
        let cont = UNNotificationAction(identifier: "continue", title: "Continue and count the gap", options: [])
        let gap = UNNotificationCategory(identifier: "timer-gap", actions: [cont], intentIdentifiers: [])
        UNUserNotificationCenter.current().setNotificationCategories([call, gap])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let category = response.notification.request.content.categoryIdentifier
        let action = response.actionIdentifier
        let app = info["app"] as? String, bundle = info["bundle"] as? String
        let start = info["start"] as? Double, end = info["end"] as? Double
        let entryId = (info["entry"] as? NSNumber)?.int64Value
        await MainActor.run {
            if category == "call", let app, let bundle, let start, let end, action != UNNotificationDismissActionIdentifier {
                panels.showCall(.init(appName: app, bundleId: bundle, start: Date(unix: start), end: Date(unix: end)))
            } else if category == "timer-gap", action == "continue", let entryId, var e = try? store.entry(id: entryId), (try? store.runningEntry()) == nil {
                e.isRunning = true
                e.endAt = Date().unix
                _ = try? store.save(e)
                DarwinNotifier.post(.timerChanged)
            }
        }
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
                NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: cfg)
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

    func pause(minutes: Double?) { collector.setPaused(true, until: minutes.map { Date().addingTimeInterval($0 * 60) }) ; model.refresh(full: false) }
    func resume() { collector.setPaused(false); model.refresh(full: false) }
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
