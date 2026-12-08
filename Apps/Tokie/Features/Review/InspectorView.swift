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
                    case .hour(let dayStart, let hour):
                        HourInspector(vm: vm, dayStart: dayStart, hour: hour)
                    case .day(let dayStart):
                        DayInspector(vm: vm, dayStart: dayStart)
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

/// The visible week's apps and sites; click one to highlight it across the week.
struct RangeSummary: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel

    var body: some View {
        let items = Array((vm.usage?.items ?? []).prefix(12))
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel("This week")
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
                Text("Click an app or site to highlight it across the week.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
        }
    }
}

// MARK: - Day & Hour

struct DayInspector: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel
    let dayStart: Date

    var body: some View {
        let report = vm.dayReport(for: dayStart)
        let items = Array((report?.items ?? []).prefix(12))
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel("Day")
            Text(DateText.long(dayStart)).font(.system(size: 16, weight: .bold))
            Text("\(DurationFormat.compact(report?.trackedSeconds ?? 0)) tracked")
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink3)
            if items.isEmpty {
                Text("Nothing tracked on this day.").font(.system(size: 12)).foregroundStyle(Theme.muted)
            } else {
                let top = max(1, items.first?.seconds ?? 1)
                ForEach(items) { s in
                    Button { app.focus = s.key; vm.selection = nil } label: {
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
            }
            Button { vm.selection = nil } label: { Text("Back to week summary").frame(maxWidth: .infinity) }
                .buttonStyle(SecondaryButtonStyle())
        }
    }
}

struct HourInspector: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel
    let dayStart: Date
    let hour: Int

    var body: some View {
        let report = vm.hourReport(dayStart: dayStart, hour: hour)
        let items = report?.items ?? []
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(DateText.long(dayStart))
            Text(String(format: "%02d:00 – %02d:00", hour, hour + 1)).font(.system(size: 16, weight: .bold))
            Text("\(DurationFormat.compact(report?.trackedSeconds ?? 0)) tracked")
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink3)
            if items.isEmpty {
                Text("Nothing tracked in this hour.").font(.system(size: 12)).foregroundStyle(Theme.muted)
            } else {
                let top = max(1, items.first?.seconds ?? 1)
                ForEach(items) { s in
                    Button { app.focus = s.key; vm.selection = nil } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                UsageLabel(key: s.key, size: 12, weight: .medium)
                                Spacer()
                                Text(DurationFormat.compact(s.seconds)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink3)
                            }
                            ValueBar(fraction: s.seconds / top, color: Color(hex: s.key.colorHex), height: 4)
                            if let d = s.details.first {
                                Text(d.title).font(.system(size: 11)).foregroundStyle(Theme.muted)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Button { vm.selection = nil } label: { Text("Back to week summary").frame(maxWidth: .infinity) }
                .buttonStyle(SecondaryButtonStyle())
        }
    }
}

// MARK: - Focus

/// One app or site over the visible week.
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
                Text("No time here in this week.").font(.system(size: 12)).foregroundStyle(Theme.muted)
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
