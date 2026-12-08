import AppKit
import EventKit
import TokieCore

/// EventKit access, held only by TokieHelper so the calendar prompt appears once (§5.3).
public final class CalendarService: @unchecked Sendable {
    let store = EKEventStore()

    public init() {}

    public var authorization: PermissionState {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .notDetermined: .notDetermined
        case .writeOnly: .needsAttention
        default: .denied
        }
    }

    public func requestAccess() async -> Bool {
        (try? await store.requestFullAccessToEvents()) ?? false
    }

    public func calendars(enabled: [String]?) -> [CalendarInfo] {
        guard authorization == .granted else { return [] }
        return store.calendars(for: .event).map { cal in
            CalendarInfo(id: cal.calendarIdentifier, title: cal.title, source: cal.source.title, colorHex: Self.hex(cal.color),
                         enabled: enabled.map { ids in ids.contains(cal.calendarIdentifier) } ?? true)
        }
    }

    public func events(from: Date, to: Date, calendarIds: [String]?) -> [CalendarEventInfo] {
        guard authorization == .granted else { return [] }
        var cals = store.calendars(for: .event)
        if let ids = calendarIds { cals = cals.filter { ids.contains($0.calendarIdentifier) } }
        guard !cals.isEmpty else { return [] }
        let pred = store.predicateForEvents(withStart: from, end: to, calendars: cals)
        return store.events(matching: pred).map { e in
            CalendarEventInfo(id: e.eventIdentifier ?? UUID().uuidString, title: e.title ?? "(No title)",
                              startAt: e.startDate.unix, endAt: e.endDate.unix, calendarTitle: e.calendar.title,
                              colorHex: Self.hex(e.calendar.color), location: e.location,
                              attendeeCount: e.attendees?.count ?? 0, isAllDay: e.isAllDay)
        }.sorted { $0.startAt < $1.startAt }
    }

    static func hex(_ c: NSColor?) -> String {
        guard let c = c?.usingColorSpace(.sRGB) else { return "#0CA678" }
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }
}
