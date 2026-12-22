import AppKit
import SwiftUI
import TokieCore

/// The standard macOS settings window: icon tabs in the toolbar, grouped forms in each pane.
struct SettingsView: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        TabView(selection: $app.settingsTab) {
            pane(.permissions) { PermissionsTab() }
            pane(.tracking) { TrackingTab() }
            pane(.privacy) { PrivacyTab() }
            pane(.reports) { ReportsView() }
            pane(.cli) { CLITab() }
            pane(.updates) { UpdatesTab(updater: app.updater) }
        }
    }

    private func pane<Content: View>(_ tab: AppModel.SettingsTab, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .tabItem { Label(tab.rawValue, systemImage: tab.systemImage) }
            .tag(tab)
    }
}

/// Fixed-width grouped form sized to its content, shared by every settings pane.
struct SettingsForm<Content: View>: View {
    /// For panes whose content can outgrow the screen: a fixed height to scroll in, instead of sizing to fit.
    var scrollHeight: CGFloat?
    @ViewBuilder var content: Content

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .scrollDisabled(scrollHeight == nil)
            .frame(width: 620, height: scrollHeight)
            .fixedSize(horizontal: false, vertical: scrollHeight == nil)
    }
}

/// "● Granted" — a colored dot with a secondary label, as in System Settings.
private struct StatusLabel: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).foregroundStyle(.secondary)
        }
        .fixedSize()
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
        SettingsForm {
            if let s = status {
                Section {
                    permRow("Accessibility", required: true,
                            "Reads window titles and document paths, and Firefox/Ladybird address bars.",
                            s.accessibility, action: s.accessibility == .granted ? "Open Settings" : "Grant Access") {
                        if s.accessibility == .granted { openPane("Privacy_Accessibility") } else { request("request_accessibility") }
                    }
                    let pending = pendingBrowser(s)
                    permRow("Automation", required: true, "Reads the active tab’s address and title. Never prompts while tracking.",
                            automationState(s), action: pending.map { "Authorize \($0.name)" } ?? "Open Settings") {
                        if let b = pending { requestAutomation(b) } else { openPane("Privacy_Automation") }
                    }
                    permRow("Screen Recording", required: false, "Optional fallback for apps that hide window titles, such as Premiere Pro.",
                            s.screenRecording, action: s.screenRecording == .granted ? "Open Settings" : "Enable") {
                        if s.screenRecording == .granted { openPane("Privacy_ScreenCapture") } else { request("request_screen_recording") }
                    }
                } header: {
                    Text("Permissions")
                } footer: {
                    if let hint { Text(hint).foregroundStyle(.secondary) }
                }

                if !s.automation.isEmpty {
                    Section {
                        ForEach(s.automation, id: \.bundleId) { b in browserRow(b) }
                    } header: {
                        Text("Browsers")
                    } footer: {
                        Text("Safari, Chrome and similar browsers need Automation; Firefox and Ladybird use Accessibility.")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if app.helper != nil {
                Section {
                    HStack {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Text("Checking permissions…").foregroundStyle(.secondary)
                        Spacer()
                    }
                }
            } else {
                Section {
                    LabeledContent {
                        Button("Start Helper") {
                            HelperManager.shared.launchDirectly()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { app.refreshHelper() }
                        }
                        .buttonStyle(.borderedProminent)
                    } label: {
                        Text("TokieHelper isn’t running")
                        Text("Start it to check permissions. \(HelperManager.shared.statusText).")
                    }
                }
            }
        }
        .task(id: app.helper != nil) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Picks up permission changes made in System Settings.
            guard app.helper != nil, !loading else { return }
            Task { await load() }
        }
    }

    private func permRow(_ name: String, required: Bool, _ why: String, _ st: PermissionState,
                         action: String, perform: @escaping () -> Void) -> some View {
        let urgent = st == .needsAttention || st == .denied || (st == .notDetermined && required)
        return LabeledContent {
            HStack(spacing: 10) {
                StatusLabel(text: label(st), color: color(st))
                if urgent {
                    Button(action, action: perform).buttonStyle(.borderedProminent)
                } else {
                    Button(action, action: perform)
                }
            }
        } label: {
            Text(name)
            Text(why)
        }
    }

    private func browserRow(_ b: PermissionStatus.Browser) -> some View {
        LabeledContent {
            HStack(spacing: 10) {
                StatusLabel(text: browserStateLabel(b), color: color(b.state))
                Button(browserAction(b)) { handleBrowser(b) }
                    .disabled(requesting)
                    .help(browserHelp(b))
            }
        } label: {
            Label {
                Text(b.name)
            } icon: {
                if let icon = Self.appIcon(b.bundleId) {
                    Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                } else {
                    Image(systemName: "globe")
                }
            }
        }
    }

    private static func appIcon(_ bundleId: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        status = try? await ControlSocketClient(timeout: 4).callAsync("permission_status", as: PermissionStatus.self)
        if let status { app.accessibility = status.accessibility }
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
                    hint = "Automation for \(b.name) is turned off. Turn it on in System Settings › Privacy & Security › Automation."
                    openPane("Privacy_Automation")
                case PermissionState.notDetermined.rawValue:
                    hint = "Open \(b.name) first, then click Authorize again."
                default:
                    break
                }
            } catch {
                hint = error.localizedDescription
            }
        }
    }

    private func handleBrowser(_ b: PermissionStatus.Browser) {
        if b.usesAccessibility {
            if b.state == .granted { openPane("Privacy_Accessibility") } else { request("request_accessibility") }
        } else if b.state == .granted || b.state == .denied {
            openPane("Privacy_Automation")
        } else {
            requestAutomation(b)
        }
    }

    private func browserStateLabel(_ b: PermissionStatus.Browser) -> String {
        switch b.state {
        case .granted: "Allowed"
        case .denied: "Turned off"
        case .needsAttention: "Needs permission"
        case .notDetermined, .optionalOff: "Not open"
        }
    }

    private func browserAction(_ b: PermissionStatus.Browser) -> String {
        if b.state == .granted || b.state == .denied { return "Open Settings" }
        return b.usesAccessibility ? "Grant Access" : "Authorize"
    }

    private func browserHelp(_ b: PermissionStatus.Browser) -> String {
        if b.usesAccessibility {
            return b.state == .granted ? "Open Accessibility settings" : "\(b.name) is read through Accessibility"
        }
        switch b.state {
        case .granted: return "Open Automation settings"
        case .denied: return "Open Automation settings to turn \(b.name) back on"
        case .needsAttention: return "Ask macOS for permission to read \(b.name) tabs"
        case .notDetermined, .optionalOff: return "Open \(b.name) and ask macOS for permission"
        }
    }

    private func pendingBrowser(_ s: PermissionStatus) -> PermissionStatus.Browser? {
        let ae = s.automation.filter { !$0.usesAccessibility }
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
        let ae = s.automation.filter { !$0.usesAccessibility }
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
        case .optionalOff: "Off"
        }
    }
}

// MARK: - Tracking

struct TrackingTab: View {
    @EnvironmentObject var app: AppModel
    @State private var s = TokieSettings()
    @State private var loaded = false
    @State private var confirmSample = false
    @State private var pendingRetention: Int?
    @State private var cleanUpResult: String?
    @StateObject private var launchAtLogin = LaunchAtLogin()

    var body: some View {
        SettingsForm {
            Section {
                Toggle(isOn: Binding(get: { launchAtLogin.isEnabled }, set: { launchAtLogin.setEnabled($0) })) {
                    Text("Open Tokie at login")
                    Text("Tracking starts at login either way; this also opens the Tokie window.")
                }
                if launchAtLogin.requiresApproval {
                    LabeledContent {
                        Button("Login Items…") { launchAtLogin.openLoginItemsSettings() }
                    } label: {
                        Text("Needs approval")
                        Text("Allow Tokie in System Settings › General › Login Items.")
                    }
                }
            } header: {
                Text("Startup")
            } footer: {
                if let error = launchAtLogin.error { Text(error).foregroundStyle(.secondary) }
            }

            Section {
                Picker(selection: Binding(
                    get: { [5, 15, 30].min(by: { abs($0 - s.idleThresholdMinutes) < abs($1 - s.idleThresholdMinutes) }) ?? 5 },
                    set: { s.idleThresholdMinutes = $0; save() }
                )) {
                    Text("5 minutes").tag(5)
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                } label: {
                    Text("Mark me idle after")
                    Text("Never during calls or while video keeps the display awake.")
                }
                Toggle(isOn: setting(\.detectCalls)) {
                    Text("Detect calls and meetings")
                    Text("While Zoom, Teams, FaceTime, Slack or a browser meeting is on, you aren’t marked idle.")
                }
            } header: {
                Text("Activity")
            }

            Section {
                Picker(selection: Binding(get: { s.retentionDays ?? 0 }, set: { setRetention($0) })) {
                    Text("Forever").tag(0)
                    Text("1 year").tag(365)
                    Text("90 days").tag(90)
                    Text("30 days").tag(30)
                } label: {
                    Text("Keep activity")
                    Text("Older activity is deleted, along with titles and addresses only it used.")
                }
                LabeledContent {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([TokiePaths.databaseURL]) }
                } label: {
                    Text("Database")
                    Text(TokiePaths.databaseURL.path(percentEncoded: false))
                        .textSelection(.enabled)
                        .truncationMode(.middle)
                }
                LabeledContent {
                    HStack {
                        Button("Clean Up Now", action: cleanUp)
                        Button("Load Sample Week…") { confirmSample = true }
                    }
                } label: {
                    Text("Maintenance")
                    Text("Remove unused titles from disk, or add a sample week to explore Tokie.")
                }
            } header: {
                Text("Data")
            } footer: {
                if let cleanUpResult { Text(cleanUpResult).foregroundStyle(.secondary) }
            }
        }
        .toggleStyle(.switch)
        .onAppear {
            if !loaded { s = app.settings; loaded = true }
            launchAtLogin.refresh()
        }
        // The Privacy pane edits the same settings; never save a stale copy over them.
        .onChange(of: app.settings) { _, new in s = new }
        .confirmationDialog(
            "Delete activity older than \(pendingRetention == 365 ? "1 year" : "\(pendingRetention ?? 0) days")?",
            isPresented: Binding(get: { pendingRetention != nil }, set: { if !$0 { pendingRetention = nil } }),
            presenting: pendingRetention
        ) { days in
            Button("Delete Older Activity", role: .destructive) { s.retentionDays = days; save() }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Tokie deletes it within a few hours and keeps doing so as activity ages. It can’t be recovered; export it first in Reports if you may need it.")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Picks up changes made in System Settings › Login Items.
            launchAtLogin.refresh()
        }
        .confirmationDialog("Load the sample week?", isPresented: $confirmSample) {
            Button("Load Sample Data") {
                app.write { try SampleData.seedDemoWeek($0) }
                app.showCurrentPeriod()
            }
        } message: {
            Text("Adds a full workday of activity for today and lighter activity for the previous six days. Your own data is kept.")
        }
    }

    private func setting(_ keyPath: WritableKeyPath<TokieSettings, Bool>) -> Binding<Bool> {
        Binding(get: { s[keyPath: keyPath] }, set: { s[keyPath: keyPath] = $0; save() })
    }

    private func save() { app.saveSettings(s) }

    /// Keeping more is applied right away; keeping less deletes data, so it asks first.
    private func setRetention(_ days: Int) {
        if days != 0, days < s.retentionDays ?? .max {
            pendingRetention = days
        } else {
            s.retentionDays = days == 0 ? nil : days
            save()
        }
    }

    private func cleanUp() {
        Task {
            do {
                let removed = try await ControlSocketClient(timeout: 30).callAsync("dictionary_gc", as: [String: String].self)
                let count = ["titles", "paths"].compactMap { removed[$0].flatMap(Int.init) }.reduce(0, +)
                cleanUpResult = count == 0 ? "Nothing to clean up." : "Removed \(count) unused \(count == 1 ? "title or address" : "titles and addresses")."
            } catch {
                cleanUpResult = error.localizedDescription
            }
        }
    }
}

// MARK: - CLI

struct CLITab: View {
    @State private var linkTarget: String?
    @State private var message: String?

    private var linkURL: URL { URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".local/bin/tokie") }
    private var bundledCLI: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/tokie") }

    var body: some View {
        SettingsForm {
            Section {
                LabeledContent {
                    HStack(spacing: 10) {
                        StatusLabel(text: linkTarget == nil ? "Not installed" : "Installed",
                                    color: linkTarget == nil ? Theme.gray : Theme.green)
                        Button(linkTarget == nil ? "Install" : "Reinstall", action: install)
                    }
                } label: {
                    Text("tokie")
                    Text(linkTarget == nil
                         ? "Links ~/.local/bin/tokie to the copy inside Tokie.app, so it updates with the app."
                         : "~/.local/bin/tokie → \(linkTarget ?? "")")
                        .truncationMode(.middle)
                }
            } header: {
                Text("Command-Line Tool")
            } footer: {
                if let message { Text(message).foregroundStyle(.secondary) }
            }

            Section {
                CodeBlock(text: "$ tokie status\n$ tokie summary --today\n$ tokie export --format md --week",
                          copyable: true, scrolls: false)
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            } header: {
                Text("Examples")
            }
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
                ? "Installed." : "Installed. Add ~/.local/bin to your PATH to run it from any terminal."
        } catch {
            message = error.localizedDescription
        }
        refresh()
    }
}

// MARK: - Updates

struct UpdatesTab: View {
    @ObservedObject var updater: UpdateController

    var body: some View {
        SettingsForm {
            Section {
                LabeledContent {
                    if updater.availableVersion != nil {
                        Button("Check for Updates…") { updater.checkForUpdates() }
                            .buttonStyle(.borderedProminent)
                            .disabled(!updater.canCheckForUpdates)
                    } else {
                        Button("Check for Updates…") { updater.checkForUpdates() }
                            .disabled(!updater.canCheckForUpdates)
                    }
                } label: {
                    Text("Tokie \(updater.currentVersionDescription)")
                    Text(statusSubtitle)
                }

                Toggle(isOn: $updater.automaticallyChecksForUpdates) {
                    Text("Automatically check for updates")
                    Text("Checks once a day in the background.")
                }

                Toggle(isOn: $updater.automaticallyDownloadsUpdates) {
                    Text("Automatically download updates")
                    Text("Downloads updates in the background and installs them on quit.")
                }
                .disabled(!updater.automaticallyChecksForUpdates)
            } header: {
                Text("Software Update")
            }
        }
        .toggleStyle(.switch)
    }

    private var statusSubtitle: String {
        if let available = updater.availableVersion {
            return "Version \(available) is available."
        }
        if let lastCheck = updater.lastUpdateCheckDate {
            return "Last checked \(lastCheck.formatted(date: .abbreviated, time: .shortened))."
        }
        return "Never checked for updates."
    }
}
