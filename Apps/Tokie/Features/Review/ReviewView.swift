import SwiftUI
import TokieCore

struct ReviewView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.openSettings) private var openSettings
    @StateObject private var vm = ReviewModel()

    private struct LoadKey: Hashable { var day: Date; var scope: AppModel.ReviewScope; var version: Int }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.border).frame(height: 1)
            HStack(spacing: 0) {
                Group {
                    switch vm.scope {
                    case .week: timeline
                    case .month: MonthCalendar(vm: vm)
                    }
                }
                .id(vm.scope)
                .transition(.opacity)
                Rectangle().fill(Theme.border).frame(width: 1)
                InspectorView(vm: vm)
                    .frame(width: 320)
                    .background(Theme.panel)
            }
        }
        // Esc steps back out: first the selected day or hour, then the highlighted app.
        .onEscapeKey {
            if vm.selection != nil { vm.selection = nil; return true }
            if app.focus != nil { app.focus = nil; return true }
            return false
        }
        .onAppear { vm.attach(app) }
        .onChange(of: app.focus) { _, _ in vm.selection = nil }
        // Switching to Week while a day is picked opens the week around that day.
        .onChange(of: app.reviewScope) { _, scope in
            if scope == .week, case .day(let d) = vm.selection { app.reviewDay = d }
        }
        .task(id: LoadKey(day: app.reviewDay, scope: app.reviewScope, version: app.dataVersion)) {
            vm.attach(app)
            withAnimation(.easeOut(duration: 0.15)) { vm.load() }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            let noun = app.reviewScope.noun
            HStack(spacing: 4) {
                IconButton(systemName: "chevron.left", label: "Previous \(noun)", help: "Previous \(noun) (⌘[)") { app.shiftPeriod(-1) }
                Button("This \(noun)") { app.showCurrentPeriod() }
                    .buttonStyle(SmallBorderedButtonStyle())
                    .disabled(app.isShowingCurrentPeriod)
                    .help("Jump to this \(noun) (⌘T)")
                IconButton(systemName: "chevron.right", label: "Next \(noun)", help: "Next \(noun) (⌘])") { app.shiftPeriod(1) }
                    .disabled(app.isShowingCurrentPeriod)
            }
            Text(title)
                .font(.system(size: 18, weight: .bold)).tracking(-0.2)
                .lineLimit(1)
                .allowsHitTesting(false)
            Spacer(minLength: 8)
            if let key = app.focus { focusChip(key) }
            ScopePicker()
            TrackingStatusPill()
            IconButton(systemName: "gearshape", label: "Settings", help: "Settings (⌘,)") { openSettings() }
        }
        .padding(.leading, 94)
        .padding(.trailing, 12)
        .padding(.vertical, 12)
        .animation(.easeOut(duration: 0.15), value: app.focus)
        .background(WindowDragArea())
    }

    /// "Showing only github.com · 1h 2m  ✕"
    private func focusChip(_ key: UsageKey) -> some View {
        HStack(spacing: 6) {
            UsageLabel(key: key, size: 12, weight: .semibold)
            Text(DurationFormat.compact(vm.stat(for: key)?.seconds ?? 0)).font(Theme.figures(12))
                .foregroundStyle(Theme.ink3)
            Button { app.focus = nil } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.muted)
                    .frame(width: 16, height: 16).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show all activity (Esc)")
            .accessibilityLabel("Show all activity")
        }
        .padding(.leading, 10).padding(.trailing, 6).frame(height: 30)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.accentBg))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.accentBorder))
    }

    private var title: String {
        guard let range = vm.range else { return DateText.long(app.reviewDay) }
        return vm.scope == .month ? DateText.monthYear(range.start) : DateText.range(range)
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
            if !app.helperChecked {
                EmptyView()
            } else if let h = app.helper {
                if h.paused {
                    Button("Resume") { app.helperCall("resume") }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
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
        .help(app.helper.map(detail) ?? "TokieHelper isn’t running")
    }

    private var dotColor: Color {
        guard app.helperChecked else { return Theme.gray }
        guard let h = app.helper else { return Theme.red }
        return h.paused ? Theme.amber : Theme.green
    }

    private var title: String {
        guard app.helperChecked else { return "Connecting…" }
        guard let h = app.helper else { return "Not tracking" }
        if h.paused { return h.pausedUntil.map { "Paused until \(DateText.time(Date(unix: $0)))" } ?? "Paused" }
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
