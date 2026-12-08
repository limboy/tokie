import AppKit
import Carbon

/// L2: active tab URL/title through raw Apple Events with a 300 ms reply timeout (§5.1).
///
/// Never prompts: only sends after `AEDeterminePermissionToAutomateTarget(askUserIfNeeded: false)` says yes,
/// and only to the process that is already frontmost (sending to a closed app would launch it).
public enum BrowserExtractor {
    public enum Family: Sendable {
        case chromium, safari, firefox, ladybird
        public var usesAccessibility: Bool { self == .firefox || self == .ladybird }
    }

    public struct Browser: Sendable, Hashable {
        public var bundleId: String
        public var name: String
        public var family: Family
    }

    public static let known: [Browser] = [
        Browser(bundleId: "com.apple.Safari", name: "Safari", family: .safari),
        Browser(bundleId: "com.google.Chrome", name: "Chrome", family: .chromium),
        Browser(bundleId: "company.thebrowser.Browser", name: "Arc", family: .chromium),
        Browser(bundleId: "com.brave.Browser", name: "Brave", family: .chromium),
        Browser(bundleId: "com.microsoft.edgemac", name: "Edge", family: .chromium),
        Browser(bundleId: "com.vivaldi.Vivaldi", name: "Vivaldi", family: .chromium),
        Browser(bundleId: "org.mozilla.firefox", name: "Firefox", family: .firefox),
        Browser(bundleId: "org.ladybird.Ladybird", name: "Ladybird", family: .ladybird),
    ]

    public static func browser(for bundleId: String?) -> Browser? {
        guard let bundleId else { return nil }
        return known.first { $0.bundleId == bundleId }
    }

    public struct TabInfo: Sendable, Equatable {
        public var url: String?
        public var title: String?
        /// nil = could not be determined (treated as private when fail-closed).
        public var isPrivate: Bool?
    }

    public enum Permission: Sendable { case granted, needsConsent, denied, notRunning, unknown }

    public static func permission(bundleId: String, ask: Bool) -> Permission {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleId)
        guard let desc = target.aeDesc else { return .unknown }
        let status = AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask)
        switch Int(status) {
        case Int(noErr): return .granted
        case -1744: return .needsConsent // errAEEventWouldRequireUserConsent
        case -1743: return .denied // errAEEventNotPermitted
        case -600: return .notRunning // procNotFound
        default: return .unknown
        }
    }

    // MARK: Object specifiers

    static func fourCC(_ s: String) -> FourCharCode {
        s.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
    }

    static func specifier(want: String, form: String, data: NSAppleEventDescriptor, from: NSAppleEventDescriptor?) -> NSAppleEventDescriptor {
        let rec = NSAppleEventDescriptor.record().coerce(toDescriptorType: fourCC("obj "))!
        rec.setDescriptor(NSAppleEventDescriptor(typeCode: fourCC(want)), forKeyword: fourCC("want"))
        rec.setDescriptor(NSAppleEventDescriptor(enumCode: fourCC(form)), forKeyword: fourCC("form"))
        rec.setDescriptor(data, forKeyword: fourCC("seld"))
        rec.setDescriptor(from ?? NSAppleEventDescriptor.null(), forKeyword: fourCC("from"))
        return rec
    }

    static func property(_ code: String, of container: NSAppleEventDescriptor?) -> NSAppleEventDescriptor {
        specifier(want: "prop", form: "prop", data: NSAppleEventDescriptor(typeCode: fourCC(code)), from: container)
    }

    static var frontWindow: NSAppleEventDescriptor {
        specifier(want: "cwin", form: "indx", data: NSAppleEventDescriptor(int32: 1), from: nil)
    }

    /// `get <spec>` sent to `pid` with a hard reply timeout.
    static func get(_ spec: NSAppleEventDescriptor, pid: pid_t, timeout: TimeInterval = 0.3) -> NSAppleEventDescriptor? {
        let target = NSAppleEventDescriptor(processIdentifier: pid)
        let event = NSAppleEventDescriptor(eventClass: fourCC("core"), eventID: fourCC("getd"), targetDescriptor: target,
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(spec, forKeyword: keyDirectObject)
        do {
            let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: timeout)
            return reply.paramDescriptor(forKeyword: keyDirectObject)
        } catch {
            return nil
        }
    }

    /// Reads URL, title and private-mode signal of the front window's active tab.
    public static func activeTab(_ browser: Browser, pid: pid_t) -> TabInfo? {
        switch browser.family {
        case .chromium:
            let tab = property("acTa", of: frontWindow)
            let url = get(property("URL ", of: tab), pid: pid)?.stringValue
            let title = get(property("pnam", of: tab), pid: pid)?.stringValue
            guard url != nil || title != nil else { return nil }
            var isPrivate: Bool?
            if browser.bundleId == "company.thebrowser.Browser" {
                // Arc exposes `incognito` on windows (to be confirmed in M0); unknown means fail-closed.
                if let d = get(property("Incg", of: frontWindow), pid: pid) { isPrivate = d.booleanValue }
            } else if let mode = get(property("mode", of: frontWindow), pid: pid)?.stringValue {
                isPrivate = mode == "incognito"
            }
            return TabInfo(url: url, title: title, isPrivate: isPrivate)
        case .safari:
            let tab = property("cTab", of: frontWindow)
            let url = get(property("pURL", of: tab), pid: pid)?.stringValue
            let title = get(property("pnam", of: tab), pid: pid)?.stringValue
            guard url != nil || title != nil else { return nil }
            // Safari has no scriptable private flag; the caller cross-checks with the AX title.
            return TabInfo(url: url, title: title, isPrivate: nil)
        case .firefox, .ladybird:
            return nil
        }
    }

    /// Every tab URL of every window (used only while a browser holds the microphone).
    public static func allTabURLs(_ browser: Browser, pid: pid_t) -> [String] {
        guard !browser.family.usesAccessibility else { return [] }
        let tabClass = browser.family == .safari ? "bTab" : "CrTb"
        let allWindows = specifier(want: "cwin", form: "indx", data: NSAppleEventDescriptor(enumCode: fourCC("all ")), from: nil)
        let allTabs = specifier(want: tabClass, form: "indx", data: NSAppleEventDescriptor(enumCode: fourCC("all ")), from: allWindows)
        let urlCode = browser.family == .safari ? "pURL" : "URL "
        guard let result = get(property(urlCode, of: allTabs), pid: pid, timeout: 1.0) else { return [] }
        var out: [String] = []
        func collect(_ d: NSAppleEventDescriptor) {
            if d.numberOfItems > 0 {
                for i in 1...d.numberOfItems { if let item = d.atIndex(i) { collect(item) } }
            } else if let s = d.stringValue {
                out.append(s)
            }
        }
        collect(result)
        return out
    }
}

/// Fail-closed private window decision (§5.1 table).
public enum PrivateWindowDetector {
    public static func isPrivate(browser: BrowserExtractor.Browser, tab: BrowserExtractor.TabInfo?, axTitle: String?, failClosed: Bool) -> Bool {
        switch browser.family {
        case .firefox:
            guard let axTitle else { return failClosed }
            return axTitle.hasSuffix("Private Browsing") || axTitle.hasSuffix("Navigation privée") || axTitle.hasSuffix("Privater Modus")
        case .ladybird:
            guard let axTitle else { return failClosed }
            return axTitle.hasSuffix("(Private)") || axTitle.hasSuffix("Private Browsing")
        case .chromium:
            guard let tab else { return failClosed }
            guard let flag = tab.isPrivate else { return failClosed }
            return flag
        case .safari:
            // A normal window's AX title equals the scripted active tab's name; private windows are
            // invisible to scripting, so they disagree (or scripting fails).
            guard let tab, let tabTitle = tab.title else { return failClosed }
            guard let axTitle else { return failClosed }
            if axTitle == tabTitle || axTitle.hasPrefix(tabTitle) { return false }
            return failClosed
        }
    }
}
