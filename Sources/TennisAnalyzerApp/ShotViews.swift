import SwiftUI
import TennisKit

// Everything about the ball after the hit: how fast it was, how high it crossed the net, and where it came down.

extension StrokeResult {
    /// How high over the net: "0.3 m", "≈ 0.4 m" if that is a guess, or "Too low"; nil if it isn't known.
    func netText(_ unit: SpeedUnit) -> String? {
        guard let shot else { return nil }
        guard shot.clearsNet != false else { return "Too low" }
        guard let over = shot.netClearance else { return nil }
        let d = Format.distance(max(0, over), unit), isRough = !shot.bounceSeen && (shot.netError ?? 1) > 0.2
        return (isRough || shot.clearsNet == nil ? "≈ " : "") + "\(d.number) \(d.unit)"
    }

    /// "In", "Long", "Wide", "Net"…, and by how much; nil if it isn't known where the ball came down.
    func landingText(_ unit: SpeedUnit) -> String? {
        guard let shot, let landing = shot.landing else { return nil }
        func far(_ v: Double) -> String { let d = Format.distance(abs(v), unit); return "\(d.number) \(d.unit)" }
        let long = landing.y - CourtModel.length, wide = abs(landing.x) - CourtModel.singlesHalfWidth
        if shot.clearsNet == false { return "Net" }
        switch landedIn {
        case true?: return "In"
        case nil: return shot.isLandingRough || shot.clearsNet == nil ? "Not sure" : "Near a line"
        case false?:
            if type == .serve {
                // Behind the service box is long, beside it wide.
                let past = landing.y - CourtModel.netY - CourtModel.serviceLineFromNet
                return past > 0 ? "\(far(past)) long" : "Wide"
            }
            return long > wide ? "\(far(long)) long" : "\(far(wide)) wide"
        }
    }

    /// How far in front of the baseline (or behind it) the ball came down.
    func depthText(_ unit: SpeedUnit) -> String? {
        guard let depth = shot?.depth, let landing = shot?.landing, landing.y > CourtModel.netY else { return nil }
        let d = Format.distance(abs(depth), unit)
        return "\(d.number) \(d.unit) \(depth < 0 ? "past" : "before") the baseline"
    }
}

/// In, out, or too close to tell: by shape as well as by color.
struct LandingIcon: View {
    let inside: Bool?
    var body: some View {
        switch inside {
        case true?: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.good).accessibilityLabel("In")
        case false?: Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.poor).accessibilityLabel("Out")
        case nil: Image(systemName: "questionmark.circle.fill").foregroundStyle(Theme.quiet).accessibilityLabel("Too close to tell")
        }
    }
}

/// Draws the court from above.
enum CourtPlan {
    /// - Parameters:
    ///   - at: where a place on the court (x across, y from the player's baseline) is in the drawing.
    ///   - farOnly: only the opponent's side.
    static func draw(_ ctx: GraphicsContext, at: (Vec2) -> CGPoint, farOnly: Bool, line: CGFloat = 1.2) {
        let near = farOnly ? CourtModel.netY : 0
        func box(_ a: Vec2, _ b: Vec2) -> Path {
            let p = at(a), q = at(b)
            return Path(CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(q.x - p.x), height: abs(q.y - p.y)))
        }
        ctx.fill(box(Vec2(-CourtModel.doublesHalfWidth, near), Vec2(CourtModel.doublesHalfWidth, CourtModel.length)), with: .color(Theme.court.opacity(0.78)))
        ctx.fill(box(Vec2(-CourtModel.singlesHalfWidth, near), Vec2(CourtModel.singlesHalfWidth, CourtModel.length)), with: .color(Theme.court))
        var lines = Path()
        for (p, q) in CourtModel.lines where max(p.y, q.y) > near || !farOnly {
            lines.move(to: at(Vec2(p.x, max(p.y, near)))); lines.addLine(to: at(Vec2(q.x, max(q.y, near))))
        }
        ctx.stroke(lines, with: .color(.white.opacity(0.9)), lineWidth: line)
        var net = Path(); net.move(to: at(CourtModel.netLine.0)); net.addLine(to: at(CourtModel.netLine.1))
        ctx.stroke(net, with: .color(.primary.opacity(0.75)), lineWidth: 2.5 * line)
    }

    /// The spot where a ball came down: filled and ticked if it was in, a cross if it was out.
    static func mark(_ ctx: GraphicsContext, at p: CGPoint, inside: Bool?, color: Color, radius r: CGFloat, label: String?, faded: Bool) {
        var ctx = ctx
        ctx.opacity = faded ? 0.35 : 1
        let disc = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - r - 1.8, y: p.y - r - 1.8, width: 2 * r + 3.6, height: 2 * r + 3.6)), with: .color(inside == false ? color : .white))
        ctx.fill(disc, with: .color(inside == false ? .white : color))
        if let label { ctx.draw(Text(label).font(.system(size: r * 1.15, weight: .bold)).foregroundStyle(inside == false ? AnyShapeStyle(Color.black) : AnyShapeStyle(Color.white)), at: p) }
    }
}

/// The opponent's side from above, as it looks from the player's baseline, with the spots where the shots came down.
struct LandingMap: View {
    let report: AnalysisReport
    let strokes: [StrokeResult]
    let selected: Int?
    @Environment(\.session) private var session

    private var landed: [(stroke: StrokeResult, spot: Vec2)] { strokes.compactMap { s in s.shot?.landing.map { (s, $0) } } }
    private static let from = CourtModel.netY - 1.0, half = 6.6
    /// As far beyond the baseline as the longest ball went.
    private var to: Double { min(CourtModel.length + 2.5, max(CourtModel.length + 0.5, (landed.map(\.spot.y).max() ?? 0) + 0.8)) }

    var body: some View {
        let landed = landed
        VStack(alignment: .leading, spacing: 10) {
            AdjustableHeight(.landing, "the court", usual: 270, aspect: 2 * Self.half / (to - Self.from)) { height in
                GeometryReader { geo in
                    let size = geo.size
                    Canvas { ctx, _ in draw(ctx, size, landed) }
                        .contentShape(Rectangle())
                        .onTapGesture { p in
                            let hit = landed.min { distance(place($0.spot, size), p) < distance(place($1.spot, size), p) }
                            if let hit, distance(place(hit.spot, size), p) < 30 { session.select(hit.stroke) }
                        }
                }
                .frame(height: height)
                .accessibilityElement()
                .accessibilityLabel(landed.map { "\($0.stroke.type.displayName) \(report.number(of: $0.stroke)): \($0.stroke.landingText(.kmh) ?? "")" }.joined(separator: ", "))
            }
            FlowRow(spacing: 14) {
                ForEach(StrokeType.allCases.filter { t in landed.contains { $0.stroke.type == t } }) { t in
                    HStack(spacing: 5) { Circle().fill(Theme.color(for: t)).frame(width: 9, height: 9); Text(t.displayName) }
                }
                if landed.contains(where: { $0.stroke.landedIn == false }) {
                    HStack(spacing: 5) { Circle().strokeBorder(.secondary, lineWidth: 2).frame(width: 11, height: 11); Text("Out") }
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private func place(_ p: Vec2, _ size: CGSize) -> CGPoint {
        let k = min(size.width / (2 * Self.half), size.height / (to - Self.from))
        return CGPoint(x: size.width / 2 + p.x.clamped(to: -Self.half...Self.half) * k, y: size.height / 2 - (p.y.clamped(to: Self.from...to) - (Self.from + to) / 2) * k)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ landed: [(stroke: StrokeResult, spot: Vec2)]) {
        CourtPlan.draw(ctx, at: { place($0, size) }, farOnly: true)
        ctx.draw(Text("Net").font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: size.width / 2, y: place(CourtModel.netLine.0, size).y + 9))
        // From where they crossed the net.
        for (stroke, spot) in landed where spot.y > CourtModel.netY {
            guard let from = stroke.shot?.contact, spot.y > from.y + 0.1 else { continue }
            let cross = Vec2.lerp(from, spot, (CourtModel.netY - from.y) / (spot.y - from.y))
            var way = Path(); way.move(to: place(cross, size)); way.addLine(to: place(spot, size))
            ctx.stroke(way, with: .color(Theme.ball.opacity(selected == nil || stroke.id == selected ? 0.75 : 0.22)), style: StrokeStyle(lineWidth: stroke.id == selected ? 2.2 : 1.4, lineCap: .round))
        }
        for (stroke, spot) in landed.sorted(by: { a, _ in a.stroke.id != selected }) {
            CourtPlan.mark(ctx, at: place(spot, size), inside: stroke.landedIn, color: Theme.color(for: stroke.type), radius: stroke.id == selected ? 11 : 8.5,
                           label: "\(report.number(of: stroke))", faded: false)
        }
    }
}

/// One shot over the whole court from above, next to its speed, its height over the net and where it came down.
struct ShotCard: View {
    let report: AnalysisReport
    let stroke: StrokeResult
    @Environment(\.speedUnit) private var unit
    @Environment(\.session) private var session

    var body: some View {
        if stroke.ballSpeed != nil {
            Card("The ball") {
                HStack(alignment: .top, spacing: 18) {
                    if let shot = stroke.shot, let landing = shot.landing { plan(shot, landing).frame(width: 128, height: 262) }
                    VStack(alignment: .leading, spacing: 12) {
                        BallSpeedText(stroke: stroke, size: 40)
                        if let shot = stroke.shot {
                            Grid(alignment: .topLeading, horizontalSpacing: 22, verticalSpacing: 14) {
                                GridRow {
                                    if let text = stroke.landingText(unit) {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text("Landed").font(.caption).foregroundStyle(.secondary)
                                            HStack(spacing: 5) { LandingIcon(inside: stroke.landedIn); Text(text).font(.callout.weight(.semibold)) }
                                            if let depth = stroke.depthText(unit), stroke.type != .serve { Text(depth).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                                        }
                                        .accessibilityElement(children: .combine)
                                    }
                                    if let text = stroke.netText(unit) { fact("Over the net", text) }
                                }
                                GridRow {
                                    fact("Hit at", length(shot.contactHeight) + " high")
                                    if let t = shot.flightTime { fact("In the air", String(format: "%.2f s", t)) }
                                }
                            }
                            Text(note(shot)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text(report.court == nil ? "The court's lines weren't found in this video. Without them the speed is only rough, and nothing can be said about where the ball landed."
                                 : "The ball was seen too briefly to follow its flight: the speed is only rough.")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            if report.court == nil { Button("Mark the Court…") { session.calibrate() }.buttonStyle(QuietButtonStyle()) }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func note(_ shot: ShotDetail) -> String {
        let error = unit.format(max(shot.speedError, 0.02 * (stroke.ballSpeed ?? 0)))
        return "Speed as the ball leaves the racket, exact to about \(error). " + (shot.bounceSeen ? "The ball was followed to its bounce." : "The bounce wasn't seen: the landing spot follows from the first part of the flight.")
    }

    private func length(_ v: Double) -> String { let d = Format.distance(v, unit); return "\(d.number) \(d.unit)" }

    private func fact(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.semibold))
        }
        .accessibilityElement(children: .combine)
    }

    private func plan(_ shot: ShotDetail, _ landing: Vec2) -> some View {
        Canvas { ctx, size in
            let back = min(-1.6, shot.contact.y - 0.8), front = max(CourtModel.length + 1.4, min(CourtModel.length + 4, landing.y + 0.8)), half = 6.3
            let k = min(size.width / (2 * half), size.height / (front - back))
            func at(_ p: Vec2) -> CGPoint { CGPoint(x: size.width / 2 + p.x.clamped(to: -half...half) * k, y: size.height - (p.y - back) * k) }
            CourtPlan.draw(ctx, at: at, farOnly: false, line: 1)
            var way = Path(); way.move(to: at(shot.contact)); way.addLine(to: at(landing))
            ctx.stroke(way, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
            ctx.stroke(way, with: .color(Theme.ball), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            let p = at(shot.contact)
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(.black))
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)), with: .color(Theme.ball))
            CourtPlan.mark(ctx, at: at(landing), inside: stroke.landedIn, color: Theme.color(for: stroke.type), radius: 7, label: nil, faded: false)
        }
        .accessibilityLabel("The court from above with the way of the ball")
    }
}

/// The ball's speed, large.
struct BallSpeedText: View {
    let stroke: StrokeResult
    var size: CGFloat = 22
    @Environment(\.speedUnit) private var unit
    var body: some View {
        if let v = stroke.ballSpeed {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if stroke.ballSpeedIsRough == true { Text("≈").font(.system(size: size * 0.6, weight: .medium)).foregroundStyle(.secondary) }
                Text(unit.number(v)).font(.figure(size))
                Text(unit.symbol).font(.system(size: max(11, size * 0.42), weight: .medium)).foregroundStyle(.secondary)
            }
            .lineLimit(1).fixedSize()
            .help(stroke.ballSpeedIsRough == true ? "A rough estimate" : "Speed of the ball as it leaves the racket")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Ball \(stroke.ballSpeedIsRough == true ? "about " : "")\(unit.format(v))")
        }
    }
}

/// One line per shot: speed, height over the net and where it landed.
struct ShotTable: View {
    let report: AnalysisReport
    let strokes: [StrokeResult]
    let selected: Int?
    @Environment(\.speedUnit) private var unit
    @Environment(\.session) private var session

    var body: some View {
        let hasShots = strokes.contains { $0.shot != nil }
        VStack(spacing: 0) {
            row(name: AnyView(Text("Stroke")), speed: Text("Ball"), net: hasShots ? Text("Over the net") : nil, landed: hasShots ? AnyView(Text("Landed")) : nil)
                .font(.caption).foregroundStyle(.secondary).padding(.vertical, 5).padding(.horizontal, 6)
            ForEach(strokes) { s in
                Divider()
                Button { session.select(s) } label: {
                    row(name: AnyView(name(s)),
                        speed: Text(s.ballSpeedText(unit) ?? "–").fontWeight(.semibold),
                        net: hasShots ? Text(s.netText(unit) ?? "–") : nil,
                        landed: hasShots ? AnyView(landing(s)) : nil)
                        .font(.callout).monospacedDigit()
                        .padding(.vertical, 8).padding(.horizontal, 6)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(s.id == selected ? Theme.raised : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// "Forehand 3", or "FH 3" where there is little room.
    private func name(_ s: StrokeResult) -> some View {
        HStack(spacing: 6) {
            Circle().fill(Theme.color(for: s.type)).frame(width: 8, height: 8)
            ViewThatFits(in: .horizontal) {
                Text("\(s.type.displayName) \(report.number(of: s))").fixedSize()
                Text("\(s.type.shortName) \(report.number(of: s))").fixedSize()
            }
        }
    }

    @ViewBuilder private func landing(_ s: StrokeResult) -> some View {
        if let text = s.landingText(unit) {
            HStack(spacing: 5) { LandingIcon(inside: s.landedIn); Text(text) }
        } else { Text("–") }
    }

    private func row(name: AnyView, speed: Text, net: Text?, landed: AnyView?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            name.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            speed.lineLimit(1).frame(width: 84, alignment: .trailing)
            if let net { net.lineLimit(1).frame(width: 78, alignment: .trailing) }
            if let landed { landed.lineLimit(1).frame(width: 96, alignment: .leading).padding(.leading, 6) }
        }
    }
}
