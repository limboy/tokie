import AppKit
import SwiftUI
import TokieCore

/// Single Mac activity track for one day. With a sidebar focus, only matching activity keeps its color and label.
struct DayTimeline: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel
    let day: DayRange
    let width: CGFloat

    static let gutter: CGFloat = 64
    static let topPad: CGFloat = 10

    private var ppm: CGFloat { vm.zoom.ppm }
    private var lo: Int { vm.hourRange.lowerBound }
    private var hi: Int { vm.hourRange.upperBound }
    private var visibleStart: Double { day.start.unix + Double(lo) * 3600 }
    private var visibleEnd: Double { day.start.unix + Double(hi) * 3600 }
    private var activityWidth: CGFloat { max(240, width - Self.gutter) }
    private var gridH: CGFloat { CGFloat(hi - lo) * 60 * ppm }

    private func y(_ t: Double) -> CGFloat { CGFloat((t - visibleStart) / 60) * ppm + Self.topPad }

    private func place(_ s: Double, _ e: Double) -> (y: CGFloat, h: CGFloat)? {
        let s2 = max(s, visibleStart), e2 = min(e, visibleEnd)
        guard e2 > s2 else { return nil }
        return (y(s2), max(3, CGFloat((e2 - s2) / 60) * ppm - 2))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle()).onTapGesture { vm.selection = nil }
            hourLines
            ForEach(vm.segments.filter { $0.endAt > day.start.unix && $0.startAt < day.end.unix }) { seg in
                if let p = place(seg.startAt, seg.endAt) { activityBlock(seg, p) }
            }
            nowLine
        }
        .frame(width: width, height: gridH + Self.topPad + 20, alignment: .topLeading)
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
        return f.string(from: d)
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

    // MARK: Blocks

    private func isSelected(_ s: ReviewModel.Selection) -> Bool { vm.selection == s }

    private func selectionOutline(_ on: Bool, radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius + 1).stroke(on ? Theme.ink : .clear, lineWidth: 2).padding(-2)
    }

    private func activityBlock(_ seg: ActivitySegment, _ p: (y: CGFloat, h: CGFloat)) -> some View {
        let dimmed = app.focus.map { !seg.matches($0) } ?? false
        let hex = seg.isPrivate ? "#ADB5BD" : seg.key.colorHex
        let c = Color(hex: hex)
        let detail = seg.isPrivate ? PrivacyConstants.privateTitle : (seg.title ?? seg.domain ?? "")
        return ZStack(alignment: .topLeading) {
            if seg.isPrivate && !dimmed {
                StripeFill().clipShape(RoundedRectangle(cornerRadius: 3))
            } else {
                RoundedRectangle(cornerRadius: 3).fill(dimmed ? Theme.track : c.opacity(0.18))
            }
            if p.h >= 18 && !dimmed {
                (Text(seg.key.isSite ? seg.key.label : seg.appName).fontWeight(.semibold) + Text(detail.isEmpty ? "" : " · " + detail))
                    .font(.system(size: 11)).lineLimit(1)
                    .foregroundStyle(Theme.inkColor(hex))
                    .padding(.horizontal, 7).padding(.top, 3)
            }
        }
        .frame(width: activityWidth - 12, height: p.h, alignment: .topLeading)
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(dimmed ? .clear : c.opacity(0.4)))
        .overlay(selectionOutline(isSelected(.activity(seg.id)), radius: 3))
        .contentShape(Rectangle())
        .onTapGesture { vm.selection = .activity(seg.id) }
        .help("\(seg.appName) · \(detail) · \(TimeFormat.clock(Date(unix: seg.startAt)))–\(TimeFormat.clock(Date(unix: seg.endAt)))")
        .offset(x: Self.gutter + 6, y: p.y)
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
