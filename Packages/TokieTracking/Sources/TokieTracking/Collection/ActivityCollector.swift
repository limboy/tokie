import AppKit
import TokieCore

/// Events the collector reports to the helper's UI (always delivered on the main queue).
public protocol ActivityCollectorDelegate: AnyObject {
    func collectorIdleReturned(start: Date, end: Date)
    func collectorCallEnded(_ call: CallDetector.Call)
    func collectorTimerGap(entry: TaskEntry, lastHeartbeat: Date)
}

/// The helper's sampling loop (§5.1): system events + 1 Hz fallback tick on a private serial queue,
/// three-layer extraction, idle and call state machines, recorder flushes and timer heartbeats.
public final class ActivityCollector: @unchecked Sendable {
    public weak var delegate: ActivityCollectorDelegate?

    public let store: TokieStore
    let recorder: ActivityRecorder
    let queue = DispatchQueue(label: "com.tokie.helper.tracking", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []
    private var activity: NSObjectProtocol?

    private(set) var settings: TokieSettings
    private let idle: IdleMonitor
    private let calls = CallDetector()
    private var lastBrowserQuery: [String: Date] = [:]
    private var lastTab: [String: BrowserExtractor.TabInfo] = [:]
    private var lastAXTitle: [pid_t: String?] = [:]
    private var lastHeartbeat = Date.distantPast
    private var lastCallTick = Date.distantPast
    private var screenLocked = false
    private var asleep = false

    // Snapshot read from other threads.
    private let lock = NSLock()
    private var _paused = false
    private var _pausedUntil: Date?
    private var _status: (app: String?, title: String?, project: Int64?) = (nil, nil, nil)
    private var _idle = false
    private var _inCall = false
    private var _lastWrite: Date?

    static let sensitiveApps: Set<String> = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
        "org.keepassxc.keepassxc", "com.apple.Passwords", "com.apple.keychainaccess",
    ]

    public init(store: TokieStore) throws {
        self.store = store
        self.recorder = try ActivityRecorder(store: store)
        self.settings = store.settings()
        self.idle = IdleMonitor(thresholdSeconds: Double(settings.idleThresholdMinutes * 60))
    }

    // MARK: Lifecycle

    public func start() {
        holdActivityAssertion(true)
        let ws = NSWorkspace.shared.notificationCenter
        let dn = DistributedNotificationCenter.default()
        observers.append(ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { self?.tick() }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [weak self] _ in
            self?.queue.sync { self?.suspend(asleep: true) }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { self?.resumeAfterWake() }
        })
        observers.append(dn.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { self?.screenLocked = true; try? self?.recorder.close() }
        })
        observers.append(dn.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { self?.screenLocked = false }
        })

        queue.async { self.checkRunningTimerGap() }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: .seconds(1), leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    public func stop() {
        timer?.cancel()
        queue.sync { try? recorder.close() }
        for o in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(o)
            DistributedNotificationCenter.default().removeObserver(o)
        }
        holdActivityAssertion(false)
    }

    /// Flush everything (before quitting or restarting for an update).
    public func flushAndClose() { queue.sync { try? recorder.close() } }

    private func holdActivityAssertion(_ on: Bool) {
        if on, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Activity tracking")
        } else if !on, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
    }

    private func suspend(asleep: Bool) {
        self.asleep = asleep
        try? recorder.close()
        holdActivityAssertion(false)
    }

    private func resumeAfterWake() {
        asleep = false
        idle.reset()
        holdActivityAssertion(true)
        checkRunningTimerGap()
    }

    // MARK: Control

    public func setPaused(_ paused: Bool, until: Date? = nil) {
        queue.async {
            self.lock.withLock { self._paused = paused; self._pausedUntil = paused ? until : nil }
            if paused { try? self.recorder.close() }
            DarwinNotifier.post(.trackingStateChanged)
        }
    }

    public func reloadRules() { queue.async { try? self.recorder.reloadRules() } }

    public func reloadSettings() {
        queue.async {
            self.settings = self.store.settings()
            self.idle.thresholdSeconds = Double(self.settings.idleThresholdMinutes * 60)
        }
    }

    /// Runs `body` serialized with recorder writes (e.g. DictionaryGC) and drops the dictionary caches.
    public func withRecorderPaused<T>(_ body: () throws -> T) rethrows -> T {
        try queue.sync {
            try? recorder.close()
            defer { recorder.invalidateCaches() }
            return try body()
        }
    }

    public var snapshot: (paused: Bool, pausedUntil: Date?, app: String?, title: String?, project: Int64?, idle: Bool, inCall: Bool, lastWrite: Date?) {
        lock.withLock { (_paused, _pausedUntil, _status.app, _status.title, _status.project, _idle, _inCall, _lastWrite) }
    }

    // MARK: Tick

    private func tick() {
        let now = Date()
        do {
            try tickBody(now)
        } catch {
            NSLog("Tokie tracking tick failed: \(error)")
        }
    }

    private func tickBody(_ now: Date) throws {
        if let until = lock.withLock({ _pausedUntil }), now >= until {
            lock.withLock { _paused = false; _pausedUntil = nil }
            DarwinNotifier.post(.trackingStateChanged)
        }
        if now.timeIntervalSince(lastHeartbeat) >= 30 {
            lastHeartbeat = now
            try store.heartbeatRunningTimer(at: now)
        }

        let front = NSWorkspace.shared.frontmostApplication
        let timerRunning = (try? store.runningEntry()) != nil

        // Calls (every 2 s).
        if settings.detectCalls, now.timeIntervalSince(lastCallTick) >= 2 {
            lastCallTick = now
            if let ended = calls.tick(now: now), ended.end.timeIntervalSince(ended.start) >= 60 {
                DispatchQueue.main.async { self.delegate?.collectorCallEnded(ended) }
            }
        }

        // Idle.
        switch idle.tick(now: now, suppressed: timerRunning || calls.inCall, frontPid: front?.processIdentifier) {
        case let .becameIdle(since):
            try recorder.truncate(at: since)
        case let .returned(period):
            if period.end.timeIntervalSince(period.start) >= idle.thresholdSeconds, !timerRunning, !calls.inCall {
                DispatchQueue.main.async { self.delegate?.collectorIdleReturned(start: period.start, end: period.end) }
            }
        case .none:
            break
        }

        let paused = lock.withLock { _paused }
        var sample: ActivitySample?
        if !paused, !screenLocked, !asleep, idle.idleSince == nil, let app = front {
            sample = extract(app, now: now)
        }
        try recorder.observe(sample, at: now)

        let status = (recorder.currentSample?.appName, recorder.currentSample?.title, recorder.currentProjectId)
        lock.withLock {
            _status = status
            _idle = idle.idleSince != nil
            _inCall = calls.inCall
            _lastWrite = recorder.lastWriteAt
        }
    }

    // MARK: Extraction

    func extract(_ app: NSRunningApplication, now: Date) -> ActivitySample? {
        let pid = app.processIdentifier
        let bundle = app.bundleIdentifier
        if bundle == TokieBundleID.helper || bundle == "com.apple.loginwindow" { return nil }
        let exec = app.executableURL?.path
        let key = bundle ?? exec.map { "exec:" + $0 } ?? "pid:\(pid)"
        let name = app.localizedName ?? bundle ?? "Unknown"

        // L1
        let ax = AXExtractor.focusedWindow(pid: pid)
        var title = ax?.title
        var path = ax?.document

        // L3 fallback
        if title == nil { title = CGWindowExtractor.frontWindowTitle(pid: pid) }

        if path == nil, let inferred = TitleParser.inferredPath(appBundle: bundle, title: title) { path = inferred }

        // L2 (browsers)
        var profile: String?
        if let browser = BrowserExtractor.browser(for: bundle) {
            let titleChanged = lastAXTitle[pid] != .some(title)
            lastAXTitle[pid] = title
            var tab = lastTab[browser.bundleId]
            let due = now.timeIntervalSince(lastBrowserQuery[browser.bundleId] ?? .distantPast) >= 8
            if browser.family != .firefox, titleChanged || due || tab == nil {
                lastBrowserQuery[browser.bundleId] = now
                if BrowserExtractor.permission(bundleId: browser.bundleId, ask: false) == .granted {
                    tab = BrowserExtractor.activeTab(browser, pid: pid)
                } else {
                    tab = nil
                }
                lastTab[browser.bundleId] = tab
            }
            if browser.family == .firefox, settings.readFirefoxAddressBar, titleChanged || due {
                lastBrowserQuery[browser.bundleId] = now
                lastTab[browser.bundleId] = BrowserExtractor.TabInfo(url: AXExtractor.firefoxAddress(pid: pid), title: title, isPrivate: nil)
                tab = lastTab[browser.bundleId]
            }

            let hasAutomation = browser.family == .firefox || tab != nil
            if hasAutomation || settings.failClosedPrivateWindows {
                if PrivateWindowDetector.isPrivate(browser: browser, tab: browser.family == .firefox ? nil : tab,
                                                   axTitle: title, failClosed: settings.failClosedPrivateWindows) {
                    return ActivitySample(appKey: key, bundleId: bundle, executablePath: exec, appName: name,
                                          title: PrivacyConstants.privateTitle, path: nil)
                }
            }
            if let tab {
                if let t = tab.title, !t.isEmpty { title = t }
                if let u = tab.url, !u.isEmpty { path = u }
            }
            profile = nil
        }

        if let b = bundle, Self.sensitiveApps.contains(b) { title = nil; path = nil }

        return ActivitySample(appKey: key, bundleId: bundle, executablePath: exec, appName: name,
                              title: title, path: path, browserProfile: profile)
    }

    // MARK: Timer recovery

    /// A running timer whose heartbeat stopped more than 120 s ago is frozen at the last heartbeat (§4.2).
    private func checkRunningTimerGap() {
        guard var entry = try? store.runningEntry() else { return }
        let gap = Date().unix - entry.endAt
        guard gap > 120 else {
            try? store.heartbeatRunningTimer()
            return
        }
        let last = Date(unix: entry.endAt)
        entry.isRunning = false
        _ = try? store.save(entry)
        DarwinNotifier.post(.timerChanged)
        DispatchQueue.main.async { self.delegate?.collectorTimerGap(entry: entry, lastHeartbeat: last) }
    }
}
