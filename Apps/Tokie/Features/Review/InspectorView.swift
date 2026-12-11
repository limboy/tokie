import SwiftUI
import TokieCore

struct InspectorView: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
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
                .id(contentID)
                .transition(.opacity)
            }
            .animation(.easeOut(duration: 0.15), value: contentID)
            footer
        }
    }

    /// Changes whenever the inspector switches to a different subject, so the swap cross-fades.
    private var contentID: String {
        switch vm.selection {
        case .hour(let d, let h): "hour-\(d.timeIntervalSince1970)-\(h)"
        case .day(let d): "day-\(d.timeIntervalSince1970)"
        case nil: app.focus.map { "focus-\($0.isSite ? "site" : "app")-\($0.label)" } ?? "summary-\(vm.scope.noun)"
        }
    }

    private var footer: some View {
        HStack(alignment: .top) {
            stat("Daily average", vm.activeDays > 0 ? DurationFormat.compact(vm.trackedSeconds / Double(vm.activeDays)) : "–",
                 help: vm.activeDays == 1 ? "Over 1 day with activity" : "Over \(vm.activeDays) days with activity")
            stat("Apps", "\(vm.usage?.apps.count ?? 0)")
            stat("Websites", "\(vm.usage?.sites.count ?? 0)")
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 18)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1).padding(.horizontal, 18) }
    }

    private func stat(_ label: String, _ value: String, help: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 11)).foregroundStyle(Theme.muted)
            Text(value).font(Theme.figures(15, weight: .bold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(help ?? "")
    }
}

/// Small "‹ Week summary" link that steps back out of a day, hour or highlighted app.
private struct BackLink: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(Theme.accent)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(title) (Esc)")
    }
}

/// Section title, headline and muted subtitle shared by every inspector page.
private struct InspectorHeader<Title: View>: View {
    let section: String
    let subtitle: String?
    @ViewBuilder var title: Title

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(section)
            title
            if let subtitle {
                Text(subtitle).font(Theme.figures(12)).foregroundStyle(Theme.ink3)
            }
        }
    }
}

private struct EmptyNote: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }
}

/// Titles (or pages) with time bars.
private struct DetailList: View {
    let stat: UsageStat

    var body: some View {
        let top = max(1, stat.details.first?.seconds ?? 1)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(stat.details, id: \.self) { d in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(d.title).lineLimit(1).truncationMode(.middle).help(d.title)
                        Spacer(minLength: 8)
                        Text(DurationFormat.compact(d.seconds)).font(Theme.figures(12)).foregroundStyle(Theme.ink3)
                    }
                    .font(.system(size: 12))
                    ValueBar(fraction: d.seconds / top, color: Theme.usage(stat.key).opacity(0.75), height: 4)
                }
            }
        }
    }
}

/// A list of apps or sites; clicking one highlights it across the week or month.
private struct UsageList: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel
    let items: [UsageStat]
    var weight: Font.Weight = .regular
    var caption: (UsageStat) -> String? = { _ in nil }

    var body: some View {
        let top = items.first?.seconds ?? 1
        VStack(alignment: .leading, spacing: 2) {
            ForEach(items) { s in
                UsageRow(stat: s, top: top, weight: weight, caption: caption(s),
                         help: "Highlight \(s.key.label) across the \(vm.scope.noun)") {
                    vm.selection = nil
                    app.focus = s.key
                }
            }
        }
    }
}

// MARK: - Nothing selected

/// The visible week's or month's apps; click one to highlight it across the range.
struct RangeSummary: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel

    var body: some View {
        let items = Array((vm.usage?.apps ?? []).prefix(12))
        let noun = vm.scope.noun
        let current = app.isShowingCurrentPeriod
        VStack(alignment: .leading, spacing: 14) {
            InspectorHeader(section: current ? "This \(noun)" : vm.scope.rawValue, subtitle: nil) {
                Text(DurationFormat.compact(vm.trackedSeconds) + " tracked").font(Theme.figures(16, weight: .bold))
            }
            if items.isEmpty {
                EmptyNote(text: current
                    ? "Nothing recorded yet this \(noun). Tokie records the app and window in front while TokieHelper runs."
                    : "Nothing was recorded this \(noun).")
            } else {
                UsageList(vm: vm, items: items)
                Text(vm.scope == .week ? "Click an app, a day or an hour for details." : "Click an app or a day for details.")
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
        let items = Array((report?.apps ?? []).prefix(12))
        VStack(alignment: .leading, spacing: 14) {
            BackLink(title: "\(vm.scope.rawValue) summary") { vm.selection = nil }
            InspectorHeader(section: Calendar.current.isDateInToday(dayStart) ? "Today" : "Day",
                            subtitle: "\(DurationFormat.compact(report?.trackedSeconds ?? 0)) tracked") {
                Text(DateText.long(dayStart)).font(.system(size: 16, weight: .bold))
            }
            if vm.scope == .month {
                Button { app.showWeek(containing: dayStart) } label: {
                    Label("Show hours in Week view", systemImage: "chart.bar.xaxis")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(SmallBorderedButtonStyle())
                .help("Open the week around \(DateText.short(dayStart)) (⌘1)")
            }
            if items.isEmpty {
                EmptyNote(text: "Nothing tracked on this day.")
            } else {
                UsageList(vm: vm, items: items)
            }
        }
    }
}

struct HourInspector: View {
    @ObservedObject var vm: ReviewModel
    let dayStart: Date
    let hour: Int

    var body: some View {
        let report = vm.hourReport(dayStart: dayStart, hour: hour)
        let items = report?.apps ?? []
        VStack(alignment: .leading, spacing: 14) {
            BackLink(title: "\(vm.scope.rawValue) summary") { vm.selection = nil }
            InspectorHeader(section: DateText.long(dayStart),
                            subtitle: "\(DurationFormat.compact(report?.trackedSeconds ?? 0)) tracked") {
                Text(DateText.hourSpan(hour)).font(Theme.figures(16, weight: .bold))
            }
            if items.isEmpty {
                EmptyNote(text: "Nothing tracked in this hour.")
            } else {
                UsageList(vm: vm, items: items, weight: .medium) { $0.details.first?.title }
            }
        }
    }
}

// MARK: - Focus

/// One app or site over the visible week or month.
struct UsageInspector: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel
    let key: UsageKey

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            BackLink(title: "All activity") { app.focus = nil }
            if let s = vm.stat(for: key) {
                InspectorHeader(section: key.isSite ? "Website" : "App",
                                subtitle: "\(DurationFormat.compact(s.seconds)) · \(percent(s.seconds)) of tracked time") {
                    UsageLabel(key: key, size: 16, weight: .bold)
                }
                if key.isSite, !s.apps.isEmpty {
                    Text("In " + s.apps.joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(Theme.ink3)
                }
                byDay
                if !key.isSite, let appSites = vm.usage?.sitesByApp[key.label], !appSites.isEmpty {
                    SectionLabel("Websites")
                    UsageList(vm: vm, items: appSites)
                }
                if !s.details.isEmpty {
                    SectionLabel(key.isSite ? "Pages" : "Windows")
                    DetailList(stat: s)
                }
            } else {
                InspectorHeader(section: key.isSite ? "Website" : "App", subtitle: nil) {
                    UsageLabel(key: key, size: 16, weight: .bold)
                }
                EmptyNote(text: "No time here in this \(vm.scope.noun).")
            }
        }
    }

    /// One small column per day (seven in a week, up to 31 in a month): how much of each day went to this app or site.
    private var byDay: some View {
        let days = vm.hourlyDays.map { d in (start: d.day.start, seconds: vm.seconds(of: key, in: d)) }
        let top = max(1, days.map(\.seconds).max() ?? 1)
        let color = Theme.usage(key)
        let isMonth = vm.scope == .month
        let radius: CGFloat = isMonth ? 1.5 : 3
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("By day")
            HStack(alignment: .bottom, spacing: isMonth ? 2 : 6) {
                ForEach(days, id: \.start) { d in
                    let today = Calendar.current.isDateInToday(d.start)
                    let dayNum = Calendar.current.component(.day, from: d.start)
                    VStack(spacing: 4) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: radius).fill(Theme.track)
                            if d.seconds > 0 {
                                RoundedRectangle(cornerRadius: radius).fill(color)
                                    .frame(height: max(3, 44 * d.seconds / top))
                            }
                        }
                        .frame(height: 44)
                        .overlay(alignment: .bottom) {
                            if isMonth && today {
                                Rectangle().fill(Theme.accent).frame(height: 2).offset(y: 3)
                            }
                        }
                        .opacity(d.start > vm.now ? 0.45 : 1)
                        // A month labels the 1st and every seventh day after it; a week labels every weekday.
                        // Overlaid so a month's day numbers never widen their thin column.
                        Color.clear.frame(height: 13).overlay(alignment: .top) {
                            Text(isMonth ? ((dayNum - 1) % 7 == 0 ? "\(dayNum)" : "") : DateText.weekdayShort(d.start))
                                .font(.system(size: 10, weight: today && !isMonth ? .semibold : .regular).monospacedDigit())
                                .foregroundStyle(today && !isMonth ? Theme.accent : Theme.muted)
                                .fixedSize()
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .help("\(DateText.long(d.start)) · \(d.seconds > 0 ? DurationFormat.compact(d.seconds) : "none")")
                    .onTapGesture { vm.selection = .day(d.start) }
                }
            }
        }
    }

    private func percent(_ secs: Double) -> String {
        guard vm.trackedSeconds > 0 else { return "0%" }
        return "\(Int((secs / vm.trackedSeconds * 100).rounded()))%"
    }
}
