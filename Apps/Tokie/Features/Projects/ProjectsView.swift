import SwiftUI
import TokieCore

struct ProjectsView: View {
    @EnvironmentObject var app: AppModel
    @State private var selectedProject: Int64?
    @State private var rules: [Rule] = []
    @State private var editingRule: Rule?
    @State private var originalRule: Rule?
    @State private var recent: [Activity] = []
    @State private var confirmDeleteProject = false
    @State private var applyExclusionToHistory = true

    var body: some View {
        HStack(spacing: 0) {
            ProjectTreeList(selection: $selectedProject, rules: rules)
                .frame(width: 270)
                .background(Theme.panel)
            Rectangle().fill(Theme.border).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let pid = selectedProject, let p = app.tree.byId[pid] {
                        ProjectEditor(project: p, onDelete: { confirmDeleteProject = true }).id(pid)
                    }
                    HStack(alignment: .top, spacing: 20) {
                        rulesColumn.frame(width: 340)
                        builderColumn.frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 24).padding(.top, 30).padding(.bottom, 24)
            }
        }
        .task(id: app.dataVersion) { load() }
        .onAppear { consumeDraft() }
        .onChange(of: app.ruleDraft) { _, _ in consumeDraft() }
        .onChange(of: selectedProject) { _, _ in
            if let r = editingRule, !r.isExclusion, r.projectId != selectedProject { editingRule = nil; originalRule = nil }
            if editingRule == nil { selectFirstRule() }
        }
        .confirmationDialog("Delete \(app.projectName(selectedProject))?", isPresented: $confirmDeleteProject) {
            Button("Delete project", role: .destructive) {
                guard let id = selectedProject else { return }
                app.write(.rulesChanged) { store in
                    try store.deleteProject(id)
                    _ = try BatchReclassifier.reclassify(store.db)
                }
                selectedProject = app.tree.children(of: nil).first?.id
            }
        } message: {
            Text("Its subprojects and rules are deleted too. Time entries and activity move to Uncategorized.")
        }
    }

    private func load() {
        rules = (try? app.store.rules()) ?? []
        if selectedProject == nil || app.tree.byId[selectedProject!] == nil {
            selectedProject = app.tree.children(of: nil).first?.id
        }
        let week = DayRange.days(endingOn: Date(), count: 7)
        recent = (try? app.store.activities(from: week.start, to: week.end)) ?? []
        if let r = editingRule, let id = r.id, originalRule == r, let fresh = rules.first(where: { $0.id == id }) {
            editingRule = fresh; originalRule = fresh
        }
        if editingRule == nil { selectFirstRule() }
    }

    private func selectFirstRule() {
        let r = rules.filter { !$0.isExclusion && $0.projectId == selectedProject }.first
        editingRule = r; originalRule = r
    }

    private func consumeDraft() {
        guard let d = app.ruleDraft else { return }
        app.ruleDraft = nil
        let pid = d.projectId ?? selectedProject ?? app.tree.children(of: nil).first?.id
        selectedProject = pid
        let r = Rule(projectId: pid, conditions: d.conditions)
        editingRule = r; originalRule = nil
    }

    private func priorityIndex(_ r: Rule) -> Int {
        // Exclusions always run first, so number only the classifying rules.
        let ordered = rules.filter { !$0.isExclusion }
        return (ordered.firstIndex { $0.id == r.id } ?? ordered.count) + 1
    }

    // MARK: Rules list

    private var rulesColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Rules for \(app.projectName(selectedProject))").font(.system(size: 14, weight: .bold)).lineLimit(1)
                Spacer()
                Button("+ Add rule") {
                    let r = Rule(projectId: selectedProject, conditions: [RuleCondition(field: .appName, op: .equals, value: "")])
                    editingRule = r; originalRule = nil
                }
                .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                .disabled(selectedProject == nil)
            }
            let mine = rules.filter { !$0.isExclusion && $0.projectId == selectedProject }
            if mine.isEmpty {
                Text("No rules yet. Activity is assigned to this project only by hand or by time entries.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(mine) { r in ruleRow(r) }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionLabel("Global exclusions · run first")
                    Spacer()
                    Button("+ Add") {
                        let r = Rule(projectId: nil, isExclusion: true, exclusionAction: .drop,
                                     conditions: [RuleCondition(field: .appName, op: .equals, value: "")])
                        editingRule = r; originalRule = nil
                    }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent)
                }
                let ex = rules.filter(\.isExclusion)
                if ex.isEmpty { Text("None").font(.system(size: 12)).foregroundStyle(Theme.muted) }
                ForEach(ex) { r in
                    Button { editingRule = r; originalRule = r } label: {
                        HStack(alignment: .top, spacing: 4) {
                            Text(summary(r))
                            Text("→")
                            Text(r.exclusionAction == .redactTitle ? "redact title" : "drop").fontWeight(.semibold)
                            Spacer(minLength: 0)
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(r.isEnabled ? Theme.ink : Theme.muted)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background(editingRule?.id == r.id && r.id != nil ? Theme.accentBg.opacity(0.6) : .clear)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border))
            .padding(.top, 8)

            Text("Rules run top to bottom across all projects; the first match wins. Activity you assign by hand is locked and never moved by rules.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func ruleRow(_ r: Rule) -> some View {
        let on = editingRule?.id == r.id && r.id != nil
        return Button { editingRule = r; originalRule = r } label: {
            HStack(alignment: .top, spacing: 10) {
                Text("#\(priorityIndex(r))").font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.muted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.matchMode == .all ? "All of" : "Any of").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                    Text(summary(r)).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if !r.isEnabled { Text("Off").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.muted) }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.canvas))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Theme.accent : Theme.border, lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Move up") { move(r, -1) }
            Button("Move down") { move(r, 1) }
            Divider()
            Button("Delete rule", role: .destructive) { delete(r) }
        }
    }

    private func summary(_ r: Rule) -> String {
        let parts = r.conditions.map(\.summary)
        return parts.isEmpty ? "No conditions" : parts.joined(separator: r.matchMode == .all ? " and " : " or ")
    }

    private func move(_ r: Rule, _ d: Int) {
        guard let id = r.id else { return }
        app.write(.rulesChanged) { store in
            try store.moveRule(id, by: d)
            _ = try BatchReclassifier.reclassify(store.db)
        }
    }

    private func delete(_ r: Rule) {
        guard let id = r.id else { return }
        app.write(.rulesChanged) { store in
            try store.deleteRule(id)
            _ = try BatchReclassifier.reclassify(store.db)
        }
        if editingRule?.id == id { editingRule = nil; originalRule = nil }
    }

    // MARK: Builder

    @ViewBuilder private var builderColumn: some View {
        if editingRule != nil {
            RuleBuilder(rule: Binding(get: { editingRule! }, set: { editingRule = $0 }),
                        original: originalRule,
                        priority: editingRule!.id == nil ? nil : priorityIndex(editingRule!),
                        recent: recent,
                        applyToHistory: $applyExclusionToHistory,
                        onRevert: { editingRule = originalRule },
                        onSave: save,
                        onDelete: { if let r = editingRule { if r.id == nil { editingRule = nil } else { delete(r) } } })
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Rule builder").font(.system(size: 14, weight: .bold))
                Text("Pick a rule on the left, or add one, to see which activity it would match before you save it.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            .sectionCard(padding: 18)
        }
    }

    private func save() {
        guard var r = editingRule else { return }
        r.conditionsJSON = RuleCondition.encode(r.conditions.filter { !$0.isEmpty })
        let apply = r.isExclusion && applyExclusionToHistory
        let saved = app.write(.rulesChanged) { store -> Rule in
            let s = try store.save(r)
            if apply { _ = try BatchReclassifier.applyExclusionToHistory(s, store.db) }
            _ = try BatchReclassifier.reclassify(store.db)
            return s
        }
        if apply { app.helperCall("dictionary_gc") }
        if let saved { editingRule = saved; originalRule = saved }
    }
}

// MARK: - Tree

struct ProjectTreeList: View {
    @EnvironmentObject var app: AppModel
    @Binding var selection: Int64?
    let rules: [Rule]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Projects").font(.system(size: 18, weight: .bold))
                Spacer()
                Menu {
                    Button("New project") { create(parent: nil) }
                    if let s = selection, let p = app.tree.byId[s] {
                        Button("New subproject of \(p.title)") { create(parent: p.parentId ?? s) }
                    }
                } label: {
                    Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.canvas))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.border2))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("New project")
            }
            .padding(.top, 22)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(app.tree.flattened(includeArchived: true), id: \.project.id) { item in
                        row(item.project, depth: item.depth)
                    }
                }
            }
            Text("Right-click to reorder. Rules run top to bottom across all projects; the first match wins.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.bottom, 16)
    }

    private func row(_ p: Project, depth: Int) -> some View {
        let on = selection == p.id
        let hasChildren = !app.tree.children(of: p.id).isEmpty
        let count = rules.filter { $0.projectId == p.id && !$0.isExclusion }.count
        return Button { selection = p.id } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.muted)
                    .opacity(hasChildren ? 1 : 0)
                ProjectDot(hex: p.colorHex)
                Text(p.title).font(.system(size: 13, weight: on ? .semibold : .medium)).lineLimit(1)
                    .foregroundStyle(p.isArchived ? Theme.muted : (on ? Color(light: 0x1E2A66, dark: 0xC5D0FF) : Theme.ink))
                Spacer(minLength: 4)
                if count > 0 {
                    Text(count == 1 ? "1 rule" : "\(count) rules").font(.system(size: 11))
                        .foregroundStyle(on ? Color(light: 0x3B4A8C, dark: 0xA5B4FC) : Theme.muted)
                }
            }
            .padding(.leading, 8 + CGFloat(depth) * 18).padding(.trailing, 8)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7).fill(on ? Theme.selectedProject : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Move up") { if let id = p.id { app.write { try $0.moveProject(id, by: -1) } } }
            Button("Move down") { if let id = p.id { app.write { try $0.moveProject(id, by: 1) } } }
        }
    }

    private func create(parent: Int64?) {
        let siblings = app.tree.children(of: parent)
        let color = parent.flatMap { app.tree.byId[$0]?.colorHex } ?? Theme.swatches[siblings.count % Theme.swatches.count]
        let p = Project(parentId: parent, title: parent == nil ? "New project" : "New subproject", colorHex: color,
                        sortOrder: (siblings.map(\.sortOrder).max() ?? 0) + 1)
        if let saved = app.write(.dataChanged, { try $0.save(p) }) { selection = saved.id }
    }
}

// MARK: - Project editor

struct ProjectEditor: View {
    @EnvironmentObject var app: AppModel
    let project: Project
    let onDelete: () -> Void
    @State private var name = ""
    @State private var rate = ""
    @State private var productivity: Double = 100

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Project").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 14, weight: .semibold))
                    .onSubmit { update { $0.title = name.isEmpty ? project.title : name } }
                HStack(spacing: 8) {
                    ForEach(Theme.swatches, id: \.self) { hex in
                        Button { update { $0.colorHex = hex } } label: {
                            Circle().fill(Color(hex: hex)).frame(width: 18, height: 18)
                                .overlay(Circle().stroke(Theme.canvas, lineWidth: 2).padding(-2).opacity(hex == project.colorHex ? 1 : 0))
                                .overlay(Circle().stroke(Color(hex: hex), lineWidth: 2).padding(-4).opacity(hex == project.colorHex ? 1 : 0))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Color \(hex)")
                    }
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: 280)

            VStack(alignment: .leading, spacing: 8) {
                Text("Productivity rating · \(String(format: "%.2f", productivity / 100))")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                Slider(value: $productivity, in: 0...100, step: 5) { editing in
                    if !editing { update { $0.productivityScore = productivity / 100 } }
                }
                HStack {
                    Text("Distracting"); Spacer(); Text("Neutral"); Spacer(); Text("Productive")
                }
                .font(.system(size: 10)).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: 260)

            VStack(alignment: .leading, spacing: 8) {
                Text("Billing").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                HStack(spacing: 10) {
                    TextField(project.parentId != nil ? "Inherit rate" : "Hourly rate", text: $rate)
                        .textFieldStyle(.roundedBorder).frame(width: 110)
                        .onSubmit { update { $0.hourlyRate = Double(rate.filter { "0123456789.".contains($0) }) } }
                    Toggle("Billable", isOn: Binding(get: { project.isBillable }, set: { v in update { $0.isBillable = v } }))
                        .toggleStyle(.checkbox)
                }
                Toggle("Archived", isOn: Binding(get: { project.isArchived }, set: { v in update { $0.isArchived = v } }))
                    .toggleStyle(.checkbox)
            }

            Spacer(minLength: 0)
            Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                .buttonStyle(SecondaryButtonStyle(height: 28))
                .help("Delete project")
        }
        .font(.system(size: 12))
        .sectionCard(padding: 18)
        .onAppear(perform: sync)
        .onChange(of: project) { _, _ in sync() }
    }

    private func sync() {
        name = project.title
        rate = project.hourlyRate.map { String(format: $0 == $0.rounded() ? "%.0f" : "%.2f", $0) } ?? ""
        productivity = (project.productivityScore * 100).rounded()
    }

    private func update(_ change: (inout Project) -> Void) {
        var p = project
        // Keep in-flight text edits too.
        p.title = name.isEmpty ? project.title : name
        change(&p)
        guard p != project else { return }
        p.updatedAt = Date().unix
        app.write { _ = try $0.save(p) }
    }
}
