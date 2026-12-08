import SwiftUI
import TokieCore

struct InspectorView: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch vm.selection {
                    case .suggested(let id):
                        if let b = vm.suggestions.first(where: { $0.id == id }) { SuggestedInspector(vm: vm, block: b) }
                    case .activity(let id):
                        if let s = vm.segments.first(where: { $0.id == id }) { ActivityInspector(vm: vm, seg: s) }
                    case .entry(let id):
                        if let e = vm.entries.first(where: { $0.id == id }) { EntryInspector(vm: vm, entry: e).id(id) }
                    case .event(let id):
                        if let ev = vm.events.first(where: { $0.id == id }) { EventInspector(vm: vm, event: ev) }
                    case nil:
                        emptyState
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
            footer
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Inspector")
            Text("Select a block on the timeline").font(.system(size: 15, weight: .bold))
            Text("Click a suggestion, an activity or a time entry to see its details. Drag in the Time entries track to add an entry, or drag an activity onto a project in the sidebar to assign it.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted).lineSpacing(3)
        }
    }

    private var footer: some View {
        HStack(alignment: .top) {
            stat("Tracked", DurationFormat.compact(vm.trackedSeconds))
            stat("Logged", DurationFormat.compact(vm.loggedSeconds))
            stat("Productivity", vm.report?.productivityScore.map(String.init) ?? "—")
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 18)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1).padding(.horizontal, 18) }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 11)).foregroundStyle(Theme.muted)
            Text(value).font(.system(size: 15, weight: .bold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Kind label, title, time range and project chip shared by every inspector.
struct InspectorHeader: View {
    let kind: String
    let title: String
    let start: Double
    let end: Double
    var isRunning = false
    @Binding var projectId: Int64?
    var projectEditable = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(kind)
            Text(title).font(.system(size: 16, weight: .bold)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            Text("\(TimeFormat.clock(Date(unix: start))) – \(isRunning ? "now" : TimeFormat.clock(Date(unix: end))) · \(DurationFormat.compact(end - start))")
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink3)
            if projectEditable {
                ProjectPickerChip(selection: $projectId).padding(.top, 4)
            }
        }
    }
}

private func detailGrid(_ rows: [(String, String, Bool)]) -> some View {
    Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 8) {
        ForEach(rows.indices, id: \.self) { i in
            GridRow {
                Text(rows[i].0).foregroundStyle(Theme.muted).frame(width: 72, alignment: .leading)
                Text(rows[i].1)
                    .font(rows[i].2 ? .system(size: 11, design: .monospaced) : .system(size: 12))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    .font(.system(size: 12))
}

// MARK: - Suggested

struct SuggestedInspector: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel
    let block: SuggestedBlock

    var body: some View {
        let pid = Binding<Int64?>(get: { vm.projectId(for: block) }, set: { vm.projectOverride[block.id] = .some($0) })
        VStack(alignment: .leading, spacing: 16) {
            InspectorHeader(kind: "Suggested block", title: vm.title(for: block), start: block.startAt, end: block.endAt,
                            projectId: pid)
            aiCard
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Breakdown")
                let total = max(1, block.breakdown.reduce(0) { $0 + $1.seconds })
                ForEach(block.breakdown, id: \.self) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            (Text(row.app).fontWeight(.semibold) + Text(row.detail.isEmpty ? "" : " · \(row.detail)"))
                                .lineLimit(1)
                            Spacer()
                            Text(DurationFormat.compact(row.seconds)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink3)
                        }
                        .font(.system(size: 12))
                        ValueBar(fraction: row.seconds / total, color: Color(hex: app.projectColor(pid.wrappedValue)), height: 4)
                    }
                }
                Text(matchNote(selected: pid.wrappedValue))
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button { vm.accept(block) } label: { Text("Accept as entry").frame(maxWidth: .infinity) }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(app.isReadOnly)
                Button("Discard") { vm.discard(block) }.buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    /// Explains where the block's project came from, without claiming a match that doesn't exist.
    private func matchNote(selected: Int64?) -> String {
        guard let dom = block.dominantProjectId else {
            return selected == nil
                ? "No rule matched this time, so it’s uncategorized. Pick a project above before accepting."
                : "No rule matched this time; you picked \(app.projectName(selected))."
        }
        let pct = Int((block.confidence * 100).rounded())
        let base = "\(pct)% of this block’s time is in \(app.projectName(dom))."
        return selected == dom ? base : base + " You picked \(app.projectName(selected)) instead."
    }

    @ViewBuilder private var aiCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkle").font(.system(size: 11))
                Text("AI summary · \(app.settings.aiProvider.label)").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(Theme.accent)
            if let s = vm.summaries[block.id] {
                Text(s.title).font(.system(size: 13, weight: .semibold))
                Text(s.notes).font(.system(size: 12)).foregroundStyle(Theme.ink3).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            } else if AIKeys.isConfigured(app.settings) {
                Text("Summarize this block into a title and notes. Only redacted text is sent.")
                    .font(.system(size: 12)).foregroundStyle(Theme.ink3)
                Button {
                    Task { await vm.aiFill(only: block) }
                } label: {
                    HStack(spacing: 6) {
                        if vm.aiBusy { ProgressView().controlSize(.mini) }
                        Text("Summarize")
                    }
                }
                .buttonStyle(SecondaryButtonStyle(height: 28))
                .disabled(vm.aiBusy)
            } else {
                Text("Add your own API key or a local model in Settings to get titles and notes for suggested blocks.")
                    .font(.system(size: 12)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
                Button("Set up AI…") { app.settingsTab = .ai; app.screen = .settings }
                    .buttonStyle(SecondaryButtonStyle(height: 28))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.canvas))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))
    }
}

// MARK: - Activity

struct ActivityInspector: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel
    let seg: ActivitySegment

    var body: some View {
        let pid = Binding<Int64?>(get: { seg.projectId }, set: { vm.assign(seg, to: $0) })
        VStack(alignment: .leading, spacing: 14) {
            InspectorHeader(kind: "Mac activity", title: seg.title ?? seg.appName, start: seg.startAt, end: seg.endAt,
                            projectId: pid, projectEditable: !seg.isPrivate)
            detailGrid([
                ("App", seg.appName, false),
                ("Window", seg.title ?? "—", false),
                ("Path / URL", seg.isPrivate ? "— redacted (private window)" : (seg.path ?? "—"), true),
                ("Source", sourceLabel, false),
            ])
            if seg.isLocked {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill").font(.system(size: 10))
                    Text("Assigned by hand, so rules won’t move it.").font(.system(size: 11))
                    Spacer()
                    Button("Unlock") { vm.unlock(seg) }.controlSize(.small)
                }
                .foregroundStyle(Theme.muted)
            }
            if !seg.isPrivate {
                Button {
                    app.ruleDraft = RuleDraft(projectId: seg.projectId, conditions: suggestedConditions)
                    app.screen = .projects
                } label: { Text("Create rule from this…").frame(maxWidth: .infinity) }
                .buttonStyle(PrimaryButtonStyle())
            }
            Text("Or drag the segment onto a project in the sidebar to assign it and lock it from rule recalculation.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted).lineSpacing(2)
        }
    }

    private var sourceLabel: String {
        switch seg.source {
        case ActivitySource.macosTracker.rawValue: "macOS tracker · AX + AppleEvent"
        case ActivitySource.iosScreentime.rawValue: "Screen Time import"
        case ActivitySource.callDetector.rawValue: "Call detector"
        case ActivitySource.idleResolved.rawValue: "Idle prompt"
        default: seg.source
        }
    }

    private var suggestedConditions: [RuleCondition] {
        if let d = seg.domain { return [RuleCondition(field: .domain, op: .equals, value: d)] }
        if let p = seg.path, p.hasPrefix("/") || p.hasPrefix("~") {
            return [RuleCondition(field: .path, op: .contains, value: (p as NSString).deletingLastPathComponent)]
        }
        return [RuleCondition(field: .appName, op: .equals, value: seg.appName)]
    }
}

// MARK: - Entry

struct EntryInspector: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel
    let entry: TaskEntry
    @State private var title = ""
    @State private var notes = ""
    @State private var confirmDelete = false

    var body: some View {
        let pid = Binding<Int64?>(get: { entry.projectId }, set: { v in
            var e = entry
            e.projectId = v
            if let v, ProductivityCalculator.billableRate(v, app.tree) != nil {
                if e.billingStatus == .nonBillable { e.billingStatus = .unbilled }
            } else if e.billingStatus == .unbilled { e.billingStatus = .nonBillable }
            vm.saveEntry(e)
        })
        VStack(alignment: .leading, spacing: 14) {
            InspectorHeader(kind: entry.isRunning ? "Time entry · running" : "Time entry", title: entry.title,
                            start: entry.startAt, end: entry.effectiveEnd(now: vm.now.unix), isRunning: entry.isRunning,
                            projectId: pid)
            VStack(alignment: .leading, spacing: 6) {
                Text("Title").font(.system(size: 11)).foregroundStyle(Theme.muted)
                TextField("Title", text: $title).textFieldStyle(.roundedBorder)
                    .onSubmit(saveText)
                Text("Notes").font(.system(size: 11)).foregroundStyle(Theme.muted).padding(.top, 4)
                TextEditor(text: $notes)
                    .font(.system(size: 12))
                    .frame(minHeight: 70)
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.canvas))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border2))
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("Source").foregroundStyle(Theme.muted).frame(width: 72, alignment: .leading)
                    Text(entry.source.rawValue + (entry.aiGenerated ? " · ai_generated" : ""))
                        .font(.system(size: 11, design: .monospaced))
                }
                GridRow {
                    Text("Billing").foregroundStyle(Theme.muted).frame(width: 72, alignment: .leading)
                    Picker("", selection: Binding(get: { entry.billingStatus }, set: { v in
                        var e = entry; e.billingStatus = v; vm.saveEntry(e)
                    })) {
                        ForEach(BillingStatus.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            .font(.system(size: 12))
            HStack(spacing: 8) {
                if title != entry.title || notes != (entry.notes ?? "") {
                    Button("Save", action: saveText).buttonStyle(PrimaryButtonStyle(height: 30))
                }
                if entry.isRunning {
                    Button("Stop timer") { app.stopTimer() }.buttonStyle(SecondaryButtonStyle(height: 30))
                }
                Spacer()
                Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                    .buttonStyle(SecondaryButtonStyle(height: 30))
                    .help("Delete entry")
            }
            Text("Drag the top or bottom edge of the entry on the timeline to change its time.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted)
        }
        .onAppear { title = entry.title; notes = entry.notes ?? "" }
        .onChange(of: entry) { _, e in title = e.title; notes = e.notes ?? "" }
        .confirmationDialog("Delete “\(entry.title)”?", isPresented: $confirmDelete) {
            Button("Delete entry", role: .destructive) { if let id = entry.id { vm.deleteEntry(id) } }
        } message: { Text("The underlying Mac activity is kept.") }
    }

    private func saveText() {
        var e = entry
        e.title = title.trimmingCharacters(in: .whitespaces).isEmpty ? entry.title : title
        e.notes = notes.isEmpty ? nil : notes
        vm.saveEntry(e)
    }
}

// MARK: - Event

struct EventInspector: View {
    @ObservedObject var vm: ReviewModel
    let event: CalendarEventInfo
    @State private var projectId: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            InspectorHeader(kind: "Calendar event", title: event.title, start: event.startAt, end: event.endAt,
                            projectId: $projectId)
            Text(details).font(.system(size: 12)).foregroundStyle(Theme.ink3).lineSpacing(3)
            let logged = vm.entries.contains { $0.source == .calendar && $0.startAt == event.startAt && $0.title == event.title }
            Button { vm.logEvent(event, projectId: projectId) } label: {
                Text(logged ? "Already logged" : "Log event as time entry").frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(logged)
        }
    }

    private var details: String {
        var parts = [event.calendarTitle]
        if let l = event.location, !l.isEmpty { parts.append(l) }
        if event.attendeeCount > 0 { parts.append("\(event.attendeeCount) attendees") }
        return parts.joined(separator: " · ")
    }
}
