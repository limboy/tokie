import AppKit
import CoreAudio

/// Which processes are capturing the microphone right now (CoreAudio process objects, macOS 14.2+).
/// Reads boolean flags only; never opens an audio stream.
public enum CoreAudioProcessProbe {
    public struct Process: Sendable, Hashable { public var pid: pid_t; public var bundleId: String? }

    public static func processesUsingInput() -> [Process] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        var out: [Process] = []
        for id in ids {
            guard uint32(id, kAudioProcessPropertyIsRunningInput) == 1 else { continue }
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            var pa = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectGetPropertyData(id, &pa, 0, nil, &pidSize, &pid)
            out.append(Process(pid: pid, bundleId: string(id, kAudioProcessPropertyBundleID)))
        }
        return out
    }

    static func uint32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var v: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var cf: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &cf) == noErr, let s = cf?.takeRetainedValue() as String? else { return nil }
        return s.isEmpty ? nil : s
    }
}

/// Maps the process CoreAudio reports to the app the user sees (§5.2 `MicOwnerResolver`).
public enum MicOwnerResolver {
    public static func resolve(_ p: CoreAudioProcessProbe.Process) -> String? {
        if let b = p.bundleId {
            if let browser = BrowserExtractor.known.first(where: { b.hasPrefix($0.bundleId) }) { return browser.bundleId }
            if b == "com.apple.WebKit.GPU" {
                return NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").isEmpty ? nil : "com.apple.Safari"
            }
            if b == "com.apple.avconferenced" { return "com.apple.FaceTime" }
            if NSRunningApplication(processIdentifier: p.pid)?.bundleURL?.pathExtension == "app" { return b }
        }
        // Walk up the parent chain to the first process with an app bundle.
        var pid = p.pid
        for _ in 0..<6 {
            if let app = NSRunningApplication(processIdentifier: pid), let b = app.bundleIdentifier, app.activationPolicy == .regular { return b }
            guard let parent = parentPid(pid), parent > 1 else { return nil }
            pid = parent
        }
        return nil
    }

    static func parentPid(_ pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }
}

/// Call / meeting detection state machine (§5.2). Whitelisted meeting apps, or a browser holding the mic
/// with a known meeting URL open. Calls under 60 s are ignored by the caller.
public final class CallDetector {
    public struct Call: Sendable {
        public var appName: String; public var bundleId: String; public var start: Date; public var end: Date
        public init(appName: String, bundleId: String, start: Date, end: Date) { self.appName = appName; self.bundleId = bundleId; self.start = start; self.end = end }
    }

    public static let meetingApps: [String: String] = [
        "us.zoom.xos": "Zoom",
        "com.microsoft.teams2": "Microsoft Teams",
        "com.microsoft.teams": "Microsoft Teams",
        "com.apple.FaceTime": "FaceTime",
        "com.tinyspeck.slackmacgap": "Slack",
        "com.cisco.webexmeetingsapp": "Webex",
        "Cisco-Systems.Spark": "Webex",
    ]
    public static let meetingDomains = ["meet.google.com/", "app.whereby.com/", "teams.microsoft.com/", "teams.live.com/", "zoom.us/wc/", "zoom.us/j/"]

    public private(set) var current: (name: String, bundleId: String, start: Date)?
    private var lastSeen: Date?
    private var lastBrowserCheck: [String: (Date, String?)] = [:]

    public init() {}

    public var inCall: Bool { current != nil }

    /// Returns a finished call when one ends.
    public func tick(now: Date) -> Call? {
        var match: (String, String)?
        for p in CoreAudioProcessProbe.processesUsingInput() {
            guard let owner = MicOwnerResolver.resolve(p) else { continue }
            if let name = Self.meetingApps[owner] { match = (name, owner); break }
            if let browser = BrowserExtractor.browser(for: owner), let pid = NSRunningApplication.runningApplications(withBundleIdentifier: owner).first?.processIdentifier {
                if let name = meetingName(browser: browser, pid: pid, now: now) { match = (name, owner); break }
            }
        }
        if let (name, bundle) = match {
            lastSeen = now
            if current == nil { current = (name, bundle, now) }
            return nil
        }
        // Debounce short gaps (device switches, mute toggles in some apps).
        if let cur = current, let seen = lastSeen, now.timeIntervalSince(seen) > 5 {
            current = nil
            return Call(appName: cur.name, bundleId: cur.bundleId, start: cur.start, end: seen)
        }
        return nil
    }

    func meetingName(browser: BrowserExtractor.Browser, pid: pid_t, now: Date) -> String? {
        if let (at, name) = lastBrowserCheck[browser.bundleId], now.timeIntervalSince(at) < 60 { return name }
        guard !browser.family.usesAccessibility else { return nil }
        guard BrowserExtractor.permission(bundleId: browser.bundleId, ask: false) == .granted else { return nil }
        let urls = BrowserExtractor.allTabURLs(browser, pid: pid)
        var name: String?
        if let hit = urls.first(where: { u in Self.meetingDomains.contains { u.contains($0) } }) {
            if hit.contains("meet.google.com") { name = "Google Meet" }
            else if hit.contains("teams.") { name = "Teams (web)" }
            else if hit.contains("zoom.us") { name = "Zoom (web)" }
            else { name = "Whereby" }
        }
        lastBrowserCheck[browser.bundleId] = (now, name)
        return name
    }
}
