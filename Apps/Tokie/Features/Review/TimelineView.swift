import AppKit
import SwiftUI
import TokieCore

/// One day's 00–24 hourly stacked bar chart, styled after macOS Screen Time.
struct DayHourlyChart: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var vm: ReviewModel
    let dayUsage: HourlyDayUsage

    @State private var hoveredHour: Int?

    private static let plotH: CGFloat = 56
    private static let topHeadroom: CGFloat = 7
    private static let axisLabelH: CGFloat = 15
    private static let yAxisW: CGFloat = 34
    private static let otherColor = Color(light: 0xC4C4CC, dark: 0x62626C)

    private var day: DayRange { dayUsage.day }
    private var isToday: Bool { Calendar.current.isDateInToday(day.start) }
    private var isDaySelected: Bool { vm.selection == .day(day.start) }

    private var selectedHourInDay: Int? {
        if case .hour(let d, let h) = vm.selection, d == day.start { return h }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            dayHeader
            chartBody
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isDaySelected ? Theme.accentBg.opacity(0.45) : .clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isDaySelected ? Theme.accentBorder : .clear, lineWidth: 1)
        )
    }

    // MARK: Day Header

    private var dayHeader: some View {
        Button {
            vm.selection = isDaySelected ? nil : .day(day.start)
        } label: {
            HStack(spacing: 6) {
                Text("\(DateText.weekdayShort(day.start)), \(DateText.short(day.start))")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isToday ? Theme.accent : Theme.ink)
                if isToday {
                    Text("Today")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Theme.accentBg))
                }
                Spacer()
                Text(dayUsage.totalSeconds > 0 ? DurationFormat.compact(dayUsage.totalSeconds) : "0m")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(dayUsage.totalSeconds > 0 ? Theme.ink3 : Theme.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, Self.yAxisW)
    }

    // MARK: Chart

    private var chartBody: some View {
        GeometryReader { g in
            let plotW = max(120, g.size.width - Self.yAxisW)
            let slotW = plotW / 24
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    drawChart(in: &ctx, size: size, plotW: plotW, slotW: slotW)
                }
                HStack(spacing: 0) {
                    ForEach(0..<24, id: \.self) { h in
                        let bucket = dayUsage.hours[h]
                        Color.clear
                            .frame(width: slotW, height: Self.topHeadroom + Self.plotH)
                            .contentShape(Rectangle())
                            .onHover { inside in
                                if inside { hoveredHour = h } else if hoveredHour == h { hoveredHour = nil }
                            }
                            .onTapGesture {
                                let target = ReviewModel.Selection.hour(day.start, h)
                                vm.selection = (vm.selection == target) ? nil : target
                            }
                            .help(hourTooltip(bucket))
                    }
                }
                .frame(width: plotW, height: Self.topHeadroom + Self.plotH, alignment: .topLeading)
            }
        }
        .frame(height: Self.topHeadroom + Self.plotH + Self.axisLabelH)
    }

    private func drawChart(in ctx: inout GraphicsContext, size: CGSize, plotW: CGFloat, slotW: CGFloat) {
        let originY = Self.topHeadroom
        let plotH = Self.plotH
        let bottomY = originY + plotH

        // 1. Hover / selected hour column tint
        for h in 0..<24 {
            let isSel = selectedHourInDay == h
            let isHov = hoveredHour == h
            guard isSel || isHov else { continue }
            let colRect = CGRect(x: CGFloat(h) * slotW, y: originY, width: slotW, height: plotH)
            ctx.fill(Path(colRect), with: .color(isSel ? Theme.accent.opacity(0.14) : Theme.ink.opacity(0.045)))
        }

        // 2. Horizontal gridlines (0, 15m, 30m, 45m, 60m)
        for step in 0...4 {
            let y = originY + CGFloat(step) / 4 * plotH
            var p = Path()
            p.move(to: CGPoint(x: 0, y: y))
            p.addLine(to: CGPoint(x: plotW, y: y))
            ctx.stroke(p, with: .color(step == 4 ? Theme.border : Theme.gridLine), lineWidth: 1)
        }

        // 3. Vertical dashed gridlines (0, 6, 12, 18, 24)
        let dashStyle = StrokeStyle(lineWidth: 1, dash: [3, 2])
        for h in stride(from: 0, through: 24, by: 6) {
            let x = CGFloat(h) * slotW
            var p = Path()
            p.move(to: CGPoint(x: x, y: originY))
            p.addLine(to: CGPoint(x: x, y: bottomY + Self.axisLabelH - 1))
            ctx.stroke(p, with: .color(Theme.border2), style: dashStyle)
        }

        // 4. 24 stacked hourly bars
        let barW = max(4, min(22, slotW * 0.56))
        for h in 0..<24 {
            let bucket = dayUsage.hours[h]
            let segs = barSegments(for: bucket)
            let totalSegSecs = segs.reduce(0) { $0 + $1.seconds }
            guard bucket.totalSeconds > 0, totalSegSecs > 0 else { continue }

            let clamped = min(bucket.totalSeconds, 3600)
            let barH = max(2, CGFloat(clamped / 3600) * plotH)
            let barX = CGFloat(h) * slotW + (slotW - barW) / 2
            let barRect = CGRect(x: barX, y: bottomY - barH, width: barW, height: barH)
            let topRadius = min(3, barW / 3, barH / 2)
            let clipPath = topRoundedRect(barRect, radius: topRadius)

            ctx.drawLayer { barCtx in
                barCtx.clip(to: clipPath)
                var curBottom = bottomY
                for (idx, seg) in segs.enumerated() {
                    let frac = seg.seconds / totalSegSecs
                    let segH = (idx == segs.count - 1) ? max(0, curBottom - barRect.minY) : CGFloat(frac) * barH
                    let segRect = CGRect(x: barX, y: curBottom - segH, width: barW, height: segH)
                    barCtx.fill(Path(segRect), with: .color(seg.color))
                    if idx > 0 {
                        var sep = Path()
                        sep.move(to: CGPoint(x: barX, y: curBottom))
                        sep.addLine(to: CGPoint(x: barX + barW, y: curBottom))
                        barCtx.stroke(sep, with: .color(Theme.canvas), lineWidth: 0.75)
                    }
                    curBottom -= segH
                }
            }

            if selectedHourInDay == h {
                let tick = CGRect(x: barX, y: bottomY - 1, width: barW, height: 2)
                ctx.fill(Path(tick), with: .color(Theme.accent))
            }
        }

        // 5. X-axis labels (00, 06, 12, 18)
        for h in stride(from: 0, through: 18, by: 6) {
            let label = String(format: "%02d", h)
            let x = CGFloat(h) * slotW + 4
            let text = Text(label).font(.system(size: 10)).foregroundStyle(Theme.muted)
            ctx.draw(text, at: CGPoint(x: x, y: bottomY + 1), anchor: .topLeading)
        }

        // 6. Right Y-axis labels (60m, 30m, 0)
        let yLabels: [(String, CGFloat)] = [
            ("60m", originY),
            ("30m", originY + plotH * 0.5),
            ("0", bottomY),
        ]
        for (label, y) in yLabels {
            let text = Text(label).font(.system(size: 10)).foregroundStyle(Theme.muted)
            ctx.draw(text, at: CGPoint(x: plotW + 6, y: y), anchor: .leading)
        }
    }

    private struct BarSegment {
        var color: Color
        var seconds: Double
    }

    private func barSegments(for bucket: HourBucket) -> [BarSegment] {
        guard !bucket.slices.isEmpty else { return [] }
        if let focus = app.focus {
            var matched = 0.0
            var rest = 0.0
            for slice in bucket.slices {
                if slice.matches(focus) { matched += slice.seconds } else { rest += slice.seconds }
            }
            var out: [BarSegment] = []
            if matched > 0 { out.append(BarSegment(color: Color(hex: focus.colorHex), seconds: matched)) }
            if rest > 0 { out.append(BarSegment(color: Theme.track, seconds: rest)) }
            return out
        }

        // Group slices by top-level app so browser tabs roll up into their browser color in stacked bars.
        var byKey: [UsageKey: Double] = [:]
        for slice in bucket.slices {
            byKey[.app(slice.appName), default: 0] += slice.seconds
        }
        let rankOrder: ((UsageKey, Double), (UsageKey, Double)) -> Bool = { a, b in
            let ra = vm.weekRank[a.0] ?? .max
            let rb = vm.weekRank[b.0] ?? .max
            if ra != rb { return ra < rb }
            return a.0.label < b.0.label
        }

        if byKey.count <= 4 {
            return byKey.sorted(by: rankOrder).map { BarSegment(color: Color(hex: $0.key.colorHex), seconds: $0.value) }
        }

        let bySeconds = byKey.sorted { a, b in
            if a.value != b.value { return a.value > b.value }
            return rankOrder(a, b)
        }
        let top3 = bySeconds.prefix(3).sorted(by: rankOrder)
        let otherSecs = bySeconds.dropFirst(3).reduce(0.0) { $0 + $1.value }
        var out = top3.map { BarSegment(color: Color(hex: $0.key.colorHex), seconds: $0.value) }
        if otherSecs > 0 { out.append(BarSegment(color: Self.otherColor, seconds: otherSecs)) }
        return out
    }

    private func topRoundedRect(_ rect: CGRect, radius: CGFloat) -> Path {
        let r = min(radius, rect.width / 2, rect.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }

    private func hourTooltip(_ bucket: HourBucket) -> String {
        let h = bucket.hour
        let span = String(format: "%02d:00 – %02d:00", h, h + 1)
        guard bucket.totalSeconds > 0 else { return "\(span) · No activity" }
        var merged: [UsageKey: Double] = [:]
        for s in bucket.slices { merged[.app(s.appName), default: 0] += s.seconds }
        let top = merged.sorted { ($0.value, $1.key.label) > ($1.value, $0.key.label) }.prefix(3)
            .map { "\($0.key.label) \(DurationFormat.compact($0.value))" }
        let total = DurationFormat.compact(bucket.totalSeconds)
        return top.isEmpty ? "\(span) · \(total)" : "\(span) · \(total) · " + top.joined(separator: ", ")
    }
}
