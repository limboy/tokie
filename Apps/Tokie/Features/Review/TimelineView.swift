import AppKit
import SwiftUI
import TokieCore

/// Four tracks for one day: Calendar · Mac activity · Suggested · Time entries.
struct DayTimeline: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel
    let day: DayRange
    let width: CGFloat

    static let gutter: CGFloat = 64
    static let topPad: CGFloat = 10

    private struct EdgeDrag: Equatable { var id: Int64; var top: Bool; var delta: Double }
    @State private var edgeDrag: EdgeDrag?
    @State private var createDrag: (a: Double, b: Double)?

    private var ppm: CGFloat { vm.zoom.ppm }
    private var lo: Int { vm.hourRange.lowerBound }
    private var hi: Int { vm.hourRange.upperBound }
    private var visibleStart: Double { day.start.unix + Double(lo) * 3600 }
    private var visibleEnd: Double { day.start.unix + Double(hi) * 3600 }
    private var colW: CGFloat { max(60, (width - Self.gutter) / 4) }
    private var gridH: CGFloat { CGFloat(hi - lo) * 60 * ppm }

    private func y(_ t: Double) -> CGFloat { CGFloat((t - visibleStart) / 60) * ppm + Self.topPad }
    private func time(atY yy: CGFloat) -> Double { visibleStart + Double((yy - Self.topPad) / ppm) * 60 }
    private func colX(_ i: Int) -> CGFloat { Self.gutter + CGFloat(i) * colW }

    private func place(_ s: Double, _ e: Double) -> (y: CGFloat, h: CGFloat)? {
        let s2 = max(s, visibleStart), e2 = min(e, visibleEnd)
        guard e2 > s2 else { return nil }
        return (y(s2), max(3, CGFloat((e2 - s2) / 60) * ppm - 2))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            hourLines
            createLayer
            ForEach(vm.events.filter { $0.endAt > day.start.unix && $0.startAt < day.end.unix }) { ev in
                if let p = place(ev.startAt, ev.endAt) { eventBlock(ev, p) }
            }
            ForEach(vm.segments.filter { $0.endAt > day.start.unix && $0.startAt < day.end.unix }) { seg in
                if let p = place(seg.startAt, seg.endAt) { activityBlock(seg, p) }
            }
            ForEach(vm.suggestions.filter { $0.endAt > day.start.unix && $0.startAt < day.end.unix }) { b in
                if let p = place(b.startAt, b.endAt) { suggestionBlock(b, p) }
            }
            ForEach(vm.entries.filter { $0.effectiveEnd(now: vm.now.unix) > day.start.unix && $0.startAt < day.end.unix }) { e in
                entryBlock(e)
            }
            if let c = createDrag, let p = place(min(c.a, c.b), max(c.a, c.b)) {
                RoundedRectangle(cornerRadius: 8).fill(Theme.accent.opacity(0.12))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                    .frame(width: colW - 12, height: p.h)
                    .offset(x: colX(3) + 6, y: p.y)
                    .allowsHitTesting(false)
            }
            nowLine
        }
        .frame(width: width, height: gridH + Self.topPad + 20, alignment: .topLeading)
        .coordinateSpace(name: "day")
    }

    // MARK: Grid

    private var hourLines: some View {
        ForEach(lo...hi, id: \.self) { h in
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Theme.gridLine).frame(height: 1)
                Text(hourLabel(h)).font(Theme.mono).foregroundStyle(Theme.muted)
                    .padding(.trailing, 4).background(Theme.canvas)
                    .offset(x: 12, y: -8)
            }
            .frame(width: width, alignment: .topLeading)
            .offset(y: Self.topPad + CGFloat(h - lo) * 60 * ppm)
        }
    }

    private func hourLabel(_ h: Int) -> String {
        let d = Calendar.current.date(bySettingHour: h % 24, minute: 0, second: 0, of: day.start) ?? day.start
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("j")
        return h == 24 ? f.string(from: d) : f.string(from: d)
    }

    @ViewBuilder private var nowLine: some View {
        let t = vm.now.unix
        if t >= visibleStart && t <= visibleEnd {
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.now).frame(height: 1.5)
                Circle().fill(Theme.now).frame(width: 9, height: 9).offset(x: -5)
            }
            .frame(width: width - 56)
            .offset(x: 56, y: y(t) - 0.75)
            .allowsHitTesting(false)
        }
    }

    /// Drag on empty space in the Time entries track to create an entry.
    private var createLayer: some View {
        Color.clear
            .contentShape(Rectangle())
            .frame(width: colW, height: gridH)
            .offset(x: colX(3), y: Self.topPad)
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named("day"))
                    .onChanged { v in
                        createDrag = (snap(time(atY: v.startLocation.y)), snap(time(atY: v.location.y)))
                    }
                    .onEnded { _ in
                        if let c = createDrag { vm.createEntry(start: min(c.a, c.b), end: max(c.a, c.b)) }
                        createDrag = nil
                    }
            )
            .help("Drag to add a time entry")
    }

    private func snap(_ t: Double) -> Double { (t / vm.zoom.snap).rounded() * vm.zoom.snap }

    // MARK: Blocks

    private func isSelected(_ s: ReviewModel.Selection) -> Bool { vm.selection == s }

    private func selectionOutline(_ on: Bool, radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius + 1).stroke(on ? Theme.ink : .clear, lineWidth: 2).padding(-2)
    }

    private func eventBlock(_ ev: CalendarEventInfo, _ p: (y: CGFloat, h: CGFloat)) -> some View {
        let c = Color(hex: ev.colorHex)
        return VStack(alignment: .leading, spacing: 0) {
            Text(ev.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            if p.h >= 40 {
                Text("\(TimeFormat.clock(Date(unix: ev.startAt))) – \(TimeFormat.clock(Date(unix: ev.endAt)))")
                    .font(.system(size: 11)).lineLimit(1)
            }
        }
        .foregroundStyle(Theme.inkColor(ev.colorHex))
        .padding(.horizontal, 7).padding(.vertical, 4)
        .frame(width: colW - 12, height: p.h, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 6).fill(c.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(c.opacity(0.33)))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(selectionOutline(isSelected(.event(ev.id)), radius: 6))
        .contentShape(Rectangle())
        .onTapGesture { vm.selection = .event(ev.id) }
        .offset(x: colX(0) + 6, y: p.y)
    }

    private func activityBlock(_ seg: ActivitySegment, _ p: (y: CGFloat, h: CGFloat)) -> some View {
        let hex = seg.isPrivate ? "#ADB5BD" : app.projectColor(seg.projectId)
        let c = Color(hex: hex)
        return ZStack(alignment: .topLeading) {
            if seg.isPrivate {
                StripeFill().clipShape(RoundedRectangle(cornerRadius: 3))
            } else {
                RoundedRectangle(cornerRadius: 3).fill(c.opacity(0.18))
            }
            if p.h >= 18 {
                (Text(seg.appName).fontWeight(.semibold) + Text(" · " + (seg.title ?? seg.domain ?? "")))
                    .font(.system(size: 11)).lineLimit(1)
                    .foregroundStyle(Theme.inkColor(hex))
                    .padding(.horizontal, 7).padding(.top, 3)
            }
            if seg.isLocked {
                Image(systemName: "lock.fill").font(.system(size: 7)).foregroundStyle(Theme.inkColor(hex).opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .topTrailing).padding(4)
            }
        }
        .frame(width: colW - 12, height: p.h, alignment: .topLeading)
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(c.opacity(0.4)))
        .overlay(selectionOutline(isSelected(.activity(seg.id)), radius: 3))
        .contentShape(Rectangle())
        .onTapGesture { vm.selection = .activity(seg.id) }
        .draggable(ActivityDrag.encode(seg.activityIds)) {
            Text("\(seg.appName) · \(DurationFormat.compact(seg.duration))")
                .font(.system(size: 11, weight: .semibold)).padding(6)
                .background(RoundedRectangle(cornerRadius: 6).fill(c.opacity(0.3)))
        }
        .help("\(seg.appName) · \(seg.title ?? "") · \(TimeFormat.clock(Date(unix: seg.startAt)))–\(TimeFormat.clock(Date(unix: seg.endAt)))")
        .offset(x: colX(1) + 6, y: p.y)
    }

    private func suggestionBlock(_ b: SuggestedBlock, _ p: (y: CGFloat, h: CGFloat)) -> some View {
        let pid = vm.projectId(for: b)
        let hex = app.projectColor(pid)
        let c = Color(hex: hex)
        let ai = vm.showAITitles && vm.summaries[b.id] != nil
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 4) {
                if ai { Image(systemName: "sparkle").font(.system(size: 9)).padding(.top, 2) }
                Text(vm.title(for: b)).font(.system(size: 11, weight: .semibold)).lineLimit(p.h >= 60 ? 3 : 1)
            }
            if p.h >= 40 {
                Text(b.dominantProjectId == nil
                     ? "\(DurationFormat.compact(b.duration)) · uncategorized"
                     : "\(DurationFormat.compact(b.duration)) · \(Int((b.confidence * 100).rounded()))% match")
                    .font(.system(size: 11)).lineLimit(1)
            }
        }
        .foregroundStyle(Theme.inkColor(hex))
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(width: colW - 12, height: p.h, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8).fill(c.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(c, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(selectionOutline(isSelected(.suggested(b.id)), radius: 8))
        .contentShape(Rectangle())
        .onTapGesture { vm.selection = .suggested(b.id) }
        .offset(x: colX(2) + 6, y: p.y)
    }

    @ViewBuilder private func entryBlock(_ e: TaskEntry) -> some View {
        let id = e.id ?? 0
        let drag = edgeDrag?.id == id ? edgeDrag : nil
        let start = e.startAt + (drag?.top == true ? drag!.delta : 0)
        let end = e.effectiveEnd(now: vm.now.unix) + (drag?.top == false ? drag!.delta : 0)
        if let p = place(start, end) {
            let hex = app.projectColor(e.projectId)
            let c = Color(hex: hex)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if e.isRunning { Circle().fill(Color(hex: "#FF6B6B")).frame(width: 6, height: 6) }
                    Text(e.title).font(.system(size: 11, weight: .semibold)).lineLimit(p.h >= 60 ? 2 : 1)
                }
                if p.h >= 40 {
                    Text("\(TimeFormat.clock(Date(unix: start))) – \(e.isRunning && drag == nil ? "now" : TimeFormat.clock(Date(unix: end))) · \(DurationFormat.compact(end - start))")
                        .font(.system(size: 11)).lineLimit(1)
                }
            }
            .foregroundStyle(Theme.inkColor(hex))
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(width: colW - 12, height: p.h, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 8).fill(c.opacity(0.24)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(c))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(selectionOutline(isSelected(.entry(id)), radius: 8))
            .contentShape(Rectangle())
            .onTapGesture { vm.selection = .entry(id) }
            .overlay(alignment: .top) { edgeHandle(e, top: true) }
            .overlay(alignment: .bottom) { if !e.isRunning { edgeHandle(e, top: false) } }
            .offset(x: colX(3) + 6, y: p.y)
        }
    }

    private func edgeHandle(_ e: TaskEntry, top: Bool) -> some View {
        Color.clear
            .frame(height: 7)
            .contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("day"))
                    .onChanged { v in
                        edgeDrag = EdgeDrag(id: e.id ?? 0, top: top, delta: Double(v.translation.height / ppm) * 60)
                    }
                    .onEnded { _ in
                        guard let d = edgeDrag else { return }
                        var updated = e
                        if top {
                            updated.startAt = min(snap(e.startAt + d.delta), e.endAt - 60)
                        } else {
                            updated.endAt = max(snap(e.endAt + d.delta), e.startAt + 60)
                        }
                        edgeDrag = nil
                        vm.saveEntry(updated)
                    }
            )
    }
}

/// Gray diagonal stripes for private windows.
struct StripeFill: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(light: 0xF8F9FA, dark: 0x2A2A2F)))
            var x: CGFloat = -size.height
            while x < size.width {
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                ctx.stroke(p, with: .color(Color(light: 0xE9ECEF, dark: 0x3A3A40)), lineWidth: 4)
                x += 8
            }
        }
    }
}
