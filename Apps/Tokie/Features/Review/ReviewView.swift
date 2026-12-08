import SwiftUI
import TokieCore

struct ReviewView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.openWindow) private var openWindow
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
        HStack(spacing: 12) {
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
            TrackingStatusPill()
            IconButton(systemName: "gearshape", label: "Settings") { openWindow(id: "settings") }
                .help("Settings (⌘,)")
        }
        .padding(.leading, 94)
        .padding(.trailing, 20)
        .padding(.vertical, 12)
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

private struct TrackingStatusPill: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(dotColor).frame(width: 7, height: 7)
            Text(title).font(.system(size: 12, weight: .medium))
            if let h = app.helper {
                if h.paused {
                    Button("Resume") { app.helperCall("resume") }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                } else {
                    Text(detail(h))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                }
            } else {
                Button("Start") {
                    HelperManager.shared.ensureRunning()
                    HelperManager.shared.launchDirectly()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { app.refreshHelper() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.accent)
                if HelperManager.shared.requiresApproval {
                    Button("Login Items…") { HelperManager.shared.openLoginItemsSettings() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.muted)
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.border))
    }

    private var dotColor: Color {
        guard let h = app.helper else { return Theme.red }
        return h.paused ? Theme.amber : Theme.green
    }

    private var title: String {
        guard let h = app.helper else { return "Not tracking" }
        if h.paused { return h.pausedUntil.map { "Paused until \(TimeFormat.clock(Date(unix: $0)))" } ?? "Paused" }
        return h.idle ? "Idle" : "Tracking"
    }

    private func detail(_ h: HelperStatus) -> String {
        var parts = [String(format: "%.1f%% CPU", h.cpuPercent)]
        if let w = h.lastWriteAt {
            let ago = max(0, Int(Date().unix - w))
            parts.append(ago < 90 ? "last write \(ago)s ago" : "last write \(ago / 60)m ago")
        }
        return parts.joined(separator: " · ")
    }
}
