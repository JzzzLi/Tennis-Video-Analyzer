import SwiftUI
import Charts
import TennisKit

struct SpeedTab: View {
    let report: AnalysisReport
    let playback: PlaybackModel
    let selected: Int?
    @Environment(\.speedUnit) private var unit
    @Environment(\.session) private var session

    var body: some View {
        if report.strokes.isEmpty {
            Card("No strokes found") { Text("Without strokes there are no speeds to show.").font(.callout).foregroundStyle(.secondary) }
        } else {
            let balls = report.strokes.filter { $0.ballSpeed != nil }, hands = report.strokes.filter { $0.peakHandSpeed > 0 }
            let isRough = !balls.isEmpty && balls.allSatisfy { $0.ballSpeedIsRough == true }
            if !balls.isEmpty || !hands.isEmpty {
                Card("At a glance") {
                    TileGrid(minimum: 118) {
                        if let v = report.summary.maxBallSpeed { StatTile(title: "Fastest ball", value: unit.number(v), unit: unit.symbol, note: name(balls.first { $0.ballSpeed == v })) }
                        if let v = Stats.mean(balls.compactMap(\.ballSpeed)), balls.count > 1 { StatTile(title: "Ball on average", value: unit.number(v), unit: unit.symbol, note: Format.count(balls.count, "stroke")) }
                        if let v = report.summary.maxHandSpeed.nonZero { StatTile(title: "Fastest hand", value: unit.number(v), unit: unit.symbol, note: name(hands.first { $0.peakHandSpeed == v })) }
                    }
                }
            }
            Card("Ball speed", subtitle: "As it leaves the racket") {
                if balls.isEmpty {
                    Text("The ball couldn't be followed after your shots. A ball that stands out from the background and 60 or more pictures a second help.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    SpeedBars(report: report, strokes: report.strokes, selected: selected, speed: \.ballSpeed)
                    Text(report.court != nil
                         ? "Measured along the ball's flight over the court, up to the bounce where it can be seen, with gravity, air and spin taken into account. ≈ marks shots of which too little was seen."
                         : "The court's lines weren't found, so these are rough: worked out from the first moments of the flight and your height.")
                        .font(.caption).foregroundStyle(.secondary)
                    if isRough, report.court == nil { Button("Mark the Court…") { session.calibrate() }.buttonStyle(QuietButtonStyle()) }
                }
            }
            if !balls.isEmpty {
                Card("Shot by shot", subtitle: "\(tapVerb) a line to see it in the video") { ShotTable(report: report, strokes: report.strokes, selected: selected) }
            }
            if report.strokes.contains(where: { $0.shot?.landing != nil }) {
                Card("Where they landed", subtitle: "The other side of the court from above, as seen from the baseline") {
                    LandingMap(report: report, strokes: report.strokes, selected: selected)
                }
            }
            Card("Hand speed", subtitle: "The hitting hand at its fastest; the racket head is about twice as fast") {
                if hands.isEmpty {
                    Text("The hitting hand was too blurred to measure in this video. Film at 120 or 240 pictures a second, in good light, to see its speed.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    SpeedBars(report: report, strokes: report.strokes, selected: selected) { $0.peakHandSpeed.nonZero }
                    if !report.cameraView.isEndOn { EmptyView() } else {
                        Text("From \(report.cameraView == .back ? "behind" : "the front") part of the swing goes along the line of sight and is estimated. The side shows it best.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            HandSpeedChart(report: report, playback: playback)
        }
    }

    private func name(_ s: StrokeResult?) -> String? { s.map { "\($0.type.displayName) \(report.number(of: $0))" } }
}

/// One bar per stroke, in the color of its kind.
struct SpeedBars: View {
    let report: AnalysisReport
    let strokes: [StrokeResult]
    let selected: Int?
    let speed: (StrokeResult) -> Double?
    @Environment(\.speedUnit) private var unit
    @Environment(\.session) private var session
    @State private var pointed: String?

    var body: some View {
        let shown = strokes.count > 24 ? strokes.filter { speed($0) != nil } : strokes
        let known = shown.compactMap(speed), top = known.max() ?? 1, average = Stats.mean(known) ?? 0
        let kinds = StrokeType.allCases.filter { t in shown.contains { $0.type == t } }
        VStack(alignment: .leading, spacing: 10) {
            AdjustableHeight(.speeds, "the chart", usual: 170) { chart(shown, top: top, average: known.count > 2 ? average : nil).frame(height: $0) }
            if kinds.count > 1 || known.count > 2 { TypeLegend(types: kinds.count > 1 ? kinds : [], dashed: known.count > 2 ? "Average \(unit.format(average))" : nil) }
        }
    }

    private func chart(_ shown: [StrokeResult], top: Double, average: Double?) -> some View {
        Chart {
            ForEach(shown) { s in
                if let v = speed(s) {
                    BarMark(x: .value("Stroke", label(s)), y: .value(unit.symbol, unit.value(v)), width: .fixed(min(22, 300 / CGFloat(max(1, shown.count)))))
                        .foregroundStyle(Theme.color(for: s.type).opacity(pointed == nil || pointed == label(s) ? 1 : 0.45))
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                        .annotation(position: .top, spacing: 3) {
                            // The best one, the chosen one and the one pointed at.
                            if v == top || s.id == selected || pointed == label(s) { Text(unit.number(v)).font(.caption.weight(.semibold)) }
                        }
                } else {
                    PointMark(x: .value("Stroke", label(s)), y: .value(unit.symbol, 0))
                        .symbolSize(0)
                        .annotation(position: .top, spacing: 1) { Text("–").font(.caption).foregroundStyle(.secondary).help("Not seen well enough") }
                }
            }
            if let average {
                RuleMark(y: .value("Average", unit.value(average)))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
            }
        }
        .chartXScale(domain: shown.map(label))
        .chartYScale(domain: 0...unit.value(top) * 1.15)
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)); AxisValueLabel() } }
        .chartXAxis { AxisMarks { AxisValueLabel() } }
        .chartYAxisLabel(unit.symbol, position: .topLeading)
        .chartXSelection(value: $pointed)
        .onChange(of: pointed) { _, new in if let new, let s = shown.first(where: { label($0) == new }), s.id != selected { Task { @MainActor in session.select(s) } } }
        .accessibilityLabel("Speed of each stroke")
    }

    private func label(_ s: StrokeResult) -> String { "\(s.type.shortName) \(report.number(of: s))" }
}

/// The hitting hand's speed through the whole video, with a line at the current moment.
struct HandSpeedChart: View {
    let report: AnalysisReport
    let playback: PlaybackModel
    @Environment(\.speedUnit) private var unit

    var body: some View {
        Card("Hand speed through the video", subtitle: "As the camera sees it. Drag to move through the video.") {
            AdjustableHeight(.overTime, "the chart", usual: 160) { height in
                Chart {
                    ForEach(report.handSpeedSeries, id: \.t) { p in
                        LineMark(x: .value("Time", p.t), y: .value(unit.symbol, unit.value(p.v)))
                            .foregroundStyle(Theme.accent)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                            .interpolationMethod(.monotone)
                    }
                    contactMarks(report)
                }
                .videoTimeAxis(report, playback)
                .chartYAxisLabel(unit.symbol, position: .topLeading)
                .frame(height: height)
            }
        }
    }
}

/// A small tick at the top of a chart for each hit.
@ChartContentBuilder func contactMarks(_ report: AnalysisReport) -> some ChartContent {
    ForEach(report.strokes) { s in
        RuleMark(x: .value("Hit", s.contactTime))
            .foregroundStyle(Theme.color(for: s.type).opacity(0.55))
            .lineStyle(StrokeStyle(lineWidth: 1))
            .annotation(position: .top, spacing: 0) { if report.strokes.count <= 14 { Text(s.type.shortName).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary) } }
    }
}

extension View {
    /// Charts over the time of the video look alike and can be dragged.
    func videoTimeAxis(_ report: AnalysisReport, _ playback: PlaybackModel) -> some View {
        let duration = max(1, report.video.duration)
        return chartXScale(domain: 0...duration)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { v in
                    let t = v.as(Double.self) ?? 0
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    // The last one ends at the edge of the chart instead of being cut off there.
                    AxisValueLabel(anchor: t > 0.94 * duration ? .topTrailing : t < 0.06 * duration ? .topLeading : .top) {
                        Text(duration > 90 ? String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) : t == t.rounded() ? "\(Int(t)) s" : String(format: "%.1f s", t))
                    }
                }
            }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)); AxisValueLabel() } }
            .chartOverlay { ChartPlayhead(playback: playback, proxy: $0) }
    }
}

/// The line that marks the current moment of the video on a chart over time; drag it to move through the
/// video. A view of its own, so playing the video doesn't redraw the whole chart.
struct ChartPlayhead: View {
    let playback: PlaybackModel
    let proxy: ChartProxy

    var body: some View {
        GeometryReader { geo in
            if let anchor = proxy.plotFrame {
                let plot = geo[anchor]
                ZStack(alignment: .topLeading) {
                    Color.clear.contentShape(Rectangle())
                    if let x = proxy.position(forX: playback.time) {
                        Capsule().fill(Color.primary.opacity(0.75))
                            .frame(width: 2)
                            .offset(x: min(max(0, x), plot.width) - 1)
                    }
                }
                .frame(width: plot.width, height: plot.height)
                .offset(x: plot.minX, y: plot.minY)
                .gesture(DragGesture(minimumDistance: 3).onChanged { v in
                    guard v.translation.width.magnitude > v.translation.height.magnitude,
                          let t: Double = proxy.value(atX: v.location.x) else { return }
                    playback.pause()
                    playback.seek(to: t)
                })
            }
        }
    }
}
