import CoreGraphics
import CoreText
import Foundation

/// What a measurement is about, as lines to draw over the picture in which it was made: the part of the body, what it was measured
/// against, and the value next to it. All positions are display pixels of the video.
public struct BodyHighlight: Sendable, Equatable {
    public enum Shape: Sendable, Equatable {
        /// Along the body, from joint to joint.
        case body([Vec2])
        /// What it is measured against.
        case guide(Vec2, Vec2)
        /// The angle at `corner` between the directions to `from` and `to`.
        case angle(from: Vec2, corner: Vec2, to: Vec2)
        /// A distance, with a mark at both ends.
        case distance(Vec2, Vec2)
        /// A place: a ring of this radius.
        case ring(Vec2, radius: Double)
        /// The way of the hand or the ball.
        case way([Vec2])
    }

    /// An angle no camera shows as it is, drawn by itself in a corner.
    public enum Diagram: Sendable, Equatable {
        /// The line through the shoulders (or hips) seen from above, the net ahead. Degrees; `hips` = theirs, where both are compared.
        /// `toTheRight`: turned to the player's right.
        case turn(Double, hips: Double?, toTheRight: Bool)
        /// A leg seen from the side.
        case knee(Double)
        /// The line through the shoulders against a level one, seen square-on.
        case tilt(Double)
    }

    public var key: MetricKey
    public var shapes: [Shape]
    /// Where the value belongs.
    public var spot: Vec2
    public var diagram: Diagram?
    /// Joints and other places that should not be covered by the value.
    var busy: [Vec2] = []

    /// The picture it was measured in, video time s.
    public var time: Double
    /// Whether the value belongs to this very picture. Otherwise it only shows the part of the body, at another moment.
    public var isMeasured: Bool

    /// Everything that is drawn, but for the value.
    var bounds: CGRect {
        let points = shapes.flatMap { shape -> [Vec2] in
            switch shape {
            case let .body(p), let .way(p): return p
            case let .guide(a, b), let .distance(a, b): return [a, b]
            case let .angle(_, corner, _): return [corner]
            case let .ring(p, r): return [p - Vec2(r, r), p + Vec2(r, r)]
            }
        }
        guard let first = points.first else { return .null }
        return points.reduce(CGRect(origin: first.cgPoint, size: .zero)) { $0.union(CGRect(origin: $1.cgPoint, size: .zero)) }
    }
}

extension MetricKey {
    /// What is marked in the picture; nil for what has no place in one, like times.
    public var markText: String? {
        switch self {
        case .shoulderTurn: return "Marked: the line through both shoulders. The small drawing shows it from above: at 0° you face the net, at 90° you stand sideways, and beyond that your back turns to the net."
        case .hipTurn: return "Marked: the line through both hips. The small drawing shows it from above: at 0° you face the net, at 90° you stand sideways, and beyond that your back turns to the net."
        case .hipShoulderSeparation: return "Marked: the lines through the shoulders and through the hips. The small drawing shows both from above, and the angle between them."
        case .legLoad: return "Marked: how far the hips are below where they are when you stand (dashed)."
        case .kneeFlexion: return "Marked: thigh, knee and shin. The number is the average of both legs. Knees that point towards the camera look straighter than they are: then the small drawing shows the bend from the side."
        case .backswingSize: return "Marked: from where the hand is furthest back to where it hits the ball, both seen from the hips."
        case .contactHeight: return "Marked: from the ground up to where you hit the ball."
        case .contactInFront: return "Marked: from the middle of the hips (dashed) forward to the hand."
        case .armExtension: return "Marked: the hitting arm. The nearer it comes to the dashed line from shoulder to hand, the straighter it is."
        case .headStability: return "Marked: the head. The number is how far it moves from 0.1 seconds before the hit to 0.1 seconds after it."
        case .swingLowToHigh: return "Marked: from the lowest point of the hand before the hit up to its highest after it."
        case .finishHeight: return "Marked: from the height of the shoulder at the hit (dashed) to the hand at its highest."
        case .followThroughAcross: return "Marked: from the middle of the chest (dashed) across to the hand."
        case .serveFinishHeight: return "Marked: from the ground up to the hand at its lowest after the hit."
        case .trunkTilt: return "Marked: the upper body from the hips to the neck, against a vertical line (dashed)."
        case .stanceWidth: return "Marked: the distance between the feet."
        case .splitStep: return "Marked: both feet at the top of the hop."
        case .tossPeak: return "Marked: from the ground up to the highest point of the ball."
        case .tossDrop: return "Marked: from the highest point of the ball down to where you hit it."
        case .tossInFront: return "Marked: from the front foot (dashed) forward to the ball."
        case .tossSide: return "Marked: from the front foot (dashed) sideways to the ball."
        case .tossHeight: return "Marked: from the ground up to the tossing hand at its highest."
        case .shoulderTilt: return "Marked: the line through both shoulders, against a level line (dashed). Turned away from the camera it looks steeper than it is: then the small drawing shows the real angle."
        case .trophyElbow: return "Marked: from the line through both shoulders (dashed) to the elbow."
        case .trophyElbowAngle: return "Marked: upper arm, elbow and forearm of the hitting arm."
        case .legDrive: return "Marked: how far the hips have come up since the deepest knee bend (dashed)."
        case .jump: return "Marked: from the ground (dashed) up to the lower foot."
        case .ballContactHeight: return "Marked: from the ground up to the ball."
        case .intoCourt: return "Marked: how far the hips have moved since the knee bend (dashed)."
        case .handSpeed: return "Marked: the hitting hand."
        case .ballSpeed, .tossTime, .driveTime, .backswingTime, .forwardSwingTime, .serveRhythm: return nil
        }
    }

    /// Measured on the body at one moment: then the mark can follow the body through the whole stroke.
    public var followsTheBody: Bool {
        switch self {
        case .shoulderTurn, .hipTurn, .hipShoulderSeparation, .kneeFlexion, .armExtension, .headStability, .trunkTilt, .stanceWidth, .shoulderTilt, .trophyElbow, .trophyElbowAngle, .handSpeed:
            return true
        default: return false
        }
    }
}

extension AnalysisReport {
    /// The moment that shows best what was measured, s of video time; nil if there is nothing to show.
    public func sightTime(_ key: MetricKey, of stroke: StrokeResult) -> Double? {
        guard key.markText != nil, let metric = stroke.metric(key), key != .splitStep || metric.value >= 0.5 else { return nil }
        return metric.sight?.time ?? (stroke.moment(key.moment(in: stroke.type)) ?? stroke.moment(.contact))?.time
    }

    /// Shows in the picture what a measurement of a stroke is about.
    /// - Parameter time: another moment of the stroke than the one in which it was measured: then only the part of the body is
    ///   marked, where that makes sense.
    /// - Returns: nil if there is nothing to show, or the body wasn't seen at that moment.
    public func highlight(_ key: MetricKey, of stroke: StrokeResult, at time: Double? = nil) -> BodyHighlight? {
        guard let metric = stroke.metric(key), let measured = sightTime(key, of: stroke) else { return nil }
        // The picture on the screen, and the one in which it was measured, are the same one.
        guard let now = timelineIndex(at: time ?? measured), let then = timelineIndex(at: measured), timeline.indices.contains(now) else { return nil }
        let isMeasured = time == nil || now == then
        guard isMeasured || key.followsTheBody, let s = timeline[now].skeleton, abs(timeline[now].t - (time ?? measured)) < 0.1,
              let h = playerHeight(around: stroke), h > 8 else { return nil }
        var sketch = Sketch(report: self, stroke: stroke, value: metric.value, sight: metric.sight, now: now, body: s, height: h)
        guard sketch.draw(key) else { return nil }
        let ends = sketch.shapes.flatMap { shape -> [Vec2] in if case let .distance(a, b) = shape { return [a, b] } else { return [] } }
        let body = Joint.allCases.compactMap { s[$0] } + ends
        return BodyHighlight(key: key, shapes: sketch.shapes, spot: sketch.spot, diagram: isMeasured ? sketch.diagram : nil, busy: body + sketch.places,
                             time: timeline[now].t, isMeasured: isMeasured)
    }
}

/// Finds the lines for one measurement. The joints are the ones it was calculated from.
private struct Sketch {
    typealias Shape = BodyHighlight.Shape
    let report: AnalysisReport
    let stroke: StrokeResult
    let value: Double
    let sight: Sight?
    /// The analysed frame that is drawn on.
    let now: Int
    let body: Skeleton
    /// The player's standing height, px.
    let height: Double

    var shapes: [Shape] = []
    var spot = Vec2.zero
    var diagram: BodyHighlight.Diagram?
    /// Everything the value should not cover, besides the body.
    var places: [Vec2] = []

    init(report: AnalysisReport, stroke: StrokeResult, value: Double, sight: Sight?, now: Int, body: Skeleton, height: Double) {
        (self.report, self.stroke, self.value, self.sight, self.now, self.body, self.height) = (report, stroke, value, sight, now, body, height)
    }

    private var hitting: Side { sight?.arm ?? report.handedness }
    private var hand: Vec2? { body[.wrist(hitting)] }
    /// The player's right is on the right of the picture: seen from behind.
    private var isRear: Bool { report.cameraView != .front && report.cameraView != .sideFront }

    /// Where something was at another moment, as it lies in this picture.
    private func earlier(_ time: Double?, _ find: (Skeleton) -> Vec2?) -> Vec2? {
        guard let time, let i = report.timelineIndex(at: time), let s = report.timeline[i].skeleton, let p = find(s) else { return nil }
        return report.carried(p, from: i, to: now)
    }
    /// The same for what was found out about the ball: if the camera moved, that lies in the one picture everything was carried over to.
    private func here(_ p: Vec2) -> Vec2 { report.motion.flatMap { $0.fromFixed(now).apply(p) } ?? p }

    /// The ball at the hit.
    private var ballAtHit: Vec2? {
        if let p = stroke.serve?.contactPoint { return here(p) }
        let hit = report.ballEvents.filter { $0.kind == .hit }.min { abs($0.time - stroke.contactTime) < abs($1.time - stroke.contactTime) }
        return hit.flatMap { abs($0.time - stroke.contactTime) < 0.04 * max(1, report.settings.slowMotionFactor) ? here($0.position) : nil }
    }

    /// A column a little inside the picture.
    private func inside(_ x: Double) -> Double { let edge = min(0.06 * height, 0.2 * report.video.displayWidth); return x.clamped(to: edge...(report.video.displayWidth - edge)) }

    /// From the ground up to a place, with a bit of ground from the feet to there.
    private mutating func up(to p: Vec2, ground: Double) {
        let foot = Vec2(inside(p.x), ground), top = Vec2(foot.x, p.y), feet = Side.allCases.compactMap { body[.ankle($0)]?.x }
        if let near = feet.min(by: { abs($0 - foot.x) < abs($1 - foot.x) }), abs(near - foot.x) > 0.05 * height { shapes.append(.guide(Vec2(near, ground), foot)) }
        if foot.x != p.x { shapes.append(.guide(p, top)) }
        shapes += [.distance(foot, top), .ring(p, radius: 0.028 * height)]
        spot = .midpoint(foot, top)
        places += [foot, p]
    }

    /// Marks a joint line; false if one of the joints wasn't seen.
    private mutating func limb(_ joints: [Joint]) -> [Vec2]? {
        let points = joints.compactMap { body[$0] }
        guard points.count == joints.count else { return nil }
        shapes.append(.body(points))
        return points
    }

    /// - Returns: whether there is something to show.
    mutating func draw(_ key: MetricKey) -> Bool {
        let level = Vec2(1, 0)
        switch key {
        case .shoulderTurn, .hipTurn, .hipShoulderSeparation:
            let backhand = stroke.type == .backhand || stroke.type == .backhandVolley, right = backhand == (report.handedness == .left)
            if key != .hipTurn {
                guard let s = limb([.leftShoulder, .rightShoulder]) else { return false }
                spot = .midpoint(s[0], s[1])
            }
            if key != .shoulderTurn {
                guard let s = limb([.leftHip, .rightHip]) else { return false }
                if key == .hipTurn { spot = .midpoint(s[0], s[1]) }
            }
            if key == .hipShoulderSeparation {
                guard let turn = stroke.metric(.shoulderTurn)?.value else { return true }
                diagram = .turn(turn, hips: turn - value, toTheRight: right)
            } else { diagram = .turn(value, hips: nil, toTheRight: right) }

        case .kneeFlexion:
            // A leg in the air carries nothing, and was left out.
            let low = Side.allCases.compactMap { body[.ankle($0)]?.y }.max() ?? 0
            var corners: [(corner: Vec2, angle: Double)] = []
            for side in Side.allCases {
                guard let a = body[.ankle(side)], low - a.y < Kinematics.stepInPicture * height, let leg = limb([.hip(side), .knee(side), .ankle(side)]) else { continue }
                shapes.append(.angle(from: leg[0], corner: leg[1], to: leg[2]))
                corners.append((leg[1], Angle.interior(leg[0], leg[1], leg[2]) ?? 180))
            }
            // The leg that shows the bend best.
            guard let best = corners.min(by: { $0.angle < $1.angle }) else { return false }
            spot = best.corner
            if let mean = Stats.mean(corners.map(\.angle)), mean - value > 12 { diagram = .knee(value) }

        case .trophyElbowAngle:
            guard let arm = limb([.shoulder(hitting), .elbow(hitting), .wrist(hitting)]) else { return false }
            shapes.append(.angle(from: arm[0], corner: arm[1], to: arm[2]))
            spot = arm[1]

        case .trunkTilt:
            guard let root = body[.root] ?? body.rootPoint, let neck = body[.neck] ?? body.neckPoint else { return false }
            let up = Vec2(root.x, root.y - 1.15 * root.distance(to: neck))
            shapes += [.guide(root, up), .body([root, neck]), .angle(from: neck, corner: root, to: up)]
            spot = .lerp(neck, up, 0.5)

        case .shoulderTilt:
            guard let line = limb([.shoulder(hitting), .shoulder(hitting.opposite)]) else { return false }
            let across = line[1].x - line[0].x, end = line[0] + level * (abs(across) < 0.12 * height ? 0.12 * height * (across < 0 ? -1 : 1) : across * 1.1)
            shapes += [.guide(line[0], end), .angle(from: line[1], corner: line[0], to: end)]
            spot = line[1]
            if let seen = Angle.interior(line[1], line[0], end), abs(seen - abs(value)) > 12 { diagram = .tilt(value) }

        case .trophyElbow:
            guard let a = body[.shoulder(hitting.opposite)], let arm = limb([.shoulder(hitting), .elbow(hitting)]) else { return false }
            let there = Vec2(arm[1].x, arm[1].y + value * height)
            shapes += [.guide(a, arm[0]), .guide(arm[0], there), .distance(there, arm[1])]
            spot = arm[1]

        case .armExtension:
            guard let arm = limb([.shoulder(hitting), .elbow(hitting), .wrist(hitting)]) else { return false }
            shapes.append(.guide(arm[0], arm[2]))
            spot = arm[1]

        case .legLoad:
            guard let hips = limb([.leftHip, .rightHip]), let root = body[.root] ?? body.rootPoint else { return false }
            let top = Vec2(root.x, root.y - value * BodyModel.standingHips * height), wide = level * (0.10 * height)
            shapes += [.guide(top - wide, top + wide), .distance(top, root)]
            spot = .midpoint(top, root)
            places += hips + [top]

        case .legDrive, .intoCourt:
            guard let root = body[.root] ?? body.rootPoint else { return false }
            let from = earlier(sight?.from ?? stroke.moment(.trophy)?.time) { $0[.root] ?? $0.rootPoint }
            if key == .legDrive {
                let low = Vec2(root.x, root.y + value * height), wide = level * (0.10 * height)
                _ = limb([.leftHip, .rightHip])
                shapes += [.guide(low - wide, low + wide), .distance(low, root)]
                spot = .midpoint(low, root)
            } else {
                guard let from else { return false }
                let before = Vec2(from.x, root.y), tall = Vec2(0, 0.10 * height)
                shapes += [.guide(before - tall, before + tall), .distance(before, root), .ring(root, radius: 0.03 * height)]
                spot = .midpoint(before, root)
            }

        case .contactHeight, .ballContactHeight:
            // Next to the racket the ball is what counts, where it was followed.
            guard let p = (sight?.onBall == true ? ballAtHit : nil) ?? hand else { return false }
            up(to: p, ground: p.y + value * height)

        case .tossHeight:
            let side = hitting.opposite
            guard let p = body[.wrist(side)] else { return false }
            _ = limb([.shoulder(side), .elbow(side), .wrist(side)])
            up(to: p, ground: p.y + value * height)

        case .serveFinishHeight:
            guard let p = hand else { return false }
            up(to: p, ground: p.y + value * height)

        case .tossPeak:
            guard let serve = stroke.serve, let p = serve.ballPeak.map(here) else { return false }
            let end = serve.tossTimes.firstIndex { $0 >= (serve.ballPeakTime ?? 0) } ?? serve.tossPath.count
            shapes.append(.way(serve.tossPath.prefix(end + 1).map(here)))
            up(to: p, ground: p.y + value * serve.scale)

        case .tossDrop:
            guard let serve = stroke.serve, let peak = serve.ballPeak.map(here), let hit = serve.contactPoint.map(here) else { return false }
            let start = serve.tossTimes.firstIndex { $0 >= (serve.ballPeakTime ?? 0) } ?? 0, top = Vec2(hit.x, peak.y)
            shapes += [.way(serve.tossPath.dropFirst(start).map(here)), .guide(peak, top), .distance(top, hit), .ring(hit, radius: 0.028 * height)]
            spot = .midpoint(top, hit)
            places += [peak, hit]

        case .tossInFront, .tossSide:
            guard let serve = stroke.serve, let hit = serve.contactPoint.map(here) else { return false }
            // The camera's view of the court shifts it a little: the number counts, and the direction is right.
            let foot = here(serve.frontFoot), over = Vec2(foot.x, hit.y)
            shapes += [.guide(foot, over), .distance(over, hit), .ring(hit, radius: 0.028 * height)]
            spot = .midpoint(over, hit)
            places += [over, hit]

        case .contactInFront:
            guard let p = hand, let root = body[.root] ?? body.rootPoint else { return false }
            let over = Vec2(root.x, p.y), neck = body.neckPoint ?? root
            shapes += [.guide(Vec2(root.x, min(neck.y, p.y - 0.04 * height)), Vec2(root.x, max(root.y + 0.12 * height, p.y + 0.04 * height))), .distance(over, p),
                       .ring(p, radius: 0.028 * height)]
            spot = .midpoint(over, p)
            places += [over, p]

        case .followThroughAcross:
            guard let p = hand, let neck = body[.neck] ?? body.neckPoint else { return false }
            var way = level * (p.x < neck.x ? -1 : 1)
            if !report.cameraView.isEndOn, let a = body[.leftShoulder], let b = body[.rightShoulder] {
                let line = (b - a).normalized
                way = line * ((p - neck).dot(line) < 0 ? -1 : 1)
            }
            let end = neck + way * (p - neck).dot(way), down = Vec2(-way.y, way.x) * (way.x < 0 ? -1 : 1)
            shapes += [.guide(neck - down * (0.08 * height), neck + down * (0.2 * height)), .guide(end, p), .distance(neck, end), .ring(p, radius: 0.028 * height)]
            spot = .midpoint(neck, end)
            places += [end, p]

        case .swingLowToHigh:
            let wrist = Joint.wrist(hitting), from = sight?.from ?? stroke.backswingEndTime
            guard let p = hand, let low = earlier(from, { $0[wrist] }), let first = report.timelineIndex(at: from), first < now else { return false }
            let way = (first...now).compactMap { i in report.timeline[i].skeleton?[wrist].flatMap { report.carried($0, from: i, to: now) } }
            // Next to the way of the hand, on the side where there is more room.
            let left = (way.map(\.x).min() ?? p.x) - 0.09 * height, right = (way.map(\.x).max() ?? p.x) + 0.09 * height
            let middle = (body[.root] ?? body.rootPoint)?.x ?? p.x, isLeft = inside(left) == left && (abs(left - middle) > abs(right - middle) || inside(right) != right)
            let x = isLeft ? left : inside(right)
            // The camera may have moved, or the player come closer: the number says how far it is.
            let bottom = Vec2(x, p.y + value * height), top = Vec2(x, p.y)
            shapes += [.way(way), .guide(p, top), .guide(low, bottom), .distance(bottom, top), .ring(p, radius: 0.028 * height)]
            spot = .midpoint(bottom, top)
            places += way

        case .finishHeight:
            guard let p = hand else { return false }
            let was = Vec2(p.x, p.y + value * height), wide = level * (0.12 * height)
            shapes += [.guide(was - wide, was + wide), .distance(was, p), .ring(p, radius: 0.028 * height)]
            spot = .midpoint(was, p)
            places += [was, p]

        case .backswingSize:
            let wrist = Joint.wrist(hitting)
            let hit = sight?.from ?? stroke.contactTime
            guard let p = hand, let root = body[.root] ?? body.rootPoint, let w = earlier(hit, { $0[wrist] }), let r = earlier(hit, { $0[.root] ?? $0.rootPoint }) else { return false }
            let there = root + (w - r)
            shapes += [.distance(p, there), .ring(p, radius: 0.028 * height), .ring(there, radius: 0.028 * height)]
            spot = .midpoint(p, there)
            places += [p, there]

        case .headStability:
            let face = [Joint.nose, .leftEye, .rightEye, .leftEar, .rightEar].compactMap { body[$0] }
            guard let middle = face.isEmpty ? body.neckPoint.map({ $0 - Vec2(0, 0.09 * height) }) : face.reduce(.zero, +) / Double(face.count) else { return false }
            shapes.append(.ring(middle, radius: 0.085 * height))
            spot = middle - Vec2(0, 0.085 * height)
            places.append(middle)

        case .handSpeed:
            guard let p = hand else { return false }
            shapes.append(.ring(p, radius: 0.04 * height))
            spot = p

        case .stanceWidth:
            guard let a = body[.leftAnkle], let b = body[.rightAnkle] else { return false }
            let foot = Vec2(0, BodyModel.ankleHeightRatio * height)
            shapes.append(.distance(a + foot, b + foot))
            spot = .midpoint(a, b) + foot
            places += [a + foot, b + foot]

        case .jump:
            let feet = Side.allCases.compactMap { body[.ankle($0)] }
            guard feet.count == 2, let low = feet.max(by: { $0.y < $1.y }) else { return false }
            let sole = low + Vec2(0, 0.5 * BodyModel.ankleHeightRatio * height), ground = sole + Vec2(0, value * height), wide = level * (0.14 * height)
            shapes += [.guide(ground - wide, ground + wide), .distance(ground, sole)]
            spot = .midpoint(ground, sole)
            places += [ground, sole]

        case .splitStep:
            let feet = Side.allCases.compactMap { body[.ankle($0)] }
            guard feet.count == 2 else { return false }
            shapes += feet.map { .ring($0, radius: 0.045 * height) }
            spot = .midpoint(feet[0], feet[1])

        case .ballSpeed, .tossTime, .driveTime, .backswingTime, .forwardSwingTime, .serveRhythm: return false
        }
        return true
    }
}

// MARK: - Drawing it

extension OverlayRenderer {
    /// What is marked stands out from the colours of the body, the ball and every court.
    public static let markColor = CGColor(srgbRed: 1.00, green: 0.25, blue: 0.60, alpha: 1)
    /// Darker, so that white can be read on it.
    public static let markLabelColor = CGColor(srgbRed: 0.83, green: 0.09, blue: 0.42, alpha: 1)

    /// A corner of the visible part, for the small drawing of an angle.
    public enum Corner: Sendable { case topLeft, topRight, bottomLeft, bottomRight }

    /// How to draw a highlight.
    public struct MarkStyle: Sendable {
        /// Video pixels per point on the screen.
        public var point: CGFloat
        /// The part of the picture that can be seen, display pixels.
        public var visible: CGRect
        /// How large lines and letters are; 1 = as usual.
        public var size: CGFloat
        /// Where the small drawing may go, the best place first.
        public var corners: [Corner]
        /// The whole picture is shown in a mirror: then only letters have to be turned around.
        public var isMirrored: Bool
        public init(point: CGFloat, visible: CGRect, size: CGFloat = 1, corners: [Corner] = [.topRight, .topLeft, .bottomRight], isMirrored: Bool = false) {
            self.point = point
            self.visible = visible
            self.size = size
            self.corners = corners
            self.isMirrored = isMirrored
        }

        /// The size that goes well with a picture this large on the screen, in points.
        public static func size(for picture: CGSize) -> CGFloat { min(1.35, max(0.72, min(picture.width / 190, picture.height / 250))) }
    }

    /// - Parameter text: the value; nil = only the part of the body.
    public static func drawHighlight(_ ctx: CGContext, _ h: BodyHighlight, text: String?, style: MarkStyle) {
        let pt = style.point * style.size
        ctx.saveGState()
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        func line(_ path: CGPath, _ width: CGFloat, _ color: CGColor, dash: [CGFloat] = []) {
            for (c, w) in [(CGColor(gray: 0, alpha: 0.55), width + 2), (color, width)] {
                ctx.setStrokeColor(c); ctx.setLineWidth(w * pt); ctx.setLineDash(phase: 0, lengths: dash.map { $0 * pt })
                ctx.addPath(path); ctx.strokePath()
            }
        }
        func poly(_ points: [Vec2]) -> CGPath { let p = CGMutablePath(); p.addLines(between: points.map(\.cgPoint)); return p }
        func dot(_ p: Vec2, _ r: CGFloat, _ color: CGColor) { ctx.setFillColor(color); ctx.fillEllipse(in: CGRect(x: p.x - r * pt, y: p.y - r * pt, width: 2 * r * pt, height: 2 * r * pt)) }

        // What it is measured against lies below, joints on top.
        for case let .guide(a, b) in h.shapes where a.distance(to: b) > Double(2 * pt) { line(poly([a, b]), 1.6, CGColor(gray: 1, alpha: 0.95), dash: [4, 4]) }
        for case let .way(points) in h.shapes where points.count > 1 { line(poly(points), 1.6, markColor.copy(alpha: 0.75) ?? markColor) }
        var reach: CGFloat = 0
        for case let .angle(from, corner, to) in h.shapes {
            let a = from - corner, b = to - corner
            guard a.length > 1, b.length > 1 else { continue }
            let r = min(CGFloat(0.45 * min(a.length, b.length)), 26 * pt)
            reach = max(reach, r)
            // The way round that is less than half a turn.
            var sweep = atan2(b.y, b.x) - atan2(a.y, a.x)
            if sweep > .pi { sweep -= 2 * .pi } else if sweep < -.pi { sweep += 2 * .pi }
            let start = atan2(a.y, a.x), c = corner.cgPoint
            let pie = CGMutablePath()
            pie.move(to: c); pie.addRelativeArc(center: c, radius: r, startAngle: start, delta: sweep); pie.closeSubpath()
            ctx.setFillColor(markColor.copy(alpha: 0.38) ?? markColor); ctx.addPath(pie); ctx.fillPath()
            let arc = CGMutablePath(); arc.addRelativeArc(center: c, radius: r, startAngle: start, delta: sweep)
            line(arc, 1.8, CGColor(gray: 1, alpha: 0.95))
        }
        for case let .distance(a, b) in h.shapes {
            let path = CGMutablePath(), across = (b - a).normalized.perpendicular * Double(5 * pt)
            path.addLines(between: [a.cgPoint, b.cgPoint])
            for end in [a, b] { path.addLines(between: [(end - across).cgPoint, (end + across).cgPoint]) }
            line(path, 2.6, markColor)
        }
        for case let .ring(p, radius) in h.shapes {
            let r = max(CGFloat(radius), 5 * pt)
            line(CGPath(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r), transform: nil), 2.2, markColor)
            reach = max(reach, r)
        }
        for case let .body(points) in h.shapes {
            line(poly(points), 3.8, markColor)
            for p in points { dot(p, 4.2, CGColor(gray: 0, alpha: 0.55)); dot(p, 3.4, markColor); dot(p, 1.7, CGColor(gray: 1, alpha: 1)) }
        }
        if let diagram = h.diagram { drawDiagram(ctx, diagram, text: text, avoiding: h.busy, style: style) }
        else if let text { drawValue(ctx, text, at: h.spot, reach: reach, avoiding: h.busy, style: style) }
        ctx.restoreGState()
    }

    /// Letters in a context whose y goes down. `at` is the middle of the text.
    private static func write(_ ctx: CGContext, _ text: String, at p: CGPoint, font size: CGFloat, color: CGColor = CGColor(gray: 1, alpha: 1), isMirrored: Bool) {
        let (line, width) = typeset(text, size, color)
        ctx.saveGState()
        if isMirrored { ctx.translateBy(x: 2 * p.x, y: 0); ctx.scaleBy(x: -1, y: 1) }
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: p.x - width / 2, y: p.y + 0.36 * size)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func typeset(_ text: String, _ size: CGFloat, _ color: CGColor) -> (line: CTLine, width: CGFloat) {
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]))
        return (line, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
    }

    /// The value next to the place it belongs to, where it covers the least.
    private static func drawValue(_ ctx: CGContext, _ text: String, at spot: Vec2, reach: CGFloat, avoiding busy: [Vec2], style: MarkStyle) {
        let pt = style.point * style.size, font = 13 * pt, white = CGColor(gray: 1, alpha: 1)
        let size = CGSize(width: typeset(text, font, white).width + 12 * pt, height: 20 * pt), visible = style.visible.insetBy(dx: 3 * pt, dy: 3 * pt)
        var best: (cost: Double, box: CGRect)?
        for ring in 0..<3 {
            let away = reach + (7 + 14 * CGFloat(ring)) * pt
            for k in 0..<12 {
                let angle = Double(k) / 12 * 2 * .pi, d = Vec2(cos(angle), sin(angle))
                // The nearest edge of the box is `away` from the spot.
                let x = CGFloat(spot.x) + CGFloat(d.x) * (away + size.width / 2), y = CGFloat(spot.y) + CGFloat(d.y) * (away + size.height / 2)
                let wanted = CGRect(x: x - size.width / 2, y: y - size.height / 2, width: size.width, height: size.height)
                let box = wanted.offsetBy(dx: max(0, visible.minX - wanted.minX) + min(0, visible.maxX - wanted.maxX), dy: max(0, visible.minY - wanted.minY) + min(0, visible.maxY - wanted.maxY))
                let room = box.insetBy(dx: -4 * pt, dy: -4 * pt)
                let covered = busy.filter { room.contains($0.cgPoint) }.count + (room.contains(spot.cgPoint) ? 3 : 0)
                let moved = Double(hypot(box.midX - wanted.midX, box.midY - wanted.midY) / pt)
                let cost = 3 * Double(covered) + 0.1 * moved + 1.2 * Double(ring) + 0.4 * abs(d.y)
                if cost < best?.cost ?? .infinity { best = (cost, box) }
            }
        }
        guard let box = best?.box else { return }
        ctx.setLineDash(phase: 0, lengths: [])
        // A short line back to the place, where they are apart.
        let near = CGPoint(x: min(max(CGFloat(spot.x), box.minX), box.maxX), y: min(max(CGFloat(spot.y), box.minY), box.maxY))
        if hypot(near.x - CGFloat(spot.x), near.y - CGFloat(spot.y)) > reach + 10 * pt {
            ctx.setStrokeColor(markLabelColor); ctx.setLineWidth(1.6 * pt)
            ctx.beginPath(); ctx.move(to: near); ctx.addLine(to: spot.cgPoint); ctx.strokePath()
        }
        pill(ctx, text, in: box, font: font, pt: pt, isMirrored: style.isMirrored)
    }

    private static func pill(_ ctx: CGContext, _ text: String, in box: CGRect, font: CGFloat, pt: CGFloat, isMirrored: Bool) {
        let shape = CGPath(roundedRect: box, cornerWidth: box.height / 2, cornerHeight: box.height / 2, transform: nil)
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.setFillColor(markLabelColor); ctx.addPath(shape); ctx.fillPath()
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.9)); ctx.setLineWidth(1.2 * pt); ctx.addPath(shape); ctx.strokePath()
        write(ctx, text, at: CGPoint(x: box.midX, y: box.midY), font: font, isMirrored: isMirrored)
    }

    /// An angle by itself, seen from where it can be seen as it is, in the emptiest corner.
    private static func drawDiagram(_ ctx: CGContext, _ diagram: BodyHighlight.Diagram, text: String?, avoiding busy: [Vec2], style: MarkStyle) {
        let pt = style.point * style.size, side = 58 * pt, gap = 6 * pt, box = CGSize(width: side, height: side + (text == nil ? 0 : 17 * pt)), v = style.visible
        let places = style.corners.map { c -> CGRect in
            let x = c == .topLeft || c == .bottomLeft ? v.minX + gap : v.maxX - gap - box.width, y = c == .topLeft || c == .topRight ? v.minY + gap : v.maxY - gap - box.height
            return CGRect(x: x, y: y, width: box.width, height: box.height)
        }
        func covered(_ r: CGRect) -> Int { busy.filter { r.contains($0.cgPoint) }.count }
        guard let place = places.enumerated().min(by: { (covered($0.element), $0.offset) < (covered($1.element), $1.offset) })?.element else { return }
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.72))
        ctx.addPath(CGPath(roundedRect: place, cornerWidth: 9 * pt, cornerHeight: 9 * pt, transform: nil)); ctx.fillPath()
        func line(_ a: Vec2, _ b: Vec2, _ width: CGFloat, _ color: CGColor, dash: [CGFloat] = []) {
            ctx.setStrokeColor(color); ctx.setLineWidth(width * pt); ctx.setLineDash(phase: 0, lengths: dash.map { $0 * pt })
            ctx.beginPath(); ctx.move(to: a.cgPoint); ctx.addLine(to: b.cgPoint); ctx.strokePath()
        }
        func pie(_ c: Vec2, _ r: Double, _ start: Double, _ sweep: Double) {
            let path = CGMutablePath()
            path.move(to: c.cgPoint); path.addRelativeArc(center: c.cgPoint, radius: CGFloat(r), startAngle: CGFloat(start), delta: CGFloat(sweep)); path.closeSubpath()
            ctx.setFillColor(markColor.copy(alpha: 0.45) ?? markColor); ctx.addPath(path); ctx.fillPath()
        }
        let white = CGColor(gray: 1, alpha: 0.9), unit = Double(pt)
        func title(_ text: String) { write(ctx, text, at: CGPoint(x: place.midX, y: place.minY + 7.5 * pt), font: 6.5 * pt, color: CGColor(gray: 1, alpha: 0.75), isMirrored: style.isMirrored) }
        func joints(_ points: [Vec2]) {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            for p in points { ctx.fillEllipse(in: CGRect(x: p.x - 2 * unit, y: p.y - 2 * unit, width: 4 * unit, height: 4 * unit)) }
        }
        switch diagram {
        case let .turn(angle, hips, toTheRight):
            // The net is ahead: at the top. Whoever faces it has the shoulders along it, the right one on the right.
            let c = Vec2(Double(place.midX), Double(place.minY) + 35 * unit), r = 19 * unit, away = toTheRight ? 1.0 : -1.0
            title("NET")
            line(Vec2(c.x - 21 * unit, c.y - 22.5 * unit), Vec2(c.x + 21 * unit, c.y - 22.5 * unit), 1.4, white)
            // The shoulder that goes back starts on the side to which the body turns.
            func back(_ turn: Double) -> Vec2 { let a = Angle.radians(turn); return Vec2(away * cos(a), sin(a)) }
            let first = hips ?? 0, from = back(first), to = back(angle)
            let sweep = Angle.radians(angle - first) * away
            pie(c, 14 * unit, atan2(from.y, from.x), sweep)
            line(c - from * r, c + from * r, hips == nil ? 1.4 : 2.6, white, dash: hips == nil ? [3, 3] : [])
            line(c - to * r, c + to * r, 4, markColor)
            // The head, and where the chest points.
            let ahead = Vec2(away * sin(Angle.radians(angle)), -cos(Angle.radians(angle)))
            ctx.setFillColor(white)
            ctx.fillEllipse(in: CGRect(x: c.x - 4.5 * unit, y: c.y - 4.5 * unit, width: 9 * unit, height: 9 * unit))
            let tip = c + ahead * (10.5 * unit), root = c + ahead * (3.5 * unit), wide = ahead.perpendicular * (3 * unit)
            ctx.beginPath(); ctx.move(to: tip.cgPoint); ctx.addLine(to: (root + wide).cgPoint); ctx.addLine(to: (root - wide).cgPoint); ctx.closePath(); ctx.fillPath()
        case let .knee(angle):
            // Thigh and shin are about as long, and the foot stays below the hips. A bit of the back shows which end is which.
            title("FROM THE SIDE")
            let limb = 15.5 * unit, half = Angle.radians(angle / 2), foot = Double(place.minY) + 49 * unit
            let knee = Vec2(Double(place.midX) + 0.5 * limb * cos(half) - 1 * unit, foot - limb * sin(half))
            let hip = knee + Vec2(-cos(half), -sin(half)) * limb, ankle = Vec2(hip.x, foot)
            line(hip, hip + Vec2(3 * unit, -max(6 * unit, hip.y - Double(place.minY) - 14 * unit)), 3, white)
            line(ankle, ankle + Vec2(8 * unit, 0), 3, white)
            pie(knee, 10 * unit, atan2(hip.y - knee.y, hip.x - knee.x), -2 * half)
            line(hip, knee, 4, markColor); line(knee, ankle, 4, markColor)
            joints([hip, knee, ankle])
        case let .tilt(angle):
            title("SQUARE-ON")
            let a = Angle.radians(angle), low = Vec2(Double(place.midX) - 15 * unit, Double(place.minY) + 48 * unit), wide = 32 * unit, high = low + Vec2(cos(a), -sin(a)) * wide
            line(low, low + Vec2(wide, 0), 1.4, white, dash: [3, 3])
            pie(low, 17 * unit, 0, -a)
            line(low, high, 4, markColor)
            joints([low, high])
        }
        if let text {
            let font = 13 * pt, wide = min(place.width - 6 * pt, typeset(text, font, white).width + 12 * pt)
            pill(ctx, text, in: CGRect(x: place.midX - wide / 2, y: place.maxY - 22 * pt, width: wide, height: 18 * pt), font: font, pt: pt, isMirrored: style.isMirrored)
        }
    }
}
