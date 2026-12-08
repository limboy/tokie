import AppKit
import CoreGraphics
import IOKit.pwr_mgt

/// Seconds since the last keyboard/mouse/trackpad event (`kCGAnyInputEventType`).
public enum IdleProbe {
    public static func secondsSinceLastInput() -> Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }
}

/// True when `pid` holds a display-sleep assertion (video, full-screen playback, Keynote).
public enum PowerAssertionProbe {
    public static func preventsDisplaySleep(pid: pid_t) -> Bool {
        var dict: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&dict) == kIOReturnSuccess, let map = dict?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else {
            return false
        }
        guard let list = map[NSNumber(value: pid)] else { return false }
        return list.contains { ($0["AssertType"] as? String) == "PreventUserIdleDisplaySleep" }
    }
}

/// Idle state machine (§5.2). Suppressed while a timer runs, during calls, or while the front app keeps the display awake.
public final class IdleMonitor {
    public struct Period: Sendable { public var start: Date; public var end: Date }

    public var thresholdSeconds: Double
    public private(set) var idleSince: Date?

    public init(thresholdSeconds: Double) { self.thresholdSeconds = thresholdSeconds }

    public enum Event { case none, becameIdle(since: Date), returned(Period) }

    public func tick(now: Date, suppressed: Bool, frontPid: pid_t?) -> Event {
        let secs = IdleProbe.secondsSinceLastInput()
        if let since = idleSince {
            if secs < thresholdSeconds {
                idleSince = nil
                let end = now.addingTimeInterval(-secs)
                return .returned(Period(start: since, end: max(since, end)))
            }
            return .none
        }
        guard secs >= thresholdSeconds else { return .none }
        if suppressed { return .none }
        if let pid = frontPid, PowerAssertionProbe.preventsDisplaySleep(pid: pid) { return .none }
        let since = now.addingTimeInterval(-secs)
        idleSince = since
        return .becameIdle(since: since)
    }

    public func reset() { idleSince = nil }
}
