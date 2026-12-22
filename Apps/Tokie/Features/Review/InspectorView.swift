import SwiftUI
import TokieCore

struct InspectorView: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel

    private var isSearching: Bool { !vm.query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SearchField(text: $vm.query, prompt: "Search this \(vm.scope.noun)")
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 2)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if isSearching {
                        SearchResults(vm: vm)
                    } else {
                        page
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

    @ViewBuilder private var page: some View {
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

    /// Changes whenever the inspector switches to a different subject, so the swap cross-fades.
    private var contentID: String {
        if isSearching { return "search" }
        return switch vm.selection {
        case .hour(let d, let h): "hour-\(d.timeIntervalSince1970)-\(h)"
        case .day(let d): "day-\(d.timeIntervalSince1970)"
        case nil: app.focus.map { "focus-\($0.isSite ? "site" : "app")-\($0.label)" } ?? "summary-\(vm.scope.noun)"
        }
    }

    private var footer: some View {
        HStack(alignment: .top) {
            stat("Daily average", vm.activeDays > 0 ? DurationFormat.compact(vm.trackedSeconds / Double(vm.activeDays)) : "–",
                 help: vm.activeDays == 1 ? "Over 1 day with activity" : "Over \(vm.activeDays) days with activity")
            let busiest = vm.busiestDay
            stat("Busiest day", busiest.map { vm.scope == .week ? DateText.weekdayShort($0.day.start) : DateText.short($0.day.start) } ?? "–",
                 help: busiest.map { "\(DateText.long($0.day.start)) · \(DurationFormat.compact($0.totalSeconds))" })
            let peak = vm.peakHour
            stat("Peak hour", peak.map { DateText.hour($0.hour) } ?? "–",
                 help: peak.map { "\(DateText.hourSpan($0.hour)) · \(DurationFormat.compact($0.seconds)) this \(vm.scope.noun)" })
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 18)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1).padding(.horizontal, 18) }
    }

    private func stat(_ label: String, _ value: String, help: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 11)).foregroundStyle(Theme.muted)
            Text(value).font(Theme.figures(15, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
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

/// The inspector's search box. ⌘F focuses it; Esc clears it, then gives the keyboard back to the charts.
private struct SearchField: View {
    @EnvironmentObject var app: AppModel
    @Binding var text: String
    let prompt: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($focused)
                .onExitCommand { focused = false }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
                .help("Clear (Esc)")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.canvas))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(focused ? Theme.accent : Theme.border2, lineWidth: focused ? 1.5 : 1))
        .onTapGesture { focused = true }
        .help("Find apps, websites and window titles (⌘F)")
        .onChange(of: app.searchRequests) { focused = true }
        // Picking something in the charts or a list empties the field; hand the keyboard back too.
        .onChange(of: text) { _, new in if new.isEmpty { focused = false } }
    }
}

/// Apps and websites as two tabs over one list.
private struct UsageTabs: View {
    @ObservedObject var vm: ReviewModel
    let report: UsageReport

    var body: some View {
        // Without websites there's nothing to switch to.
        let sites = vm.listsSites && !report.sites.isEmpty
        VStack(alignment: .leading, spacing: 10) {
            if !report.sites.isEmpty {
                SegmentPicker(items: [.init(value: false, label: "Apps \(report.apps.count)"),
                                      .init(value: true, label: "Websites \(report.sites.count)")],
                              selection: sites, fills: true) { vm.listsSites = $0 }
            }
            UsageList(vm: vm, items: sites ? report.sites : report.apps).id(sites)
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

    @State private var showsAll = false
    private static let limit = 12

    var body: some View {
        let top = items.first?.seconds ?? 1
        // Never hide a single leftover behind a button that takes the same room.
        let collapses = items.count > Self.limit + 1
        VStack(alignment: .leading, spacing: 2) {
            ForEach(collapses && !showsAll ? Array(items.prefix(Self.limit)) : items) { s in
                UsageRow(stat: s, top: top, bundleId: vm.bundleId(for: s.key), weight: weight, caption: caption(s),
                         help: "Highlight \(s.key.label) across the \(vm.scope.noun)") {
                    vm.selection = nil
                    app.focus = s.key
                }
                .contextMenu {
                    Button("Highlight \(s.key.label)") { vm.selection = nil; app.focus = s.key }
                    Divider()
                    Button("Never Record \(s.key.label)…") { app.pendingExclusion = s.key }
                        .disabled(app.isReadOnly)
                }
            }
            if collapses {
                Button(showsAll ? "Show fewer" : "Show all \(items.count)") { showsAll.toggle() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 6)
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
        let noun = vm.scope.noun
        let current = app.isShowingCurrentPeriod
        VStack(alignment: .leading, spacing: 14) {
            InspectorHeader(section: current ? "This \(noun)" : vm.scope.rawValue, subtitle: comparison(current)) {
                Text(DurationFormat.compact(vm.trackedSeconds) + " tracked").font(Theme.figures(16, weight: .bold))
            }
            if let usage = vm.usage, !usage.apps.isEmpty {
                UsageTabs(vm: vm, report: usage)
                Text("Click \(vm.listsSites ? "a website" : "an app")\(vm.scope == .week ? ", a day or an hour" : " or a day") for details.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
            } else {
                EmptyNote(text: current
                    ? "Nothing recorded yet this \(noun). Tokie records the app and window in front while TokieHelper runs."
                    : "Nothing was recorded this \(noun).")
            }
        }
    }

    /// "1h 20m more than by this time last week". Stated plainly, not colored: more time isn't good or bad.
    private func comparison(_ current: Bool) -> String? {
        guard let previous = vm.previousSeconds, vm.trackedSeconds > 0 else { return nil }
        let noun = vm.scope.noun
        let earlier = current ? "by this time last \(noun)" : "the \(noun) before"
        let delta = vm.trackedSeconds - previous
        guard abs(delta) >= 60 else { return "About the same as \(earlier)" }
        return "\(DurationFormat.compact(abs(delta))) \(delta > 0 ? "more" : "less") than \(earlier)"
    }
}

// MARK: - Search

/// Everything in the visible week or month that matches the search field.
private struct SearchResults: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel

    var body: some View {
        let found = vm.search()
        VStack(alignment: .leading, spacing: 14) {
            InspectorHeader(section: "Search", subtitle: "“\(vm.query.trimmingCharacters(in: .whitespaces))” this \(vm.scope.noun)") {
                Text(DurationFormat.compact(found?.seconds ?? 0) + " tracked").font(Theme.figures(16, weight: .bold))
            }
            if let found, !found.isEmpty {
                if !found.items.isEmpty {
                    SectionLabel("Apps & websites")
                    UsageList(vm: vm, items: found.items)
                }
                if !found.windows.isEmpty {
                    SectionLabel("Windows & pages")
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(found.windows) { w in windowRow(w) }
                    }
                }
            } else {
                EmptyNote(text: "No app, website or window title matches.")
            }
        }
    }

    private func windowRow(_ w: ActivitySearch.Window) -> some View {
        Button { app.focus = w.key } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(w.title).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(DurationFormat.compact(w.seconds)).font(Theme.figures(12)).foregroundStyle(Theme.ink3)
                }
                HStack(spacing: 5) {
                    ColorDot(color: Theme.usage(w.key), size: 6)
                    Text(w.key.label).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowHoverStyle())
        .padding(.horizontal, -8)
        .help("\(w.title)\nHighlight \(w.key.label) across the \(vm.scope.noun)")
    }
}

// MARK: - Day & Hour

struct DayInspector: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel
    let dayStart: Date

    var body: some View {
        let report = vm.dayReport(for: dayStart)
        VStack(alignment: .leading, spacing: 14) {
            BackLink(title: "\(vm.scope.rawValue) summary") { vm.selection = nil }
            InspectorHeader(section: Calendar.current.isDateInToday(dayStart) ? "Today" : "Day",
                            subtitle: subtitle(report)) {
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
            if let report, !report.apps.isEmpty {
                UsageTabs(vm: vm, report: report)
            } else {
                EmptyNote(text: "Nothing tracked on this day.")
            }
        }
    }

    /// "7h 5m tracked · 09:00 – 17:50"
    private func subtitle(_ report: UsageReport?) -> String {
        let total = "\(DurationFormat.compact(report?.trackedSeconds ?? 0)) tracked"
        guard let span = vm.activeSpan(on: dayStart) else { return total }
        return "\(total) · \(DateText.time(span.from)) – \(DateText.time(span.to))"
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
                    UsageLabel(key: key, bundleId: vm.bundleId(for: key), size: 16, weight: .bold)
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
                    UsageLabel(key: key, bundleId: vm.bundleId(for: key), size: 16, weight: .bold)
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
