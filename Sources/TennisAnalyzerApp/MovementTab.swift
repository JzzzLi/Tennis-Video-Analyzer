import SwiftUI
import Charts
import TennisKit

struct MovementTab: View {
    let report: AnalysisReport
    let playback: PlaybackModel
    @Environment(\.speedUnit) private var unit
    @Environment(\.session) private var session

    var body: some View {
        let m = report.movement, distance = Format.distance(m.distanceMeters, unit)
        Card("At a glance", subtitle: m.splitStepRate == nil ? nil : "A split step is a small hop just as your opponent hits. It makes the first step to the ball quicker.") {
            TileGrid(minimum: 118) {
                StatTile(title: "Distance run", value: distance.number, unit: distance.unit)
                StatTile(title: "Fastest", value: m.maxSpeed.nonZero.map(unit.number) ?? "–", unit: unit.symbol)
                StatTile(title: "While moving", value: m.averageMovingSpeed.nonZero.map(unit.number) ?? "–", unit: "\(unit.symbol) on average")
                if let r = m.splitStepRate { StatTile(title: "Split steps", value: "\(Int((r * 100).rounded()))", unit: "% of strokes") }
            }
        }
        Card("Running speed", subtitle: m.speedParts.count > 1 ? "Drag to move through the video. The line stops where you can't be seen well enough." : "Drag to move through the video") {
            AdjustableHeight(.overTime, "the chart", usual: 160) { height in
                Chart {
                    ForEach(Array(m.speedParts.enumerated()), id: \.offset) { i, part in
                        ForEach(part, id: \.t) { p in
                            LineMark(x: .value("Time", p.t), y: .value(unit.symbol, unit.value(p.v)), series: .value("Part", i))
                                .foregroundStyle(Theme.accent)
                                .lineStyle(StrokeStyle(lineWidth: 2))
                                .interpolationMethod(.monotone)
                        }
                    }
                    contactMarks(report)
                }
                .videoTimeAxis(report, playback)
                .chartYAxisLabel(unit.symbol, position: .topLeading)
                .frame(height: height)
            }
        }
        if m.method == "court", !m.courtPositions.isEmpty {
            Card(session.isModel ? "On the court" : "Where you moved", subtitle: "\(session.isModel ? "The player’s" : "Your") half of the court from above, with the net at the top") {
                CourtMap(positions: m.courtPositions)
            }
        } else if !session.isFixed {
            Card("See where you moved", subtitle: "Mark four points where the lines meet, and the app shows your way on the court, exact distances, and where your serves land.") {
                Button("Mark the Court…") { session.calibrate() }.buttonStyle(AccentButtonStyle())
            }
        }
    }
}

/// The near half of the court (from behind the baseline to the net) with the player's path.
struct CourtMap: View {
    let positions: [Vec2]

    var body: some View {
        // Court frame: x across (0 = centre), y from the near baseline (0) to the net (11.885). Behind the
        // baseline as much as is needed.
        let xr = (-6.4)...6.4, yr = min(-2.2, max(-6, (positions.map(\.y).min() ?? 0) - 1.4))...12.4
        AdjustableHeight(.court, "the court", usual: 340, aspect: (xr.upperBound - xr.lowerBound) / (yr.upperBound - yr.lowerBound)) { drawing(xr, yr).frame(height: $0) }
    }

    private func drawing(_ xr: ClosedRange<Double>, _ yr: ClosedRange<Double>) -> some View {
        Canvas { ctx, size in
            let s = min(size.width / (xr.upperBound - xr.lowerBound), size.height / (yr.upperBound - yr.lowerBound))
            let ox = size.width / 2, oy = size.height + yr.lowerBound * s
            func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: ox + x * s, y: oy - y * s) }

            ctx.fill(Path(CGRect(x: pt(-5.485, 0).x, y: pt(0, 11.885).y, width: 10.97 * s, height: 11.885 * s)), with: .color(Theme.court))
            var lines = Path()
            for x in [-5.485, -4.115, 4.115, 5.485] { lines.move(to: pt(x, 0)); lines.addLine(to: pt(x, 11.885)) }
            lines.move(to: pt(-5.485, 0)); lines.addLine(to: pt(5.485, 0))
            lines.move(to: pt(-4.115, 5.485)); lines.addLine(to: pt(4.115, 5.485))
            lines.move(to: pt(0, 5.485)); lines.addLine(to: pt(0, 11.885))
            lines.move(to: pt(0, 0)); lines.addLine(to: pt(0, 0.2))
            ctx.stroke(lines, with: .color(.white.opacity(0.9)), lineWidth: 1.2)
            var net = Path(); net.move(to: pt(-6.2, 11.885)); net.addLine(to: pt(6.2, 11.885))
            ctx.stroke(net, with: .color(.primary.opacity(0.7)), lineWidth: 3)

            let points = positions.map { pt($0.x.clamped(to: -6.4...6.4), $0.y.clamped(to: yr)) }
            var path = Path()
            path.addLines(points)
            ctx.stroke(path, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
            ctx.stroke(path, with: .color(Theme.ball), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            for (p, name, dx) in [(points.first, "Start", -1.0), (points.last, "End", 1.0)] {
                guard let p else { continue }
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(.black))
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)), with: .color(Theme.ball))
                // Next to the point, on a dark label that reads on the court as well as beside it.
                let label = ctx.resolve(Text(name).font(.caption.weight(.semibold)).foregroundStyle(.white)), size = label.measure(in: CGSize(width: 100, height: 40))
                let middle = CGPoint(x: p.x + dx * (14 + size.width / 2), y: p.y + 14)
                ctx.fill(Path(roundedRect: CGRect(x: middle.x - size.width / 2 - 6, y: middle.y - size.height / 2 - 2, width: size.width + 12, height: size.height + 4), cornerRadius: size.height / 2 + 2), with: .color(.black.opacity(0.65)))
                ctx.draw(label, at: middle)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel("Map of your half of the court with the way you moved")
    }
}
