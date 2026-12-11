import SwiftUI
import TokieCore

/// A calendar month: one quiet tile per day with its tracked time, its busiest apps and a 24-hour activity
/// strip, plus each week's total down the right edge.
struct MonthCalendar: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel

    private static let spacing: CGFloat = 6
    private static let minCellH: CGFloat = 104
    private static let headerH: CGFloat = 20
    private static let weekColW: CGFloat = 58
    private static let vPad: CGFloat = 12

    var body: some View {
        GeometryReader { g in
            let rows = weeks
            let n = CGFloat(max(1, rows.count))
            let avail = g.size.height - 2 * Self.vPad - Self.headerH - n * Self.spacing
            let cellH = max(Self.minCellH, floor(avail / n))
            ScrollView(.vertical) {
                VStack(spacing: Self.spacing) {
                    weekdayHeader
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: Self.spacing) {
                            ForEach(0..<7, id: \.self) { c in
                                Group {
                                    if let d = row[c] {
                                        MonthDayCell(vm: vm, dayUsage: d)
                                    } else {
                                        Color.clear
                                    }
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            WeekTotalButton(vm: vm, days: row.compactMap { $0 })
                                .frame(width: Self.weekColW)
                        }
                        .frame(height: cellH)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, Self.vPad)
            }
            .scrollDisabled(cellH > Self.minCellH)
        }
        .background(Color.clear.contentShape(Rectangle()).onTapGesture { vm.selection = nil })
        .frame(minWidth: 560)
    }

    /// The month laid out in calendar weeks, padded with empty slots before the 1st and after the last day.
    private var weeks: [[HourlyDayUsage?]] {
        guard let first = vm.hourlyDays.first else { return [] }
        let cal = Calendar.current
        let lead = (cal.component(.weekday, from: first.day.start) - cal.firstWeekday + 7) % 7
        var slots: [HourlyDayUsage?] = Array(repeating: nil, count: lead) + vm.hourlyDays.map { $0 }
        while slots.count % 7 != 0 { slots.append(nil) }
        return stride(from: 0, to: slots.count, by: 7).map { Array(slots[$0..<$0 + 7]) }
    }

    private var weekdayHeader: some View {
        let cal = Calendar.current
        let symbols = cal.shortStandaloneWeekdaySymbols
        let ordered = (0..<7).map { symbols[(cal.firstWeekday - 1 + $0) % 7] }
        return HStack(spacing: Self.spacing) {
            ForEach(ordered, id: \.self) { s in
                SectionLabel(s).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10)
            }
            SectionLabel("Week").frame(width: Self.weekColW, alignment: .trailing).padding(.trailing, 8)
        }
        .frame(height: Self.headerH)
    }
}

// MARK: - Day tile

private struct MonthDayCell: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel
    let dayUsage: HourlyDayUsage

    @State private var hovered = false

    private static let appRowH: CGFloat = 16
    private static let stripH: CGFloat = 20

    private var day: Date { dayUsage.day.start }
    private var isToday: Bool { Calendar.current.isDateInToday(day) }
    private var isFuture: Bool { day > vm.now }
    private var isSelected: Bool { vm.selection == .day(day) }

    /// What the tile reports: the whole day, or only the highlighted app or site.
    private var shownSeconds: Double {
        guard let focus = app.focus else { return dayUsage.totalSeconds }
        return vm.seconds(of: focus, in: dayUsage)
    }

    var body: some View {
        Button {
            vm.selection = isSelected ? nil : .day(day)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                header
                if !isFuture && dayUsage.totalSeconds > 0 {
                    appList
                        .padding(.top, 6)
                    HourStrip(vm: vm, dayUsage: dayUsage, isToday: isToday)
                        .frame(height: Self.stripH)
                        .padding(.top, 4)
                } else {
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(stroke, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .opacity(isFuture ? 0.45 : 1)
        .allowsHitTesting(!isFuture)
        .help(isFuture ? "" : tooltip)
        .accessibilityLabel(tooltip)
        .animation(.easeOut(duration: 0.12), value: hovered)
        .animation(.easeOut(duration: 0.15), value: isSelected)
    }

    // MARK: Header: date and total

    private var header: some View {
        HStack(alignment: .center, spacing: 4) {
            dayNumber
            Spacer(minLength: 2)
            if !isFuture {
                Text(shownSeconds > 0 ? DurationFormat.compact(shownSeconds) : "–")
                    .font(Theme.figures(12, weight: shownSeconds > 0 ? .semibold : .regular))
                    .foregroundStyle(shownSeconds > 0 ? Theme.ink : Theme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .frame(height: 22)
    }

    private var dayNumber: some View {
        let n = Calendar.current.component(.day, from: day)
        return Text("\(n)")
            .font(Theme.figures(12, weight: .semibold))
            .foregroundStyle(isToday ? Color.white : Theme.ink2)
            .frame(minWidth: 22, minHeight: 22)
            .background { if isToday { Circle().fill(Theme.accent) } }
            .padding(.leading, isToday ? -5 : -6)
    }

    // MARK: Busiest apps

    private struct AppLine: Identifiable {
        var key: UsageKey
        var seconds: Double
        var id: UsageKey { key }
    }

    /// The day's apps busiest first; with a highlight, the highlighted item's own breakdown instead.
    private var lines: [AppLine] {
        if let focus = app.focus {
            let secs = vm.seconds(of: focus, in: dayUsage)
            return secs > 0 ? [AppLine(key: focus, seconds: secs)] : []
        }
        return vm.daySlices(dayUsage).map { AppLine(key: $0.key, seconds: $0.seconds) }
    }

    /// As many rows as the tile has room for; the last row turns into "+N more" when some don't fit.
    private var appList: some View {
        GeometryReader { g in
            let all = lines
            let fit = max(0, Int(g.size.height / Self.appRowH))
            let overflow = all.count > fit
            let shown = overflow ? max(0, fit - 1) : all.count
            let narrow = g.size.width < 84
            VStack(alignment: .leading, spacing: 0) {
                ForEach(all.prefix(shown)) { line in
                    HStack(spacing: 5) {
                        ColorDot(color: Theme.usage(line.key), size: 6)
                        if !narrow {
                            Text(line.key.label)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.ink2)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Spacer(minLength: 4)
                        Text(DurationFormat.compact(line.seconds))
                            .font(Theme.figures(10.5))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .frame(height: Self.appRowH)
                }
                if overflow && fit > 0 {
                    Text("+\(all.count - shown) more")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.muted)
                        .frame(height: Self.appRowH)
                        .padding(.leading, 11)
                }
            }
            .frame(width: g.size.width, alignment: .topLeading)
        }
    }

    // MARK: Chrome

    private var fill: Color {
        if isSelected { return Theme.accentBg.opacity(0.6) }
        if hovered { return Theme.selectedRow.opacity(0.55) }
        return Theme.panel
    }

    private var stroke: Color {
        if isSelected { return Theme.accentBorder }
        return hovered ? Theme.border2 : Theme.border
    }

    private var tooltip: String {
        let date = DateText.long(day)
        guard dayUsage.totalSeconds > 0 else { return "\(date) · No activity" }
        if let focus = app.focus {
            return "\(date) · \(focus.label) \(DurationFormat.compact(shownSeconds)) of \(DurationFormat.compact(dayUsage.totalSeconds))"
        }
        var parts = ["\(date) · \(DurationFormat.compact(dayUsage.totalSeconds))"]
        let active = dayUsage.hours.filter { $0.totalSeconds > 0 }
        if let first = active.first, let last = active.last {
            parts.append("active \(String(format: "%02d:00", first.hour))–\(String(format: "%02d:00", last.hour + 1))")
        }
        return parts.joined(separator: " · ")
    }
}

/// 24 hairline columns, one per hour, each as tall as that hour was busy and tinted by its leading app,
/// so the shape of the day (late start, lunch gap, evening work) reads at a glance.
private struct HourStrip: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel
    let dayUsage: HourlyDayUsage
    let isToday: Bool

    var body: some View {
        Canvas { ctx, size in
            let tickH: CGFloat = 3
            let plotH = size.height - tickH - 1
            let slot = size.width / 24
            let barW = max(1.5, slot - (slot > 4 ? 1.5 : 0.75))

            // Baseline and 06/12/18 ticks.
            ctx.fill(Path(CGRect(x: 0, y: plotH, width: size.width, height: 1)), with: .color(Theme.border))
            for h in [6, 12, 18] {
                let x = (CGFloat(h) * slot).rounded()
                ctx.fill(Path(CGRect(x: x - 0.5, y: plotH + 1, width: 1, height: tickH)), with: .color(Theme.border2))
            }

            for bucket in dayUsage.hours {
                let (secs, color) = value(bucket)
                guard secs > 0 else { continue }
                let h = max(1.5, CGFloat(min(secs, 3600) / 3600) * plotH)
                let rect = CGRect(x: CGFloat(bucket.hour) * slot + (slot - barW) / 2, y: plotH - h, width: barW, height: h)
                ctx.fill(Path(roundedRect: rect, cornerRadius: min(1, barW / 2)), with: .color(color))
            }

            if isToday {
                let elapsed = vm.now.timeIntervalSince(dayUsage.day.start) / 3600
                if elapsed >= 0 && elapsed < 24 {
                    let x = (CGFloat(elapsed) * slot).rounded() + 0.5
                    ctx.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: plotH)), with: .color(Theme.now.opacity(0.7)))
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// Busy seconds in an hour and the color of whatever led it (or just the highlighted item's share).
    private func value(_ bucket: HourBucket) -> (Double, Color) {
        if let focus = app.focus {
            let secs = bucket.slices.filter { $0.matches(focus) }.reduce(0) { $0 + $1.seconds }
            return (secs, Theme.usage(focus))
        }
        var byApp: [String: Double] = [:]
        for s in bucket.slices { byApp[s.appName, default: 0] += s.seconds }
        guard let lead = byApp.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) else { return (0, .clear) }
        return (bucket.totalSeconds, Theme.usage(.app(lead.key)))
    }
}

// MARK: - Week total

/// The week's total at the end of each calendar row; clicking it opens that week.
private struct WeekTotalButton: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel
    let days: [HourlyDayUsage]

    @State private var hovered = false

    private var seconds: Double {
        if let focus = app.focus { return days.reduce(0) { $0 + vm.seconds(of: focus, in: $1) } }
        return days.reduce(0) { $0 + $1.totalSeconds }
    }

    private var isFuture: Bool { (days.first?.day.start ?? .distantFuture) > vm.now }

    var body: some View {
        Button {
            if let first = days.first { app.showWeek(containing: first.day.start) }
        } label: {
            VStack(alignment: .trailing, spacing: 3) {
                Text(isFuture ? "" : (seconds > 0 ? DurationFormat.compact(seconds) : "–"))
                    .font(Theme.figures(11, weight: .medium))
                    .foregroundStyle(seconds > 0 ? Theme.ink3 : Theme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .opacity(hovered ? 1 : 0)
            }
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(hovered ? Theme.ink.opacity(0.04) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.12), value: hovered)
        .disabled(days.isEmpty || isFuture)
        .help(days.first.map { "Open the week of \(DateText.short($0.day.start)) (⌘1)" } ?? "")
    }
}

// MARK: - Scope picker

/// "Week | Month" segmented control in the window header.
struct ScopePicker: View {
    @EnvironmentObject var app: AppModel
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppModel.ReviewScope.allCases) { scope in
                let on = app.reviewScope == scope
                Button { app.setScope(scope) } label: {
                    Text(scope.rawValue)
                        .font(.system(size: 12, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? Theme.ink : Theme.muted)
                        .padding(.horizontal, 12)
                        .frame(height: 24)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Theme.segmentOn)
                                    .shadow(color: .black.opacity(0.08), radius: 1, y: 0.5)
                                    .matchedGeometryEffect(id: "scope", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(scope.rawValue) (⌘\(scope == .week ? 1 : 2))")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.segmentBg))
        .animation(.spring(response: 0.25, dampingFraction: 0.9), value: app.reviewScope)
    }
}
