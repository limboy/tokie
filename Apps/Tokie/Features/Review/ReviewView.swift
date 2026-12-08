import SwiftUI
import TokieCore

struct ReviewView: View {
    @EnvironmentObject var app: AppModel
    @StateObject private var vm = ReviewModel()

    private struct LoadKey: Hashable { var day: Date; var version: Int }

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
        .task(id: LoadKey(day: app.reviewDay, version: app.dataVersion)) {
            vm.attach(app)
            vm.load()
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 16) {
            HStack(spacing: 4) {
                IconButton(systemName: "chevron.left", label: "Previous week") { shiftWeek(-1) }
                Button("This week") { app.reviewDay = Calendar.current.startOfDay(for: Date()) }
                    .buttonStyle(SmallBorderedButtonStyle())
                IconButton(systemName: "chevron.right", label: "Next week") { shiftWeek(1) }
            }
            Text(vm.range.map(DateText.range) ?? DateText.long(app.reviewDay))
                .font(.system(size: 18, weight: .bold)).tracking(-0.2)
                .allowsHitTesting(false)
            Spacer(minLength: 8)
            if let key = app.focus { focusChip(key) }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(WindowDragArea())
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

    private func shiftWeek(_ n: Int) {
        app.reviewDay = Calendar.current.date(byAdding: .day, value: n * 7, to: app.reviewDay) ?? app.reviewDay
    }

    // MARK: Week Charts

    private var timeline: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(vm.hourlyDays) { dayUsage in
                    DayHourlyChart(vm: vm, dayUsage: dayUsage)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color.clear.contentShape(Rectangle()).onTapGesture { vm.selection = nil })
        .frame(minWidth: 560)
    }
}
