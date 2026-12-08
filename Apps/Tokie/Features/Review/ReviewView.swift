import SwiftUI
import TokieCore

struct ReviewView: View {
    @EnvironmentObject var app: AppModel
    @StateObject private var vm = ReviewModel()

    private struct LoadKey: Hashable { var day: Date; var range: ReviewModel.RangeKind; var version: Int }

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
        .task(id: LoadKey(day: app.reviewDay, range: vm.rangeKind, version: app.dataVersion)) {
            vm.attach(app)
            await vm.load()
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 16) {
            HStack(spacing: 4) {
                IconButton(systemName: "chevron.left", label: "Previous day") { shiftDay(-1) }
                Button("Today") { app.reviewDay = Calendar.current.startOfDay(for: Date()) }
                    .buttonStyle(SmallBorderedButtonStyle())
                IconButton(systemName: "chevron.right", label: "Next day") { shiftDay(1) }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(vm.range.map(DateText.range) ?? DateText.long(app.reviewDay))
                    .font(.system(size: 18, weight: .bold)).tracking(-0.2)
                Text("\(DurationFormat.compact(vm.trackedSeconds)) tracked · \(DurationFormat.compact(vm.loggedSeconds)) logged · \(suggestionText)")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 8)
            SegmentedPicker(options: ReviewModel.RangeKind.allCases, selection: $vm.rangeKind, label: { $0.rawValue })
            SegmentedPicker(options: ReviewModel.Zoom.allCases, selection: $vm.zoom, label: { $0.rawValue }, mono: true)
            aiButton
            TimerPill()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .padding(.top, 8)
    }

    private var suggestionText: String {
        switch vm.suggestions.count {
        case 0: "no suggestions to review"
        case 1: "1 suggestion to review"
        default: "\(vm.suggestions.count) suggestions to review"
        }
    }

    private func shiftDay(_ n: Int) {
        let step = n * vm.rangeKind.days
        app.reviewDay = Calendar.current.date(byAdding: .day, value: step, to: app.reviewDay) ?? app.reviewDay
    }

    private var aiButton: some View {
        let on = vm.showAITitles && !vm.summaries.isEmpty
        return Button {
            if !vm.summaries.isEmpty && vm.suggestions.allSatisfy({ vm.summaries[$0.id] != nil }) {
                vm.showAITitles.toggle()
            } else {
                Task { await vm.aiFill() }
            }
        } label: {
            HStack(spacing: 6) {
                if vm.aiBusy { ProgressView().controlSize(.mini) } else { Image(systemName: "sparkles").font(.system(size: 12)) }
                Text("AI fill").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(on ? Theme.accent : Theme.ink2)
            .padding(.horizontal, 12).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7).fill(on ? Theme.accentBg : Theme.canvas))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(on ? Theme.accentBorder : Theme.border2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(vm.aiBusy)
        .help("Summarize suggested blocks with your AI provider (Settings › AI)")
    }

    // MARK: Timeline

    private var timeline: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                trackHeader(width: g.size.width)
                Rectangle().fill(Theme.border).frame(height: 1)
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(vm.days, id: \.start) { day in
                            if vm.days.count > 1 {
                                Text(DateText.long(day.start))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Calendar.current.isDateInToday(day.start) ? Theme.accent : Theme.ink2)
                                    .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 4)
                            }
                            DayTimeline(vm: vm, day: day, width: g.size.width)
                        }
                    }
                }
            }
        }
        .frame(minWidth: 560)
    }

    private func trackHeader(width: CGFloat) -> some View {
        let colW = max(60, (width - DayTimeline.gutter) / 4)
        return HStack(spacing: 0) {
            Color.clear.frame(width: DayTimeline.gutter)
            SectionLabel("Calendar").padding(.horizontal, 8).frame(width: colW, alignment: .leading)
            SectionLabel("Mac activity").padding(.horizontal, 8).frame(width: colW, alignment: .leading)
            HStack {
                SectionLabel("Suggested")
                Spacer()
                if !vm.suggestions.isEmpty {
                    Button("Accept all") { vm.acceptAll() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 8).frame(width: colW, alignment: .leading)
            SectionLabel("Time entries").padding(.horizontal, 8).frame(width: colW, alignment: .leading)
        }
        .frame(height: 36)
    }
}

/// Running-timer pill or a Start timer button.
struct TimerPill: View {
    @EnvironmentObject var app: AppModel
    @State private var showStart = false
    @State private var title = ""
    @State private var projectId: Int64?

    var body: some View {
        if let r = app.running {
            HStack(spacing: 10) {
                Circle().fill(Color(hex: "#FF6B6B")).frame(width: 8, height: 8)
                Text(r.title).font(.system(size: 12)).lineLimit(1).frame(maxWidth: 150, alignment: .leading)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(DurationFormat.clock(ctx.date.unix - r.startAt)).font(.system(size: 12, design: .monospaced))
                }
                Button { app.stopTimer() } label: {
                    RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 8, height: 8)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color(hex: "#3A3A40")))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop timer")
            }
            .foregroundStyle(.white)
            .padding(.leading, 12).padding(.trailing, 4)
            .frame(height: 30)
            .background(Capsule().fill(Color(hex: "#1D1D1F")))
        } else {
            Button { showStart = true } label: {
                Text("Start timer").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(height: 30)
                    .background(Capsule().fill(Color(hex: "#1D1D1F")))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showStart, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Start a timer").font(.system(size: 13, weight: .semibold))
                    TextField("What are you working on?", text: $title)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 260)
                        .onSubmit(start)
                    ProjectPickerChip(selection: $projectId, noneLabel: "No project")
                    HStack {
                        Spacer()
                        Button("Start", action: start).buttonStyle(PrimaryButtonStyle(height: 28))
                    }
                }
                .padding(14)
            }
        }
    }

    private func start() {
        app.startTimer(title: title, projectId: projectId)
        title = ""
        showStart = false
    }
}
