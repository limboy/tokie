import SwiftUI
import TokieCore

struct InspectorView: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch vm.selection {
                    case .activity(let id):
                        if let s = vm.segments.first(where: { $0.id == id }) { ActivityInspector(vm: vm, seg: s) }
                    case .event(let id):
                        if let ev = vm.events.first(where: { $0.id == id }) { EventInspector(event: ev) }
                    case nil:
                        if let key = app.focus {
                            UsageInspector(vm: vm, key: key)
                        } else {
                            RangeSummary(vm: vm)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
            footer
        }
    }

    private var footer: some View {
        HStack(alignment: .top) {
            stat("Tracked", DurationFormat.compact(vm.trackedSeconds))
            stat("Apps", "\(vm.usage?.apps.count ?? 0)")
            stat("Websites", "\(vm.usage?.sites.count ?? 0)")
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 18)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1).padding(.horizontal, 18) }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 11)).foregroundStyle(Theme.muted)
            Text(value).font(.system(size: 15, weight: .bold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Kind label, title and time range shared by the block inspectors.
struct InspectorHeader: View {
    let kind: String
    let title: String
    let start: Double
    let end: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(kind)
            Text(title).font(.system(size: 16, weight: .bold)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            Text("\(TimeFormat.clock(Date(unix: start))) – \(TimeFormat.clock(Date(unix: end))) · \(DurationFormat.compact(end - start))")
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink3)
        }
    }
}

private func detailGrid(_ rows: [(String, String, Bool)]) -> some View {
    Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 8) {
        ForEach(rows.indices, id: \.self) { i in
            GridRow {
                Text(rows[i].0).foregroundStyle(Theme.muted).frame(width: 72, alignment: .leading)
                Text(rows[i].1)
                    .font(rows[i].2 ? .system(size: 11, design: .monospaced) : .system(size: 12))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    .font(.system(size: 12))
}

/// Titles (or pages) with time bars.
private struct DetailList: View {
    let stat: UsageStat

    var body: some View {
        let top = max(1, stat.details.first?.seconds ?? 1)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(stat.details, id: \.self) { d in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(d.title).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(DurationFormat.compact(d.seconds)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink3)
                    }
                    .font(.system(size: 12))
                    ValueBar(fraction: d.seconds / top, color: Color(hex: stat.key.colorHex), height: 4)
                }
            }
        }
    }
}

/// Websites visited within one app, with clickable time bars.
private struct SiteList: View {
    let sites: [UsageStat]
    let select: (UsageStat) -> Void

    var body: some View {
        let top = max(1, sites.first?.seconds ?? 1)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(sites) { site in
                Button { select(site) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            UsageLabel(key: site.key, size: 12)
                            Spacer()
                            Text(DurationFormat.compact(site.seconds)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink3)
                        }
                        ValueBar(fraction: site.seconds / top, color: Color(hex: site.key.colorHex), height: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Nothing selected

/// The visible range's apps and sites; click one to highlight it on the timeline.
struct RangeSummary: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel

    var body: some View {
        let items = Array((vm.usage?.items ?? []).prefix(12))
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(vm.days.count > 1 ? "This range" : "This day")
            Text(DurationFormat.compact(vm.trackedSeconds) + " tracked").font(.system(size: 16, weight: .bold))
            if items.isEmpty {
                Text("Nothing was recorded here. Tokie records the app and window in front while TokieHelper runs.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                let top = max(1, items.first?.seconds ?? 1)
                ForEach(items) { s in
                    Button { app.focus = s.key } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                UsageLabel(key: s.key, size: 12)
                                Spacer()
                                Text(DurationFormat.compact(s.seconds)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink3)
                            }
                            ValueBar(fraction: s.seconds / top, color: Color(hex: s.key.colorHex), height: 4)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Text("Click an app or site to highlight it on the timeline.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
        }
    }
}

// MARK: - Focus

/// One app or site over the visible range.
struct UsageInspector: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel
    let key: UsageKey

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionLabel(key.isSite ? "Website" : "App")
            UsageLabel(key: key, size: 16, weight: .bold)
            if let s = vm.stat(for: key) {
                Text("\(DurationFormat.compact(s.seconds)) · \(percent(s.seconds)) of tracked time")
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink3)
                if key.isSite {
                    Text("In " + s.apps.joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(Theme.ink3)
                } else if let appSites = vm.usage?.sitesByApp[key.label], !appSites.isEmpty {
                    SectionLabel("Websites")
                    SiteList(sites: appSites) { app.focus = $0.key }
                }
                if !s.details.isEmpty {
                    SectionLabel(key.isSite ? "Pages" : "Windows")
                    DetailList(stat: s)
                }
            } else {
                Text("No time here in this range.").font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            Button { app.focus = nil } label: { Text("Show all activity").frame(maxWidth: .infinity) }
                .buttonStyle(SecondaryButtonStyle())
        }
    }

    private func percent(_ secs: Double) -> String {
        guard vm.trackedSeconds > 0 else { return "0%" }
        return "\(Int((secs / vm.trackedSeconds * 100).rounded()))%"
    }
}

// MARK: - Activity

struct ActivityInspector: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel
    let seg: ActivitySegment

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            InspectorHeader(kind: "Mac activity", title: seg.isPrivate ? PrivacyConstants.privateTitle : (seg.title ?? seg.appName),
                            start: seg.startAt, end: seg.endAt)
            detailGrid([
                ("App", seg.appName, false),
                ("Website", seg.isPrivate ? "— (private window)" : (seg.domain ?? "—"), false),
                ("Window", seg.isPrivate ? "— redacted" : (seg.title ?? "—"), false),
                ("Path / URL", seg.isPrivate ? "— redacted" : (seg.path ?? "—"), true),
                ("Source", sourceLabel, false),
            ])
            let on = app.focus == seg.key
            Button { app.focus = on ? nil : seg.key } label: {
                Text(on ? "Show all activity" : "Highlight \(seg.key.label)").frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    private var sourceLabel: String {
        switch seg.source {
        case ActivitySource.macosTracker.rawValue: "macOS tracker · AX + AppleEvent"
        case ActivitySource.iosScreentime.rawValue: "Screen Time import"
        case ActivitySource.callDetector.rawValue: "Call detector"
        case ActivitySource.idleResolved.rawValue: "Idle prompt"
        default: seg.source
        }
    }
}

// MARK: - Event

struct EventInspector: View {
    let event: CalendarEventInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            InspectorHeader(kind: "Calendar event", title: event.title, start: event.startAt, end: event.endAt)
            Text(details).font(.system(size: 12)).foregroundStyle(Theme.ink3).lineSpacing(3)
        }
    }

    private var details: String {
        var parts = [event.calendarTitle]
        if let l = event.location, !l.isEmpty { parts.append(l) }
        if event.attendeeCount > 0 { parts.append("\(event.attendeeCount) attendees") }
        return parts.joined(separator: " · ")
    }
}
