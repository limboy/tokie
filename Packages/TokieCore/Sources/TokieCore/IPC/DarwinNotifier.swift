import Foundation

/// Payload-free cross-process change broadcasts (§2.1).
public enum DarwinNotifier {
    public enum Name: String, CaseIterable, Sendable {
        /// Activities, entries or projects changed.
        case dataChanged = "com.tokie.data-changed"
        /// Rules changed: the helper reloads its engine.
        case rulesChanged = "com.tokie.rules-changed"
        /// Settings changed in `app_metadata`.
        case settingsChanged = "com.tokie.settings-changed"
        /// Timer started or stopped.
        case timerChanged = "com.tokie.timer-changed"
        /// Tracking paused or resumed.
        case trackingStateChanged = "com.tokie.tracking-state-changed"
    }

    public static func post(_ name: Name) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(name.rawValue as CFString), nil, nil, true)
    }

    /// Calls `handler` on the main queue whenever any of `names` is posted (by any process, including this one).
    public final class Observer: @unchecked Sendable {
        private let handler: @Sendable (Name) -> Void
        private let names: [Name]

        public init(_ names: [Name], handler: @escaping @Sendable (Name) -> Void) {
            self.names = names
            self.handler = handler
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            let ptr = Unmanaged.passUnretained(self).toOpaque()
            for n in names {
                CFNotificationCenterAddObserver(center, ptr, { _, observer, name, _, _ in
                    guard let observer, let raw = name?.rawValue as String?, let n = Name(rawValue: raw) else { return }
                    let me = Unmanaged<Observer>.fromOpaque(observer).takeUnretainedValue()
                    DispatchQueue.main.async { me.handler(n) }
                }, n.rawValue as CFString, nil, .deliverImmediately)
            }
        }

        deinit {
            CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque())
        }
    }
}
