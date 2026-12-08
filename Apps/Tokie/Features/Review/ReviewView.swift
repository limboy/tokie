import SwiftUI
import TokieCore

struct ReviewView: View {
    @EnvironmentObject var app: AppModel
    @StateObject private var vm = ReviewModel()

    private struct LoadKey: Hashable { var day: Date; var range: ReviewModel.RangeKind; var version: Int }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.border).frame(height: 1)
            HStack(spacing: 0) {
                timeline
                Rectangle().fill(Theme.border).frame(width: 1)
                InspectorView(vm: vm)
                    .frame(width: 320)
                    .background(Theme.panel)
            }
        }
        .onAppear { vm.attach(app) }
        .onChange(of: app.focus) { _, _ in vm.selection = nil }
        .task(id: LoadKey(day: app.reviewDay, range: vm.rangeKind, version: app.dataVersion)) {
            vm.attach(app)
            await vm.load()
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 16) {
            HStack(spacing: 4) {
                IconButton(systemName: "chevron.left", label: "Previous day") { shiftDay(-1) }
                Button("Today") { app.reviewDay = Calendar.current.startOfDay(for: Date()) }
                    .buttonStyle(SmallBorderedButtonStyle())
                IconButton(systemName: "chevron.right", label: "Next day") { shiftDay(1) }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(vm.range.map(DateText.range) ?? DateText.long(app.reviewDay))
                    .font(.system(size: 18, weight: .bold)).tracking(-0.2)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 8)
            if let key = app.focus { focusChip(key) }
            SegmentedPicker(options: ReviewModel.RangeKind.allCases, selection: $vm.rangeKind, label: { $0.rawValue })
            SegmentedPicker(options: ReviewModel.Zoom.allCases, selection: $vm.zoom, label: { $0.rawValue }, mono: true)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .padding(.top, 8)
    }

    private var subtitle: String {
        let tracked = "\(DurationFormat.compact(vm.trackedSeconds)) tracked"
        let n = vm.usage?.items.count ?? 0
        if n == 0 { return tracked }
        return tracked + " · \(n) " + (n == 1 ? "app or site" : "apps and sites")
    }

    /// "Showing only github.com · 1h 2m  ✕"
    private func focusChip(_ key: UsageKey) -> some View {
        HStack(spacing: 6) {
            UsageLabel(key: key, size: 12, weight: .semibold)
            Text(DurationFormat.compact(vm.stat(for: key)?.seconds ?? 0)).font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.ink3)
            Button { app.focus = nil } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
                    .frame(width: 16, height: 16).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show all activity")
        }
        .padding(.leading, 10).padding(.trailing, 6).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.accentBg))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.accentBorder))
    }

    private func shiftDay(_ n: Int) {
        let step = n * vm.rangeKind.days
        app.reviewDay = Calendar.current.date(byAdding: .day, value: step, to: app.reviewDay) ?? app.reviewDay
    }

    // MARK: Timeline

    private var timeline: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                trackHeader(width: g.size.width)
                Rectangle().fill(Theme.border).frame(height: 1)
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(vm.days, id: \.start) { day in
                            if vm.days.count > 1 {
                                Text(DateText.long(day.start))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Calendar.current.isDateInToday(day.start) ? Theme.accent : Theme.ink2)
                                    .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 4)
                            }
                            DayTimeline(vm: vm, day: day, width: g.size.width)
                        }
                    }
                }
            }
        }
        .frame(minWidth: 560)
    }

    private func trackHeader(width: CGFloat) -> some View {
        let cols = DayTimeline.columns(width: width)
        return HStack(spacing: 0) {
            Color.clear.frame(width: DayTimeline.gutter)
            SectionLabel("Calendar").padding(.horizontal, 8).frame(width: cols.calendar, alignment: .leading)
            SectionLabel("Mac activity").padding(.horizontal, 8).frame(width: cols.activity, alignment: .leading)
        }
        .frame(height: 36)
    }
}
