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
                    case .ai: AITab()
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

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Circle().fill(app.helper == nil ? Theme.red : Theme.green).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.helper == nil ? "TokieHelper isn’t running" : "TokieHelper is running").font(.system(size: 13, weight: .semibold))
                    Text(app.helper == nil
                         ? "Start it to record activity and to check permissions. \(HelperManager.shared.statusText)."
                         : "Permissions belong to TokieHelper, so that is the name you will see in System Settings.")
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
                Button { Task { await load() } } label: {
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
                    let pending = s.automation.first { $0.state != .granted }
                    permRow("Automation", "Per browser", "Reads the active tab URL and title. Never prompts while tracking.",
                            automationState(s), action: pending.map { "Authorize \($0.name)" } ?? "Open System Settings") {
                        if let b = pending {
                            request("request_automation", ["bundle_id": b.bundleId])
                        } else { openPane("Privacy_Automation") }
                    }
                    if !s.automation.isEmpty {
                        FlowRow(spacing: 8) {
                            ForEach(s.automation, id: \.bundleId) { b in
                                HStack(spacing: 6) {
                                    Circle().fill(color(b.state)).frame(width: 7, height: 7)
                                    Text("\(b.name) · \(b.state == .granted ? "allowed" : b.state == .denied ? "denied" : "not yet allowed")")
                                        .font(.system(size: 11))
                                }
                                .padding(.horizontal, 10).frame(height: 24)
                                .background(Capsule().fill(Theme.panel))
                                .overlay(Capsule().stroke(Theme.border))
                            }
                        }
                        .padding(.leading, 150).padding(.bottom, 12).padding(.horizontal, 16)
                    }
                    divider
                    permRow("Notifications", "Required", "Post-call and idle prompts.", s.notifications,
                            action: s.notifications == .granted ? "Open System Settings" : "Allow") {
                        if s.notifications == .notDetermined { request("request_notifications") } else { openPane("Notifications") }
                    }
                    divider
                    permRow("Calendar", "Recommended", "Shows meetings on the timeline and names logged calls.", s.calendar,
                            action: s.calendar == .granted ? "Open System Settings" : "Allow") {
                        if s.calendar == .notDetermined { request("request_calendar") } else { openPane("Privacy_Calendars") }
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

    private func openPane(_ anchor: String) {
        let url = anchor == "Notifications"
            ? URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
            : URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
        NSWorkspace.shared.open(url)
    }

    private func automationState(_ s: PermissionStatus) -> PermissionState {
        if s.automation.isEmpty { return .notDetermined }
        if s.automation.allSatisfy({ $0.state == .granted }) { return .granted }
        return .needsAttention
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
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Idle threshold · \(s.idleThresholdMinutes) min").font(.system(size: 13, weight: .semibold))
                        Text("Never fires while a timer runs, during calls, or while video keeps the display awake.")
                            .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                }
                Slider(value: Binding(get: { Double(s.idleThresholdMinutes) }, set: { s.idleThresholdMinutes = Int($0) }),
                       in: 1...30, step: 1) { editing in if !editing { save() } }
                    .frame(maxWidth: 420)
            }
            .padding(16)
            row("Detect calls and meetings", "Zoom, Teams, FaceTime, Slack and browser meetings. Calls under 60 seconds are ignored.",
                $s.detectCalls)
            row("Treat unconfirmed browser windows as private", "Fail-closed: if Tokie cannot confirm a window is normal, it records only “Private”.",
                $s.failClosedPrivateWindows)
            row("Read Firefox address bar", "Uses Accessibility and may slow Firefox slightly. Off by default.", $s.readFirefoxAddressBar)
            row("Count uncategorized time as neutral", "Off: uncategorized time is left out of the productivity score. On: it counts as 0.5.",
                $s.countUncategorizedAsNeutral)
            row("Import iPhone and iPad Screen Time", "Needs Full Disk Access and Screen Time sharing across devices. Coming in a later release.",
                $s.importScreenTime, disabled: true)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep raw app activity").font(.system(size: 13, weight: .semibold))
                    Text("Time entries are never deleted. Expired titles and URLs are removed from disk.")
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
        .padding(.top, 16)
        .confirmationDialog("Load the sample week?", isPresented: $confirmSample) {
            Button("Load sample data") {
                app.write(.rulesChanged) { try SampleData.seedDemoWeek($0) }
                app.reviewDay = Calendar.current.startOfDay(for: Date())
            }
        } message: {
            Text("Adds sample projects, rules, a full workday of activity for today and lighter activity for the previous six days. Your own data is kept.")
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

// MARK: - AI

struct AITab: View {
    @EnvironmentObject var app: AppModel
    @State private var provider: AIProviderKind = .anthropic
    @State private var key = ""
    @State private var storedKey: String?
    @State private var model = ""
    @State private var endpoint = ""
    @State private var strict = false
    @State private var testResult: String?
    @State private var testing = false
    @State private var sampleBlock: (SuggestedBlock, [Activity])?

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 14) {
                Text("AI summaries · bring your own key").font(.system(size: 14, weight: .bold))
                SegmentedPicker(options: AIProviderKind.allCases, selection: $provider, label: { $0.label })
                if provider.needsKey {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("API key (stored in Keychain)").font(.system(size: 12)).foregroundStyle(Theme.muted)
                        SecureField(storedKey.map(KeychainStore.masked) ?? "Paste your API key", text: $key)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(saveKey)
                        HStack {
                            if !key.isEmpty { Button("Save key", action: saveKey).controlSize(.small) }
                            if storedKey != nil {
                                Button("Remove key") { KeychainStore.set(AIKeys.account(provider), nil); storedKey = nil }
                                    .controlSize(.small)
                            }
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("OpenAI-compatible endpoint").font(.system(size: 12)).foregroundStyle(Theme.muted)
                        TextField("http://127.0.0.1:11434/v1", text: $endpoint).textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .onSubmit(saveSettings)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Model").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    TextField(provider.defaultModel, text: $model).textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onSubmit(saveSettings)
                }
                Text(provider == .local ? "Fully offline. Nothing leaves this Mac." : "Cloud. Each summary sends about 1 KB of redacted text.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                Toggle("Strict mode: send only app names and domains, no window titles", isOn: $strict)
                    .toggleStyle(.checkbox).font(.system(size: 12))
                    .onChange(of: strict) { _, _ in saveSettings() }
                HStack(spacing: 10) {
                    Button { test() } label: {
                        HStack(spacing: 6) { if testing { ProgressView().controlSize(.mini) }; Text("Test connection") }
                    }
                    .buttonStyle(SecondaryButtonStyle(height: 30))
                    .disabled(testing)
                    if let testResult {
                        Text(testResult).font(.system(size: 12)).foregroundStyle(testResult.hasPrefix("Connected") ? Theme.green : Theme.red)
                            .lineLimit(3)
                    }
                }
            }
            .sectionCard(padding: 18)
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 12) {
                Text("What gets sent · redaction preview").font(.system(size: 14, weight: .bold))
                CodeBlock(text: redactedPreview).frame(minHeight: 220)
                Text("Query strings, fragments and your home folder are always stripped. Excluded and private activity never leaves this Mac.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .sectionCard(padding: 18)
            .frame(maxWidth: .infinity)
        }
        .onAppear(perform: loadState)
        .onChange(of: provider) { old, new in
            var s = app.settings
            s.aiProvider = new
            app.saveSettings(s)
            loadState()
        }
    }

    private func loadState() {
        let s = app.settings
        provider = s.aiProvider
        model = s.model(for: provider)
        endpoint = s.aiEndpoint
        strict = s.aiStrictMode
        storedKey = KeychainStore.get(AIKeys.account(provider))
        key = ""
        testResult = nil
        if sampleBlock == nil {
            let day = DayRange.days(endingOn: Date(), count: 7)
            let acts = (try? app.store.activities(from: day.start, to: day.end)) ?? []
            let entries = (try? app.store.entries(from: day.start, to: day.end)) ?? []
            if let b = BlockClusterer().cluster(activities: acts, entries: entries).last {
                sampleBlock = (b, acts.filter { $0.endAt > b.startAt && $0.startAt < b.endAt })
            }
        }
    }

    private func saveKey() {
        guard !key.isEmpty else { return }
        KeychainStore.set(AIKeys.account(provider), key.trimmingCharacters(in: .whitespacesAndNewlines))
        storedKey = KeychainStore.get(AIKeys.account(provider))
        key = ""
    }

    private func saveSettings() {
        var s = app.settings
        s.aiProvider = provider
        s.aiModel[provider.rawValue] = model.trimmingCharacters(in: .whitespaces).isEmpty ? nil : model
        s.aiEndpoint = endpoint.isEmpty ? s.aiEndpoint : endpoint
        s.aiStrictMode = strict
        app.saveSettings(s)
    }

    private func test() {
        saveKey()
        saveSettings()
        testing = true
        testResult = nil
        let service = AIKeys.service(app.settings)
        Task {
            do {
                let reply = try await service.test()
                testResult = "Connected · \(service.model) replied “\(reply.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))”"
            } catch {
                testResult = error.localizedDescription
            }
            testing = false
        }
    }

    private var redactedPreview: String {
        if let (b, acts) = sampleBlock {
            return PromptRedactor.context(block: b, activities: acts, events: [], tree: app.tree, strict: strict)
        }
        return strict
            ? "13:05–14:50  Figma            1h 35m\n             linear.app        10m\nCalendar: (titles hidden)"
            : "13:05–14:50  Figma · Acme — Dashboard v3   1h 35m\n             linear.app/acme/issue/ACME-212   10m\n             (?token=… stripped)"
    }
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
                CodeBlock(text: "$ tokie status\n$ tokie summary --today\n$ tokie start \"Write docs\" --project Writing\n$ tokie export --format md --week")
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
                Text("Read tools (status, timeline, reports, projects) are always on. Write tools (projects, time entries, timer) are available because the server runs as you on this Mac.")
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
