import SwiftUI
import TokieCore

/// What Tokie leaves out: private windows, and the apps, websites and titles on the exclusion list.
struct PrivacyTab: View {
    @EnvironmentObject var app: AppModel
    @State private var rules: [Rule] = []
    @State private var appNames: [String] = []
    @State private var historyRule: Rule?

    @State private var kind: ExclusionKind = .app
    @State private var value = ""
    @State private var action: ExclusionAction = .drop

    /// Rows beyond this make the pane scroll instead of growing past small screens.
    private static let maxUnscrolledRules = 6

    var body: some View {
        SettingsForm(scrollHeight: rules.count > Self.maxUnscrolledRules ? 640 : nil) {
            Section {
                ForEach(rules, id: \.uuid) { rule in row(rule) }
                if rules.isEmpty {
                    Text("Nothing is excluded.").foregroundStyle(.secondary)
                }
            } header: {
                Text("Exclusions")
            } footer: {
                Text("You can also right-click an app or website in the main window.").foregroundStyle(.secondary)
            }

            Section {
                Picker("Exclude", selection: $kind) {
                    Text("An app").tag(ExclusionKind.app)
                    Text("A website").tag(ExclusionKind.site)
                    Text("Window titles").tag(ExclusionKind.title)
                }
                LabeledContent(fieldLabel) {
                    HStack(spacing: 6) {
                        TextField(fieldLabel, text: $value, prompt: Text(fieldPrompt))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 220)
                            .onSubmit(add)
                        if kind == .app, !appNames.isEmpty {
                            Menu {
                                ForEach(appNames, id: \.self) { name in Button(name) { value = name } }
                            } label: {
                                Image(systemName: "chevron.down")
                            }
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help("Choose from apps Tokie has seen")
                            .accessibilityLabel("Choose an app")
                        }
                    }
                }
                Picker("When it matches", selection: $action) {
                    Text("Record nothing").tag(ExclusionAction.drop)
                    Text("Record the app without titles").tag(ExclusionAction.redactTitle)
                }
                LabeledContent {
                    Button("Add", action: add).disabled(newRule == nil || app.isReadOnly)
                } label: {
                    Text(fieldNote).foregroundStyle(.secondary).font(.callout)
                }
            } header: {
                Text("Add an Exclusion")
            }

            Section {
                Toggle(isOn: setting(\.failClosedPrivateWindows)) {
                    Text("Treat unconfirmed browser windows as private")
                    Text("If Tokie can’t confirm a window is a normal one, it records only “Private”.")
                }
                Toggle(isOn: setting(\.readFirefoxAddressBar)) {
                    Text("Read the Firefox address bar")
                    Text("Uses Accessibility and may slow Firefox slightly.")
                }
            } header: {
                Text("Browsers")
            }
        }
        .toggleStyle(.switch)
        .task(id: app.dataVersion) {
            rules = (try? app.store?.exclusions()) ?? []
            appNames = (try? app.store?.applicationNames()) ?? []
        }
        .confirmationDialog(
            historyRule?.exclusionAction == .redactTitle ? "Remove titles from past activity?" : "Delete matching past activity?",
            isPresented: Binding(get: { historyRule != nil }, set: { if !$0 { historyRule = nil } }),
            presenting: historyRule
        ) { rule in
            Button(rule.exclusionAction == .redactTitle ? "Remove Titles" : "Delete Activity", role: .destructive) { app.applyToHistory(rule) }
            Button("Cancel", role: .cancel) {}
        } message: { rule in
            Text("Applies to everything already recorded that matches: \(rule.exclusionSummary). This can’t be undone.")
        }
    }

    private func row(_ rule: Rule) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                Toggle("Enabled", isOn: Binding(get: { rule.isEnabled }, set: { on in
                    var r = rule
                    r.isEnabled = on
                    app.write(.rulesChanged) { try $0.save(r) }
                }))
                .labelsHidden()
                .accessibilityLabel("Exclude \(rule.exclusionSummary)")
                Menu {
                    Button(rule.exclusionAction == .redactTitle ? "Remove Titles from Past Activity…" : "Delete Matching Past Activity…") {
                        historyRule = rule
                    }
                    Divider()
                    Button("Remove from List") {
                        guard let id = rule.id else { return }
                        app.write(.rulesChanged) { try $0.deleteRule(id) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Options for \(rule.exclusionSummary)")
            }
            .disabled(app.isReadOnly)
        } label: {
            Label {
                Text(rule.exclusionSummary).lineLimit(2)
                Text(rule.exclusionAction == .redactTitle ? "Recorded without titles or paths" : "Not recorded")
            } icon: {
                Image(systemName: icon(rule.exclusionKind)).foregroundStyle(.secondary)
            }
        }
    }

    private func icon(_ kind: ExclusionKind?) -> String {
        switch kind {
        case .app: "app.dashed"
        case .site: "globe"
        case .title: "text.quote"
        case nil: "line.3.horizontal.decrease"
        }
    }

    private var fieldLabel: String {
        switch kind {
        case .app: "App name"
        case .site: "Address"
        case .title: "Title contains"
        }
    }

    private var fieldPrompt: String {
        switch kind {
        case .app: "Messages"
        case .site: "example.com"
        case .title: "Payroll"
        }
    }

    private var fieldNote: String {
        switch kind {
        case .app: "The name as it appears in Tokie."
        case .site: "Includes its subdomains."
        case .title: "Matches part of a window or page title, in any app."
        }
    }

    private var newRule: Rule? { Rule.exclusion(kind, value, action: action) }

    private func add() {
        guard let rule = newRule, !app.isReadOnly else { return }
        app.addExclusion(rule)
        value = ""
    }

    private func setting(_ keyPath: WritableKeyPath<TokieSettings, Bool>) -> Binding<Bool> {
        Binding(get: { app.settings[keyPath: keyPath] }, set: { on in
            var s = app.settings
            s[keyPath: keyPath] = on
            app.saveSettings(s)
        })
    }
}
