import AppKit
import SwiftUI
import TokieCore

struct SettingsView: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings").font(.system(size: 22, weight: .bold)).tracking(-0.3)
                .padding(.horizontal, 28).padding(.top, 30).padding(.bottom, 14)
            HStack(spacing: 22) {
                ForEach(AppModel.SettingsTab.allCases) { t in
                    let on = app.settingsTab == t
                    Button { app.settingsTab = t } label: {
                        Text(t.rawValue).font(.system(size: 13, weight: on ? .semibold : .medium))
                            .foregroundStyle(on ? Theme.ink : Theme.muted)
                            .padding(.vertical, 10)
                            .overlay(alignment: .bottom) { Rectangle().fill(on ? Theme.ink : .clear).frame(height: 2) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 28)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
            ScrollView {
                Group {
                    switch app.settingsTab {
                    case .permissions: PermissionsTab()
                    case .tracking: TrackingTab()
                    case .cli: CLITab()
                    }
                }
                .frame(maxWidth: 980, alignment: .leading)
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: - Permissions

struct PermissionsTab: View {
    @EnvironmentObject var app: AppModel
    @State private var status: PermissionStatus?
    @State private var loading = false
    @State private var requesting = false
    @State private var hint: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Circle().fill(app.helper == nil ? Theme.red : Theme.green).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.helper == nil ? "TokieHelper isn’t running" : "TokieHelper is running").font(.system(size: 13, weight: .semibold))
                    Text(app.helper == nil
                         ? "Start it to record activity and to check permissions. \(HelperManager.shared.statusText)."
                         : "Accessibility is listed under TokieHelper; Automation and Calendar may appear under Tokie or TokieHelper in System Settings.")
                        .font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                Spacer()
                if app.helper == nil {
                    Button("Start helper") {
                        HelperManager.shared.launchDirectly()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { app.refreshHelper(); Task { await load() } }
                    }
                    .buttonStyle(SmallBorderedButtonStyle())
                }
                Button { hint = nil; Task { await load() } } label: {
                    HStack(spacing: 6) { if loading { ProgressView().controlSize(.mini) }; Text("Re-check") }
                }
                .buttonStyle(SmallBorderedButtonStyle())
            }
            .sectionCard()

            if let s = status {
                VStack(spacing: 0) {
                    permRow("Accessibility", "Required", "Reads window titles and document paths, and the Firefox address bar.",
                            s.accessibility, action: s.accessibility == .granted ? "Open System Settings" : "Grant access") {
                        if s.accessibility == .granted { openPane("Privacy_Accessibility") } else { request("request_accessibility") }
                    }
                    divider
                    let pending = pendingBrowser(s)
                    permRow("Automation", "Per browser", "Reads the active tab URL and title. Never prompts while tracking.",
                            automationState(s), action: pending.map { "Authorize \($0.name)" } ?? "Open System Settings") {
                        if let b = pending { requestAutomation(b) } else { openPane("Privacy_Automation") }
                    }
                    if !s.automation.isEmpty {
                        FlowRow(spacing: 8) {
                            ForEach(s.automation, id: \.bundleId) { b in
                                Button { handleBrowserPill(b) } label: {
                                    HStack(spacing: 6) {
                                        Circle().fill(color(b.state)).frame(width: 7, height: 7)
                                        Text("\(b.name) · \(browserPillLabel(b))")
                                            .font(.system(size: 11))
                                    }
                                    .padding(.horizontal, 10).frame(height: 24)
                                    .background(Capsule().fill(Theme.panel))
                                    .overlay(Capsule().stroke(Theme.border))
                                    .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .disabled(requesting)
                                .help(browserPillHelp(b))
                            }
                        }
                        .padding(.leading, 150).padding(.bottom, 12).padding(.horizontal, 16)
                    }
                    divider
                    permRow("Calendar", "Recommended", "Shows meetings on the timeline.", s.calendar,
                            action: s.calendar == .granted ? "Open System Settings" : "Allow") {
                        if s.calendar == .notDetermined { requestCalendar() } else { openPane("Privacy_Calendars") }
                    }
                    divider
                    permRow("Screen Recording", "Optional", "Fallback for apps that hide window titles, such as Premiere Pro.",
                            s.screenRecording, action: s.screenRecording == .granted ? "Open System Settings" : "Enable") {
                        if s.screenRecording == .granted { openPane("Privacy_ScreenCapture") } else { request("request_screen_recording") }
                    }
                    divider
                    permRow("Full Disk Access", "Optional", "Imports iPhone and iPad Screen Time (coming in a later release).",
                            s.fullDiskAccess, action: "Open System Settings") { openPane("Privacy_AllFiles") }
                }
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.canvas))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
                if let hint {
                    Text(hint)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, 4)
                }
            } else if app.helper != nil {
                ProgressView().frame(maxWidth: .infinity).padding(30)
            }
        }
        .task(id: app.helper != nil) { await load() }
    }

    private var divider: some View { Rectangle().fill(Theme.border).frame(height: 1) }

    private func load() async {
        loading = true
        defer { loading = false }
        status = try? await ControlSocketClient(timeout: 4).callAsync("permission_status", as: PermissionStatus.self)
    }

    private func request(_ cmd: String, _ args: [String: String] = [:]) {
        Task {
            _ = try? await ControlSocketClient(timeout: 60).callAsync(cmd, args, as: Empty.self)
            try? await Task.sleep(for: .seconds(1))
            await load()
        }
    }

    private func requestAutomation(_ b: PermissionStatus.Browser) {
        Task {
            requesting = true
            hint = nil
            defer { requesting = false }
            do {
                let res = try await ControlSocketClient(timeout: 60).callAsync(
                    "request_automation", ["bundle_id": b.bundleId], as: [String: String].self)
                await load()
                switch res["state"] {
                case PermissionState.denied.rawValue:
                    hint = "Automation for \(b.name) is denied. Enable it in System Settings › Privacy & Security › Automation."
                    openPane("Privacy_Automation")
                case PermissionState.notDetermined.rawValue:
                    hint = "Open \(b.name) first, then click Authorize \(b.name) again."
                default:
                    break
                }
            } catch {
                hint = error.localizedDescription
            }
        }
    }

    private func requestCalendar() {
        Task {
            requesting = true
            hint = nil
            defer { requesting = false }
            do {
                let res = try await ControlSocketClient(timeout: 60).callAsync("request_calendar", [:], as: [String: String].self)
                await load()
                if res["granted"] != "1" && status?.calendar == .notDetermined {
                    hint = "macOS didn’t show the Calendar prompt. Enable Tokie in System Settings › Privacy & Security › Calendars."
                    openPane("Privacy_Calendars")
                }
            } catch {
                hint = error.localizedDescription
            }
        }
    }

    private func handleBrowserPill(_ b: PermissionStatus.Browser) {
        if b.bundleId == "org.mozilla.firefox" {
            if b.state == .granted { openPane("Privacy_Accessibility") } else { request("request_accessibility") }
        } else if b.state == .granted || b.state == .denied {
            openPane("Privacy_Automation")
        } else {
            requestAutomation(b)
        }
    }

    private func browserPillLabel(_ b: PermissionStatus.Browser) -> String {
        switch b.state {
        case .granted: "allowed"
        case .denied: "denied"
        case .needsAttention: "allow"
        case .notDetermined, .optionalOff: "not open"
        }
    }

    private func browserPillHelp(_ b: PermissionStatus.Browser) -> String {
        if b.bundleId == "org.mozilla.firefox" {
            return b.state == .granted ? "Open Accessibility settings" : "Firefox uses Accessibility"
        }
        switch b.state {
        case .granted: return "Open Automation settings"
        case .denied: return "Open Automation settings to re-enable \(b.name)"
        case .needsAttention: return "Ask macOS for permission to read \(b.name) tabs"
        case .notDetermined, .optionalOff: return "Open \(b.name) and ask macOS for permission"
        }
    }

    private func pendingBrowser(_ s: PermissionStatus) -> PermissionStatus.Browser? {
        let ae = s.automation.filter { $0.bundleId != "org.mozilla.firefox" }
        if let running = ae.first(where: { $0.state == .needsAttention }) { return running }
        if automationState(s) == .notDetermined { return ae.first { $0.state != .granted } }
        return nil
    }

    private func openPane(_ anchor: String) {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
        NSWorkspace.shared.open(url)
    }

    private func automationState(_ s: PermissionStatus) -> PermissionState {
        if s.automation.isEmpty { return .notDetermined }
        let ae = s.automation.filter { $0.bundleId != "org.mozilla.firefox" }
        if ae.contains(where: { $0.state == .denied }) { return .denied }
        if ae.contains(where: { $0.state == .needsAttention }) { return .needsAttention }
        if ae.contains(where: { $0.state == .granted }) || s.automation.allSatisfy({ $0.state == .granted }) { return .granted }
        return .notDetermined
    }

    private func color(_ st: PermissionState) -> Color {
        switch st {
        case .granted: Theme.green
        case .needsAttention, .notDetermined: Theme.amber
        case .denied: Theme.red
        case .optionalOff: Theme.gray
        }
    }

    private func label(_ st: PermissionState) -> String {
        switch st {
        case .granted: "Granted"
        case .needsAttention: "Needs attention"
        case .notDetermined: "Not set up"
        case .denied: "Not granted"
        case .optionalOff: "Optional · off"
        }
    }

    private func permRow(_ name: String, _ need: String, _ why: String, _ st: PermissionState,
                         action: String, perform: @escaping () -> Void) -> some View {
        let primary = st == .needsAttention || st == .denied || (st == .notDetermined && need != "Optional")
        return HStack(spacing: 14) {
            HStack(spacing: 6) {
                Circle().fill(color(st)).frame(width: 8, height: 8)
                Text(label(st)).font(.system(size: 11, weight: .semibold))
            }
            .frame(width: 136, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                (Text(name).fontWeight(.semibold) + Text(" · \(need)").foregroundColor(Theme.muted)).font(.system(size: 13))
                Text(why).font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            Spacer()
            if primary {
                Button(action, action: perform).buttonStyle(PrimaryButtonStyle(height: 30))
            } else {
                Button(action, action: perform).buttonStyle(SecondaryButtonStyle(height: 30))
            }
        }
        .padding(16)
    }
}

// MARK: - Tracking

struct TrackingTab: View {
    @EnvironmentObject var app: AppModel
    @State private var s = TokieSettings()
    @State private var loaded = false
    @State private var confirmSample = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Idle threshold · \(s.idleThresholdMinutes) min").font(.system(size: 13, weight: .semibold))
                            Text("Never fires during calls or while video keeps the display awake.")
                                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                    }
                    Slider(value: Binding(get: { Double(s.idleThresholdMinutes) }, set: { s.idleThresholdMinutes = Int($0) }),
                           in: 1...30, step: 1) { editing in if !editing { save() } }
                        .frame(maxWidth: 420)
                }
                .padding(16)
                row("Detect calls and meetings", "While Zoom, Teams, FaceTime, Slack or a browser meeting is on, you aren’t marked idle.",
                    $s.detectCalls)
                row("Treat unconfirmed browser windows as private", "Fail-closed: if Tokie cannot confirm a window is normal, it records only “Private”.",
                    $s.failClosedPrivateWindows)
                row("Read Firefox address bar", "Uses Accessibility and may slow Firefox slightly. Off by default.", $s.readFirefoxAddressBar)
                row("Import iPhone and iPad Screen Time", "Needs Full Disk Access and Screen Time sharing across devices. Coming in a later release.",
                    $s.importScreenTime, disabled: true)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keep raw app activity").font(.system(size: 13, weight: .semibold))
                        Text("Older activity is deleted, and titles and URLs only it used are removed from disk.")
                            .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Picker("", selection: Binding(get: { s.retentionDays ?? 0 }, set: { s.retentionDays = $0 == 0 ? nil : $0; save() })) {
                        Text("Forever").tag(0)
                        Text("1 year").tag(365)
                        Text("90 days").tag(90)
                        Text("30 days").tag(30)
                    }
                    .labelsHidden().fixedSize()
                }
                .padding(16)
                .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
            }
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.canvas))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
            .onAppear { if !loaded { s = app.settings; loaded = true } }

            VStack(alignment: .leading, spacing: 10) {
                Text("Data").font(.system(size: 14, weight: .bold))
                Text("Database: \(TokiePaths.databaseURL.path)").font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.muted)
                    .textSelection(.enabled)
                HStack(spacing: 8) {
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([TokiePaths.databaseURL]) }
                        .buttonStyle(SmallBorderedButtonStyle())
                    Button("Clean up unused titles now") { app.helperCall("dictionary_gc") }
                        .buttonStyle(SmallBorderedButtonStyle())
                    Button("Load sample week…") { confirmSample = true }
                        .buttonStyle(SmallBorderedButtonStyle())
                }
            }
            .sectionCard()
            .confirmationDialog("Load the sample week?", isPresented: $confirmSample) {
                Button("Load sample data") {
                    app.write { try SampleData.seedDemoWeek($0) }
                    app.reviewDay = Calendar.current.startOfDay(for: Date())
                }
            } message: {
                Text("Adds a full workday of activity for today and lighter activity for the previous six days. Your own data is kept.")
            }
        }
    }

    private func row(_ title: String, _ desc: String, _ binding: Binding<Bool>, disabled: Bool = false) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(desc).font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            Spacer()
            PillSwitch(isOn: Binding(get: { binding.wrappedValue }, set: { binding.wrappedValue = $0; save() }), disabled: disabled)
        }
        .padding(16)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
        .opacity(disabled ? 0.7 : 1)
    }

    private func save() { app.saveSettings(s) }
}

// MARK: - CLI & MCP

struct CLITab: View {
    @State private var linkTarget: String?
    @State private var message: String?

    private var linkURL: URL { URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".local/bin/tokie") }
    private var bundledCLI: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/tokie") }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Command-line tool").font(.system(size: 14, weight: .bold))
                if let linkTarget {
                    (Text("Installed at ") + Text("~/.local/bin/tokie").font(.system(size: 12, design: .monospaced)))
                        .font(.system(size: 12))
                    Text("→ \(linkTarget)").font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.muted)
                        .lineLimit(2).truncationMode(.middle)
                } else {
                    Text("Not installed. The link points at the copy inside Tokie.app, so it updates with the app.")
                        .font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                CodeBlock(text: "$ tokie status\n$ tokie summary --today\n$ tokie export --format md --week")
                    .frame(height: 110)
                HStack {
                    Button(linkTarget == nil ? "Install CLI link" : "Reinstall CLI link", action: install)
                        .buttonStyle(SecondaryButtonStyle(height: 30))
                    if let message { Text(message).font(.system(size: 11)).foregroundStyle(Theme.muted) }
                }
            }
            .sectionCard(padding: 18)
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 12) {
                Text("Local MCP server").font(.system(size: 14, weight: .bold))
                Text("Add Tokie to Claude Code, Claude Desktop, Cursor or Codex. Runs over stdio; nothing goes through a cloud relay.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                CodeBlock(text: "claude mcp add tokie -- \(linkTarget == nil ? bundledCLI.path : "tokie") mcp", copyable: true)
                    .frame(height: 60)
                Text("Read-only tools: current status, the day’s timeline, and time by app and website for any date range.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("HTTP mode on 127.0.0.1:24680").font(.system(size: 13, weight: .semibold))
                        Text("Bearer-token HTTP transport arrives in a later release.").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    PillSwitch(isOn: .constant(false), disabled: true)
                }
                .padding(.top, 6)
            }
            .sectionCard(padding: 18)
            .frame(maxWidth: .infinity)
        }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        linkTarget = try? FileManager.default.destinationOfSymbolicLink(atPath: linkURL.path)
    }

    private func install() {
        do {
            try FileManager.default.createDirectory(at: linkURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: linkURL)
            try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: bundledCLI)
            message = (ProcessInfo.processInfo.environment["PATH"] ?? "").contains("/.local/bin")
                ? "Linked." : "Linked. Add ~/.local/bin to your PATH."
        } catch {
            message = error.localizedDescription
        }
        refresh()
    }
}
