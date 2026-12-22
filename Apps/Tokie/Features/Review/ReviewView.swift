import SwiftUI
import TokieCore

struct ReviewView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.openSettings) private var openSettings
    @StateObject private var vm = ReviewModel()
    @State private var pickingDate = false
    @AppStorage("hidesAccessibilityNotice") private var hidesAccessibilityNotice = false

    private struct LoadKey: Hashable { var day: Date; var scope: AppModel.ReviewScope; var version: Int }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.border).frame(height: 1)
            if let state = app.accessibility, state != .granted, !hidesAccessibilityNotice {
                accessibilityNotice
            }
            GeometryReader { g in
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
                        .frame(width: g.size.width < 1040 ? 288 : 320)
                        .background(Theme.panel)
                }
            }
        }
        // Esc steps back out: first a search, then the selected day or hour, then the highlighted app.
        // Arrows move the selected day or hour.
        .onNavigationKey { key in
            guard key == .escape else { return vm.moveSelection(key) }
            if !vm.query.isEmpty { vm.query = ""; return true }
            if vm.selection != nil { vm.selection = nil; return true }
            if app.focus != nil { app.focus = nil; return true }
            return false
        }
        .onAppear { vm.attach(app) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Picks up permission changes made in System Settings.
            if app.helper != nil { app.refreshPermissions() }
        }
        .onChange(of: app.focus) { _, focus in
            vm.selection = nil
            if focus != nil { vm.query = "" }
        }
        .onChange(of: vm.selection) { _, selection in
            guard selection != nil else { return }
            vm.query = ""
            // Take the keyboard back from the search field, so the arrow keys work on what was just picked.
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
        .confirmationDialog(
            "Stop recording \(app.pendingExclusion?.label ?? "")?",
            isPresented: Binding(get: { app.pendingExclusion != nil }, set: { if !$0 { app.pendingExclusion = nil } }),
            presenting: app.pendingExclusion
        ) { key in
            Button("Stop Recording") { app.exclude(key, deleteHistory: false) }
            Button("Stop and Delete Past Activity", role: .destructive) { app.exclude(key, deleteHistory: true) }
            Button("Cancel", role: .cancel) {}
        } message: { key in
            Text("Tokie will ignore this \(key.isSite ? "website" : "app") from now on. You can change that in Settings › Privacy. Deleted activity can’t be recovered.")
        }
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
                    .fixedSize()
                    .disabled(app.isShowingCurrentPeriod)
                    .help("Jump to this \(noun) (⌘T)")
                IconButton(systemName: "chevron.right", label: "Next \(noun)", help: "Next \(noun) (⌘])") { app.shiftPeriod(1) }
                    .disabled(app.isShowingCurrentPeriod)
            }
            Button { pickingDate = true } label: {
                HStack(spacing: 5) {
                    Text(title).font(.system(size: 18, weight: .bold)).tracking(-0.2).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .layoutPriority(1)
            .help("Go to a date")
            .accessibilityHint("Opens a calendar")
            .popover(isPresented: $pickingDate, arrowEdge: .bottom) {
                DatePicker("Go to date", selection: Binding(get: { app.reviewDay }, set: { app.showDay($0); pickingDate = false }),
                           in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .padding(12)
            }
            Spacer(minLength: 8)
            if let key = app.focus {
                // The time is in the inspector too, so it goes first when the header is tight.
                ViewThatFits(in: .horizontal) {
                    focusChip(key, showsTime: true).fixedSize()
                    focusChip(key, showsTime: false)
                }
            }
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

    private var accessibilityNotice: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.raised.fill").font(.system(size: 12)).foregroundStyle(Theme.amber)
            Text("Window titles and documents may be missing. Allow Accessibility so Tokie can read them.")
                .font(.system(size: 12)).foregroundStyle(Theme.ink2)
            Spacer(minLength: 8)
            Button("Set Up…") {
                app.settingsTab = .permissions
                openSettings()
            }
            .buttonStyle(SmallBorderedButtonStyle())
            IconButton(systemName: "xmark", label: "Hide this notice") { hidesAccessibilityNotice = true }
        }
        .padding(.leading, 24).padding(.trailing, 12).padding(.vertical, 8)
        .background(Theme.amber.opacity(0.10))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    /// "Showing only github.com · 1h 2m  ✕"
    private func focusChip(_ key: UsageKey, showsTime: Bool) -> some View {
        HStack(spacing: 6) {
            UsageLabel(key: key, bundleId: vm.bundleId(for: key), size: 12, weight: .semibold)
            if showsTime {
                Text(DurationFormat.compact(vm.stat(for: key)?.seconds ?? 0)).font(Theme.figures(12))
                    .foregroundStyle(Theme.ink3)
            }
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
        GeometryReader { g in
            let spacing: CGFloat = 4, inset: CGFloat = 10
            let rows = CGFloat(max(1, vm.hourlyDays.count))
            let rowH = (g.size.height - 2 * inset - (rows - 1) * spacing) / rows
            let plotH = min(110, max(56, (rowH - DayHourlyChart.chromeH).rounded(.down)))
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: spacing) {
                    ForEach(vm.hourlyDays) { dayUsage in
                        DayHourlyChart(vm: vm, dayUsage: dayUsage, plotH: plotH)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, inset)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color.clear.contentShape(Rectangle()).onTapGesture { vm.selection = nil })
        .frame(minWidth: 560)
    }
}

/// Tracking state with whatever can be done about it: pause while tracking, resume while paused, start otherwise.
private struct TrackingStatusPill: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        if let h = app.helper, !h.paused {
            Menu {
                Section("Pause Tracking") {
                    Button("For 15 Minutes") { pause(15) }
                    Button("For 1 Hour") { pause(60) }
                    Button("Until Tomorrow") { pause(DayRange.minutesLeftToday()) }
                    Button("Until Resumed") { pause(nil) }
                }
            } label: {
                pill
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(detail(h))
        } else {
            pill.help(app.helper.map(detail) ?? "TokieHelper isn’t running")
        }
    }

    private func pause(_ minutes: Double?) {
        app.helperCall("pause", minutes.map { ["minutes": String($0)] } ?? [:])
    }

    private var pill: some View {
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
                } else {
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.muted)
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
        .contentShape(Rectangle())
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
        var parts = h.currentApp.map { ["Recording \($0)"] } ?? []
        parts.append(String(format: "%.1f%% CPU", h.cpuPercent))
        if let w = h.lastWriteAt {
            let ago = max(0, Int(Date().unix - w))
            parts.append(ago < 90 ? "last write \(ago)s ago" : "last write \(ago / 60)m ago")
        }
        return parts.joined(separator: " · ")
    }
}
