import SwiftUI
import TokieCore
import TokieTracking

/// "Welcome back" panel after idle time (prototype: Prompts.dc.html, left).
struct IdlePromptView: View {
    let start: Date
    let end: Date
    let tree: ProjectTree
    let onResult: (PromptResult) -> Void

    @State private var title = ""
    @State private var projectId: Int64?
    @State private var done: String?

    var minutes: Int { Int((end.timeIntervalSince(start) / 60).rounded()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let done {
                HStack {
                    Text(done).font(.system(size: 13)).foregroundStyle(Theme.ink)
                    Spacer()
                    Button("Undo") {
                        onResult(.undo)
                        self.done = nil
                    }
                    .buttonStyle(SecondaryButtonStyle(height: 28))
                    Button("Close") { onResult(.close) }.buttonStyle(PrimaryButtonStyle(height: 28))
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome back. You were away \(minutes) min.").font(.system(size: 16, weight: .bold))
                    Text("\(TimeFormat.clock(start)) – \(TimeFormat.clock(end))").font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.muted)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("What were you doing?").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink3)
                    TextField("e.g. Whiteboard session", text: $title).textFieldStyle(.roundedBorder)
                }
                ProjectChips(tree: tree, selection: $projectId)
                HStack(spacing: 8) {
                    Button("Log as time entry") {
                        let billable = projectId.flatMap { tree.byId[$0]?.isBillable } ?? false
                        onResult(.log(title: title, projectId: projectId, billing: billable ? .unbilled : .nonBillable))
                        done = "Logged \(minutes) min to \(tree.displayName(projectId))."
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    Button("Discard idle time") {
                        onResult(.discard)
                        onResult(.close)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                Text("Shown over full-screen apps without switching Spaces. Never shown while a timer or call is running.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(Theme.canvas)
    }
}

/// Post-call panel opened from the notification (prototype: Prompts.dc.html, right).
struct CallPromptView: View {
    let call: CallDetector.Call
    let event: CalendarEventInfo?
    let tree: ProjectTree
    let onResult: (PromptResult) -> Void

    @State private var title = ""
    @State private var projectId: Int64?
    @State private var billing: BillingStatus = .nonBillable
    @State private var done: String?

    var minutes: Int { Int((call.end.timeIntervalSince(call.start) / 60).rounded()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let done {
                HStack {
                    Text(done).font(.system(size: 13))
                    Spacer()
                    Button("Close") { onResult(.close) }.buttonStyle(PrimaryButtonStyle(height: 28))
                }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "video.fill").foregroundStyle(.white)
                        .frame(width: 32, height: 32).background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: "#0CA678")))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(call.appName) call ended · \(minutes) min").font(.system(size: 16, weight: .bold))
                        Text("\(TimeFormat.clock(call.start)) – \(TimeFormat.clock(call.end))").font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.muted)
                    }
                }
                if let event {
                    HStack(spacing: 4) {
                        Image(systemName: "calendar").foregroundStyle(Theme.accent)
                        Text("Matched calendar event ") + Text(event.title).bold() + Text(" · \(TimeFormat.hm(Date(unix: event.startAt)))–\(TimeFormat.hm(Date(unix: event.endAt)))")
                    }
                    .font(.system(size: 12)).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.accentBg))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Title").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink3)
                    TextField("Call", text: $title).textFieldStyle(.roundedBorder)
                }
                HStack(spacing: 12) {
                    Picker("Project", selection: $projectId) {
                        Text("Uncategorized").tag(Int64?.none)
                        ForEach(tree.flattened(includeArchived: false), id: \.project.id) { item in
                            Text(String(repeating: "   ", count: item.depth) + item.project.title).tag(item.project.id)
                        }
                    }
                    Picker("Billing", selection: $billing) {
                        ForEach(BillingStatus.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                }
                .font(.system(size: 12))
                HStack(spacing: 8) {
                    Button("Save time entry") {
                        onResult(.log(title: title, projectId: projectId, billing: billing))
                        done = "Saved “\(title.ifEmpty("\(call.appName) call"))” · \(minutes) min."
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    Button("Not a work call") {
                        onResult(.discard)
                        onResult(.close)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
        }
        .padding(20)
        .frame(width: 440)
        .background(Theme.canvas)
        .onAppear {
            title = event?.title ?? "\(call.appName) call"
            if let meet = tree.projects.first(where: { $0.title == "Meetings" }) { projectId = meet.id }
        }
        .onChange(of: projectId) { _, new in
            billing = (new.flatMap { tree.byId[$0]?.isBillable } ?? false) ? .unbilled : .nonBillable
        }
    }
}

struct ProjectChips: View {
    let tree: ProjectTree
    @Binding var selection: Int64?

    var body: some View {
        let items = tree.flattened(includeArchived: false).prefix(8).map(\.project)
        FlowLayout(spacing: 6) {
            ForEach(items) { p in
                let on = selection == p.id
                Button { selection = on ? nil : p.id } label: {
                    HStack(spacing: 6) {
                        ProjectDot(hex: p.colorHex, size: 8)
                        Text(p.title).font(.system(size: 12, weight: on ? .semibold : .medium))
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(on ? Theme.segmentBg : Theme.canvas))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Theme.ink : Theme.border, lineWidth: on ? 1.5 : 1))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Simple wrapping layout for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing
            maxX = max(maxX, x)
            rowH = max(rowH, sz.height)
        }
        return CGSize(width: min(width, maxX), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}
