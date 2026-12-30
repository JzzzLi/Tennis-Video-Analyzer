import SwiftUI
import TennisKit

/// Everything about the serves of a session: all of them together, one by one, and what they have in common.
struct ServeTab: View {
    let report: AnalysisReport
    let selected: StrokeResult?
    @Environment(\.session) private var session
    @Environment(\.speedUnit) private var unit

    var body: some View {
        if let summary = ServeSummary(report.strokes) {
            let serve = selected ?? summary.best, several = summary.serves.count > 1
            if several {
                numbers(summary)
                if !session.isModel { FocusCard(report: report, points: QualityScorer.workPoints(summary.serves, limit: 4)) }
                SectionTitle("Serve by serve").padding(.top, 10)
                StrokePicker(report: report, strokes: summary.serves, selected: serve.id)
            }
            StrokeHeader(report: report, stroke: serve)
            ShotCard(report: report, stroke: serve)
            if !several, !session.isModel { FocusCard(report: report, points: QualityScorer.focusPoints(of: serve, limit: 3), isAverage: false) }
            MarkHint()
            ForEach(serve.keyMoments) { MomentCard(report: report, stroke: serve, moment: $0) }
            MeasuredNote(report: report, stroke: serve)
            SectionTitle(several ? "Toss, rhythm and repeatability" : "Toss and rhythm").padding(.top, 10)
            TossCard(report: report, serves: summary.serves, selected: serve)
            RhythmCard(report: report, serves: summary.serves, selected: serve)
            if several { RepeatabilityCard(report: report, summary: summary, selected: serve.id) }
            if several { speeds(summary, serve) }
            LandingCard(report: report, summary: summary, selected: serve.id)
        } else {
            Card("No serves in this video") { Text("Serves show up here as soon as a video contains some.").font(.callout).foregroundStyle(.secondary) }
        }
    }

    private func numbers(_ s: ServeSummary) -> some View {
        Card("\(s.serves.count) serves") {
            TileGrid(minimum: 112) {
                StatTile(title: "Average score", value: "\(Int(s.averageScore.rounded()))", unit: "of 100", note: "Best: \(Int(s.best.score.rounded())), serve \(report.number(of: s.best))")
                if let v = s.topSpeed { StatTile(title: "Fastest", value: unit.number(v), unit: unit.symbol, note: s.averageSpeed.map { "Average \(unit.number($0))" }) }
                if let v = s.steadiness { StatTile(title: "Repeatability", value: "\(Int(v.rounded()))", unit: "of 100", note: ServeSummary.word(for: v)) }
                if s.landingsKnown > 0 {
                    let unclear = s.serves.count - s.landingsKnown
                    StatTile(title: "In the box", value: "\(s.landingsIn)", unit: "of \(s.landingsKnown)", note: unclear > 0 ? "\(unclear) not clear" : nil)
                }
            }
        }
    }

    @ViewBuilder private func speeds(_ s: ServeSummary, _ serve: StrokeResult) -> some View {
        let balls = s.serves.contains { $0.ballSpeed != nil }
        if balls || s.serves.contains(where: { $0.peakHandSpeed > 0 }) {
            Card(balls ? "Serve speed" : "Hand speed", subtitle: balls ? "As the ball leaves the racket" : "The ball couldn't be followed after the hit, so this is your hand at its fastest") {
                SpeedBars(report: report, strokes: s.serves, selected: serve.id) { balls ? $0.ballSpeed : $0.peakHandSpeed.nonZero }
            }
        }
    }
}

// MARK: - The toss

/// The ball's way from the hand to the racket on every serve, with the player at the hit and the target.
struct TossCard: View {
    let report: AnalysisReport
    let serves: [StrokeResult]
    let selected: StrokeResult
    @Environment(\.speedUnit) private var unit
    @Environment(\.session) private var session

    private var seen: [StrokeResult] { serves.filter { ($0.serve?.tossPath.count ?? 0) > 3 } }

    var body: some View {
        Card(session.isModel ? "The toss" : "Your toss", subtitle: "The ball's way from the hand to the racket\(serves.count > 1 ? ", serve \(report.number(of: selected)) in color" : "")") {
            if let detail = selected.serve, !(seen.isEmpty && detail.contactPoint == nil) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 20) {
                        AdjustableHeight(.toss, "the drawing", usual: 350) { diagram(detail).frame(width: (236 * $0 / 350).rounded(), height: $0) }.fixedSize()
                        VStack(alignment: .leading, spacing: 18) {
                            facts(detail)
                            VStack(alignment: .leading, spacing: 6) { legend(detail) }
                        }
                        .frame(minWidth: 185, idealWidth: 185, maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        AdjustableHeight(.toss, "the drawing", usual: 350) { diagram(detail).frame(height: $0) }
                        FlowRow(spacing: 14) { legend(detail) }
                        facts(detail)
                    }
                }
            } else {
                Text("The ball couldn't be followed during the toss. It has to stand out from what is behind it: a dark fence or trees work better than a bright sky. Leave some room above you in the picture, too.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func diagram(_ detail: ServeDetail) -> some View { TossDiagram(report: report, serves: seen, selected: selected, detail: detail) }

    /// This toss in numbers, next to what professionals of the same height do.
    private func facts(_ detail: ServeDetail) -> some View {
        let pro = ServeSummary.professionalToss, side = detail.netDirection != 0
        let rows: [(name: String, key: MetricKey, pro: Double)] = [
            ("Highest point", .tossPeak, pro.peak), ("Falls", .tossDrop, pro.peak - pro.contact), ("Hit at", .ballContactHeight, pro.contact),
            side ? ("In front of foot", .tossInFront, pro.ahead) : ("Beside foot", .tossSide, pro.side),
        ]
        func text(_ key: MetricKey, _ v: Double) -> String { key.format(v, height: report.heightMeters, speed: unit) }
        return Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 7) {
            GridRow {
                Text("")
                Text(session.isModel ? "Here" : "You").gridColumnAlignment(.trailing)
                Text("Pros").gridColumnAlignment(.trailing)
            }
            .font(.caption).foregroundStyle(.secondary)
            ForEach(rows, id: \.name) { row in
                GridRow {
                    Text(row.name).foregroundStyle(.secondary)
                    Text(selected.metric(row.key).map { text(row.key, $0.value) } ?? "–").fontWeight(.semibold)
                    Text(text(row.key, row.pro)).foregroundStyle(.secondary)
                }
                .font(.callout).monospacedDigit().lineLimit(1)
            }
        }
    }

    @ViewBuilder private func legend(_ detail: ServeDetail) -> some View {
        Group {
            HStack(spacing: 6) { Capsule().fill(Theme.color(for: .serve)).frame(width: 16, height: 3); Text("Serve \(report.number(of: selected))") }
            if seen.contains(where: { $0.id != selected.id }) { HStack(spacing: 6) { Capsule().fill(Theme.quiet).frame(width: 16, height: 1.5); Text("Other serves") } }
            HStack(spacing: 6) { RoundedRectangle(cornerRadius: 3).fill(Theme.good.opacity(0.25)).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Theme.good, lineWidth: 1)).frame(width: 16, height: 11); Text("Target for the hit") }
            HStack(spacing: 6) { Circle().strokeBorder(Color.primary.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [2.5, 2])).frame(width: 16, height: 11); Text("Where pros hit it") }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

private struct TossDiagram: View {
    let report: AnalysisReport
    let serves: [StrokeResult]
    let selected: StrokeResult
    let detail: ServeDetail
    @Environment(\.speedUnit) private var unit

    var body: some View {
        let side = detail.netDirection != 0
        // The net is drawn at the right. From behind and in front the picture stays as it was filmed.
        let mirror = side ? detail.netDirection : 1
        let figure = report.nearestSkeleton(to: selected.contactTime, within: 0.12)
        let height = report.heightMeters
        Canvas { ctx, size in
            // Body heights, seen from the ground below the front foot.
            func place(_ d: ServeDetail, _ p: Vec2) -> CGPoint { let r = d.relative(p); return CGPoint(x: r.x * mirror, y: r.y) }
            let paths = serves.compactMap { s in s.serve.map { d in (id: s.id, points: d.tossPath.map { place(d, $0) }, hit: d.contactPoint.map { place(d, $0) }) } }
            let top = max(2.0, ServeSummary.professionalToss.peak + 0.1, (paths.flatMap(\.points).map(\.y).max() ?? 0) + 0.12)
            let ground = size.height - 24, k = (ground - 6) / top
            // What matters lies between the back foot and a stride in front of the front foot.
            let center = side ? 0.05 : 0
            func at(_ p: CGPoint) -> CGPoint { CGPoint(x: 17 + size.width / 2 + (p.x - center) * k, y: ground - p.y * k) }

            // Heights in meters or feet.
            let step = unit == .mph ? 2 * 0.3048 : 1.0
            var mark = 0.0
            while mark / height <= top {
                let y = ground - mark / height * k
                var line = Path(); line.move(to: CGPoint(x: 34, y: y)); line.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(line, with: .color(.primary.opacity(mark == 0 ? 0.45 : 0.10)), lineWidth: mark == 0 ? 1.5 : 1)
                ctx.draw(Text(unit == .mph ? "\(Int((mark / 0.3048).rounded())) ft" : "\(Int(mark)) m").font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: 28, y: y), anchor: .trailing)
                mark += step
            }

            // The target, placed so that the hit lies in it exactly if the measured value does.
            let gauge = QualityScorer.gauge(for: side ? .tossInFront : .tossSide, type: .serve), high = QualityScorer.gauge(for: .ballContactHeight, type: .serve)
            let own = paths.first { $0.id == selected.id }?.hit ?? detail.contactPoint.map { place(detail, $0) }
            let measured = selected.metric(side ? .tossInFront : .tossSide)?.value, tall = selected.metric(.ballContactHeight)?.value
            // On a diagonal the way into the court looks shorter than it is.
            let shrink = side ? (report.cameraView.isDiagonal ? 0.7 : 1) : detail.hittingDirection
            func across(_ v: Double) -> Double { own.flatMap { o in measured.map { o.x + (v - $0) * shrink } } ?? v * shrink }
            func up(_ v: Double) -> Double { own.flatMap { o in tall.map { o.y + v - $0 } } ?? v }
            let pro = ServeSummary.professionalToss
            if let gauge, let high {
                let a = at(CGPoint(x: across(gauge.target.lowerBound), y: up(high.target.lowerBound))), b = at(CGPoint(x: across(gauge.target.upperBound), y: up(high.target.upperBound)))
                let zone = Path(roundedRect: CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)), cornerRadius: 6)
                ctx.fill(zone, with: .color(Theme.good.opacity(0.13)))
                ctx.stroke(zone, with: .color(Theme.good.opacity(0.75)), lineWidth: 1)
            }

            // The player at the hit.
            if let figure { draw(figure, ctx: &ctx, k: k) { at(place(detail, $0)) } }
            var foot = Path(); foot.move(to: at(.zero)); foot.addLine(to: CGPoint(x: at(.zero).x, y: ground + 5))
            ctx.stroke(foot, with: .color(.primary.opacity(0.6)), lineWidth: 1.5)
            ctx.draw(Text("Front foot").font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: at(.zero).x, y: ground + 14))
            if side { ctx.draw(Text("Net ›").font(.caption2.weight(.semibold)).foregroundStyle(.secondary), at: CGPoint(x: size.width - 2, y: ground + 14), anchor: .trailing) }

            // The others first, the chosen one on top.
            let color = Theme.color(for: .serve)
            for path in paths.filter({ $0.id != selected.id }) + paths.filter({ $0.id == selected.id }) {
                let on = path.id == selected.id
                var line = Path(); line.addLines(path.points.map(at))
                if on { ctx.stroke(line, with: .color(Theme.surface), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)) }
                ctx.stroke(line, with: .color(on ? color : Theme.quiet.opacity(0.75)), style: StrokeStyle(lineWidth: on ? 2.5 : 1.3, lineCap: .round, lineJoin: .round))
                if let hit = path.hit { dot(ctx, at(hit), on ? 5.5 : 3.5, on ? color : Theme.quiet) }
            }
            if let own, !paths.contains(where: { $0.id == selected.id }) { dot(ctx, at(own), 5.5, color) }

            // Where professionals hit it, and how high they throw.
            let ring = at(CGPoint(x: across(side ? pro.ahead : pro.side), y: up(pro.contact)))
            ctx.stroke(Path(ellipseIn: CGRect(x: ring.x - 7, y: ring.y - 7, width: 14, height: 14)), with: .color(.primary.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2.5]))
            let peak = ground - pro.peak * k
            var line = Path(); line.move(to: CGPoint(x: 34, y: peak)); line.addLine(to: CGPoint(x: size.width, y: peak))
            ctx.stroke(line, with: .color(.primary.opacity(0.45)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
            ctx.draw(Text("Pros").font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: size.width - 2, y: peak - 8), anchor: .trailing)
        }
        .accessibilityLabel("Drawing of the ball's way during the toss, next to the player at the hit")
    }

    private func dot(_ ctx: GraphicsContext, _ p: CGPoint, _ r: CGFloat, _ color: Color) {
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - r - 2, y: p.y - r - 2, width: 2 * r + 4, height: 2 * r + 4)), with: .color(Theme.surface))
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
    }

    /// A quiet figure from the landmarks: `k` = points per body height.
    private func draw(_ s: Skeleton, ctx: inout GraphicsContext, k: CGFloat, at: (Vec2) -> CGPoint) {
        let color = Color.primary
        // See-through as a whole, so that its parts don't add up where they overlap.
        var whole = ctx
        whole.opacity = 0.2
        whole.drawLayer { layer in
            func limb(_ joints: [Joint], _ width: Double) {
                let points = joints.compactMap { s[$0] }.map(at)
                guard points.count > 1 else { return }
                var path = Path(); path.addLines(points)
                layer.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width * k, lineCap: .round, lineJoin: .round))
            }
            for side in Side.allCases {
                limb([.hip(side), .knee(side), .ankle(side)], 0.062)
                limb([.shoulder(side), .elbow(side), .wrist(side)], 0.045)
            }
            let torso = [Joint.leftShoulder, .rightShoulder, .rightHip, .leftHip].compactMap { s[$0] }.map(at)
            if torso.count == 4 {
                var path = Path(); path.addLines(torso); path.closeSubpath()
                layer.fill(path, with: .color(color))
                layer.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 0.055 * k, lineJoin: .round))
            }
            let face = [Joint.nose, .leftEye, .rightEye, .leftEar, .rightEar].compactMap { s[$0] }
            if !face.isEmpty {
                let middle = at(Vec2(face.map(\.x).reduce(0, +) / Double(face.count), face.map(\.y).reduce(0, +) / Double(face.count))), r = 0.062 * k
                layer.fill(Path(ellipseIn: CGRect(x: middle.x - r, y: middle.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
            }
        }
    }
}

// MARK: - Rhythm

/// When things happen before the hit, one line per serve.
private struct RhythmCard: View {
    let report: AnalysisReport
    let serves: [StrokeResult]
    let selected: StrokeResult
    @Environment(\.session) private var session

    private enum Mark: String, CaseIterable {
        case release = "Ball leaves the hand", load = "Deepest knee bend", peak = "Ball at its highest", drop = "Racket drop"

        func path(at p: CGPoint, _ r: CGFloat) -> Path {
            switch self {
            case .release: return Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            case .drop: return Path(roundedRect: CGRect(x: p.x - r * 0.9, y: p.y - r * 0.9, width: 1.8 * r, height: 1.8 * r), cornerRadius: 1)
            case .load, .peak:
                let corners = self == .load ? [(0.0, -1.3), (1.3, 0.0), (0.0, 1.3), (-1.3, 0.0)] : [(0.0, -1.2), (1.15, 0.85), (-1.15, 0.85)]
                var path = Path()
                path.addLines(corners.map { CGPoint(x: p.x + $0.0 * r, y: p.y + $0.1 * r) })
                path.closeSubpath()
                return path
            }
        }
    }
    private struct Row: Identifiable { var id: String; var rhythm: ServeSummary.Rhythm; var stroke: StrokeResult?; var strong = false }

    private var rows: [Row] {
        let slow = report.settings.slowMotionFactor
        let all = serves.compactMap { s in ServeSummary.rhythm(of: s, slowMotion: slow).map { (stroke: s, rhythm: $0) } }
        guard !all.isEmpty else { return [] }
        var rows = [Row(id: "Professionals", rhythm: ServeSummary.professionalRhythm)]
        if all.count > 1, let mean = ServeSummary.averageRhythm(all.map(\.rhythm)) { rows.append(Row(id: "Average", rhythm: mean)) }
        // A long practice would fill the page: then only the chosen serve.
        for (stroke, rhythm) in all where all.count <= 10 || stroke.id == selected.id {
            rows.append(Row(id: "Serve \(report.number(of: stroke))", rhythm: rhythm, stroke: stroke, strong: stroke.id == selected.id))
        }
        return rows
    }

    var body: some View {
        let rows = rows
        if !rows.isEmpty {
            let longest = rows.flatMap { marks($0.rhythm).map(\.time) }.max() ?? 1
            let span = max(1.1, (longest * 10 + 0.5).rounded(.up) / 10)
            Card("Rhythm", subtitle: "Seconds before the hit. What matters most is that it is the same every time.") {
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        HStack(spacing: 8) {
                            Text(row.id).font(.callout.weight(row.strong ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8).frame(width: 92, alignment: .leading)
                            Canvas { ctx, size in track(ctx, size, row, span) }
                        }
                        .frame(height: 28)
                        .contentShape(Rectangle())
                        .onTapGesture { if let stroke = row.stroke { session.select(stroke) } }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(row.id): " + marks(row.rhythm).map { "\($0.mark.rawValue.lowercased()) \(String(format: "%.2f", $0.time)) seconds before the hit" }.joined(separator: ", "))
                    }
                    HStack(spacing: 8) {
                        Color.clear.frame(width: 92)
                        Canvas { ctx, size in
                            for t in times(span) {
                                ctx.draw(Text(t == 0 ? "Hit" : String(format: "%g", t)).font(.caption).foregroundStyle(.secondary), at: CGPoint(x: x(t, span, size.width), y: size.height / 2 + 1))
                            }
                        }
                    }
                    .frame(height: 20)
                    .accessibilityHidden(true)
                }
                FlowRow(spacing: 14) {
                    ForEach(Mark.allCases, id: \.self) { m in
                        HStack(spacing: 5) {
                            m.path(at: CGPoint(x: 6, y: 6), 4.2).fill(.secondary).frame(width: 12, height: 12)
                            Text(m.rawValue)
                        }
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func times(_ span: Double) -> [Double] { Array(stride(from: 0, through: span, by: span > 1.6 ? 0.5 : 0.25)) }

    private func x(_ t: Double, _ span: Double, _ width: CGFloat) -> CGFloat { 8 + (1 - t / span) * (width - 22) }

    private func track(_ ctx: GraphicsContext, _ size: CGSize, _ row: Row, _ span: Double) {
        let y = size.height / 2, color = row.strong ? Theme.color(for: .serve) : Theme.quiet
        for t in times(span) {
            var line = Path(); line.move(to: CGPoint(x: x(t, span, size.width), y: 0)); line.addLine(to: CGPoint(x: x(t, span, size.width), y: size.height))
            ctx.stroke(line, with: .color(.primary.opacity(t == 0 ? 0.55 : 0.10)), lineWidth: t == 0 ? 1.5 : 1)
        }
        let all = marks(row.rhythm)
        var line = Path(); line.move(to: CGPoint(x: x(all.map(\.time).max() ?? 0, span, size.width), y: y)); line.addLine(to: CGPoint(x: x(0, span, size.width), y: y))
        ctx.stroke(line, with: .color(color.opacity(row.strong ? 0.75 : 0.45)), style: StrokeStyle(lineWidth: row.strong ? 3 : 2, lineCap: .round))
        for m in all {
            // The ball is often at its highest just as the knees are bent or the racket drops: then it goes above
            // the line and the other mark below.
            let here = x(m.time, span, size.width)
            let near = all.contains { ($0.mark == .peak) != (m.mark == .peak) && abs(x($0.time, span, size.width) - here) < 11 }
            let shape = m.mark.path(at: CGPoint(x: here, y: y + (near ? (m.mark == .peak ? -5.5 : 5.5) : 0)), row.strong ? 5.2 : 4.2)
            // A thin gap keeps marks apart that fall on each other.
            ctx.stroke(shape, with: .color(Theme.surface), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
            ctx.fill(shape, with: .color(color))
        }
    }

    private func marks(_ r: ServeSummary.Rhythm) -> [(mark: Mark, time: Double)] {
        [(.release, r.release), (.load, Optional(r.load)), (.peak, r.ballPeak), (.drop, r.drop)].compactMap { m, t in t.map { (m, $0) } }
    }
}

// MARK: - Repeatability

/// How far the serves lie apart in what should be the same every time.
private struct RepeatabilityCard: View {
    let report: AnalysisReport
    let summary: ServeSummary
    let selected: Int
    @Environment(\.session) private var session
    @Environment(\.speedUnit) private var unit

    var body: some View {
        let serve = summary.serves.first { $0.id == selected }
        Card("Repeatability", subtitle: summary.spreads.isEmpty ? nil : "One dot per serve, the line is your average. The closer together, the more you can rely on your serve. \(tapVerb) a name to see in the video what is measured.") {
            if summary.spreads.isEmpty {
                Text("From three serves on you see here how alike they are.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(summary.spreads) { s in
                let shown = serve.flatMap { report.highlight(s.key, of: $0) == nil ? nil : $0 }
                Button { if let shown { session.mark(shown, s.key) } } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            name(s, isLink: shown != nil).frame(width: 172, alignment: .leading)
                            strip(s).frame(minWidth: 130, idealWidth: 130, maxWidth: .infinity)
                            numbers(s).frame(width: 78, alignment: .trailing)
                        }
                        VStack(spacing: 2) {
                            HStack(spacing: 8) { name(s, isLink: shown != nil); Spacer(minLength: 0); numbers(s) }
                            strip(s)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .allowsHitTesting(shown != nil)
                .findable("spread \(s.id)")
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func name(_ s: ServeSummary.Spread, isLink: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Text(s.key.displayName).font(.callout).lineLimit(1).minimumScaleFactor(0.8)
                if isLink { Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary) }
            }
            HStack(spacing: 4) {
                CheckIcon(score: s.steadiness >= 45 ? (s.steadiness >= 75 ? 100 : 50) : 0).font(.caption2).accessibilityHidden(true)
                Text(ServeSummary.word(for: s.steadiness)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func numbers(_ s: ServeSummary.Spread) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(s.key.format(s.average, height: report.heightMeters, speed: unit)).font(.callout.weight(.semibold))
            Text("± \(s.key.formatSpread(s.deviation, height: report.heightMeters, speed: unit))").font(.caption).foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .lineLimit(1)
    }

    private func strip(_ s: ServeSummary.Spread) -> some View {
        GeometryReader { g in
            let w = g.size.width, y = g.size.height / 2
            let x = { (v: Double) -> CGFloat in (0.5 + 0.5 * (v - s.average) / max(1e-9, s.reach)).clamped(to: 0...1) * (w - 12) + 6 }
            Capsule().fill(Color.primary.opacity(0.08)).frame(height: 6).position(x: w / 2, y: y)
            Rectangle().fill(Color.primary.opacity(0.55)).frame(width: 1.5, height: 20).position(x: x(s.average), y: y)
            ForEach(s.values.filter { $0.id != selected } + s.values.filter { $0.id == selected }) { v in
                Circle().fill(v.id == selected ? Theme.color(for: .serve) : Theme.quiet)
                    .overlay(Circle().stroke(Theme.surface, lineWidth: 1.5))
                    .frame(width: 11, height: 11)
                    .position(x: x(v.value), y: y)
                    .help(report.strokes.first { $0.id == v.id }.map { "Serve \(report.number(of: $0)): \(s.key.format(v.value, height: report.heightMeters, speed: unit))" } ?? "")
            }
        }
        .frame(height: 26)
    }
}

// MARK: - Where they land

/// The far side of the court with the places where the serves came down.
private struct LandingCard: View {
    let report: AnalysisReport
    let summary: ServeSummary
    let selected: Int
    @Environment(\.session) private var session

    private var landed: [(serve: StrokeResult, spot: Vec2)] { summary.serves.compactMap { s in s.serve?.landing.map { (s, $0) } } }

    var body: some View {
        let landed = landed
        if !landed.isEmpty {
            Card("Where they landed", subtitle: "The other side of the court from above, as seen from the baseline") {
                AdjustableHeight(.landing, "the court", usual: 260, aspect: 0.9) { height in
                    Canvas { ctx, size in draw(ctx, size, landed) }
                        .frame(height: height)
                        .accessibilityLabel(landed.map { "Serve \(report.number(of: $0.serve)) \(verdict($0.serve))" }.joined(separator: ", "))
                }
                HStack(spacing: 14) {
                    key("checkmark.circle.fill", Theme.good, "In")
                    if landed.contains(where: { $0.serve.serve?.landedIn == false }) { key("xmark.circle.fill", Theme.poor, "Out") }
                    if landed.contains(where: { $0.serve.serve?.landedIn == nil }) { key("questionmark.circle.fill", Theme.quiet, "Too close to tell") }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        } else if report.court == nil, report.settings.court == nil, report.cameraView == .back || report.cameraView == .sideBack {
            Card("See where your serves land", subtitle: "Mark four points where the lines meet. If the camera sees the other side of the court, too, the app shows where each serve came down and whether it was in.") {
                Button("Mark the Court…") { session.calibrate() }.buttonStyle(QuietButtonStyle())
            }
        }
    }

    private func verdict(_ s: StrokeResult) -> String { s.serve?.landedIn.map { $0 ? "in" : "out" } ?? "too close to tell" }

    private func key(_ symbol: String, _ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) { Image(systemName: symbol).foregroundStyle(color); Text(text) }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ landed: [(serve: StrokeResult, spot: Vec2)]) {
        let from = CourtModel.netY - 1.2, to = CourtModel.length + 1.4, half = 6.4
        let k = min(size.width / (2 * half), size.height / (to - from))
        func at(_ p: Vec2) -> CGPoint { CGPoint(x: size.width / 2 + p.x * k, y: size.height / 2 - (p.y - (from + to) / 2) * k) }
        CourtPlan.draw(ctx, at: at, farOnly: true)
        ctx.draw(Text("Net").font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: size.width / 2, y: at(CourtModel.netLine.0).y + 9))
        for (serve, spot) in landed {
            let p = at(Vec2(spot.x.clamped(to: -half...half), spot.y.clamped(to: from...to))), r: CGFloat = serve.id == selected ? 11 : 9
            let color = serve.serve?.landedIn.map { $0 ? Theme.good : Theme.poor } ?? Theme.quiet
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - r - 2, y: p.y - r - 2, width: 2 * r + 4, height: 2 * r + 4)), with: .color(.white))
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
            ctx.draw(Text("\(report.number(of: serve))").font(.system(size: 11, weight: .bold)).foregroundStyle(.white), at: p)
        }
    }
}
