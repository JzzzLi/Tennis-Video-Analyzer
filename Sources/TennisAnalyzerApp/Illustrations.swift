import SwiftUI
import TennisKit

/// A player drawn from the simulated player's movements: no picture of a real person is needed.
struct Figure: Sendable {
    /// Seen from the side with the net to the right: meters from the middle of the baseline, y up.
    var joints: [CGPoint]
    var racket: CGPoint
    var ball: CGPoint?

    subscript(_ j: Joint) -> CGPoint { joints[j.rawValue] }

    /// How far the figure and its racket reach to the left and to the right of its hips.
    var reach: (left: CGFloat, right: CGFloat) {
        let x = joints.map(\.x), middle = self[.root].x
        return (middle - min((x.min() ?? middle) - 0.06, racket.x - 0.17), max((x.max() ?? middle) + 0.06, racket.x + 0.17) - middle)
    }

    init(_ player: SyntheticPlayer, _ ball: SyntheticBall, at time: Double) {
        let pose = player.pose(at: time)
        func flat(_ p: Vec3) -> CGPoint { CGPoint(x: p.z, y: p.y) }
        joints = Joint.allCases.map { flat(pose[$0]) }
        racket = flat(pose.racketHead)
        self.ball = ball.position(at: time).map(flat)
    }

    /// One serve in five pictures: release, trophy position, racket drop, contact, finish.
    static let serve: [Figure] = {
        var scenario = SyntheticScenario.servePractice(view: .side)
        scenario.strokes = [SyntheticStroke(type: .serve, contactTime: 3, quality: 0.95, splitStep: false, ballSpeed: 45, tossTime: 0.95)]
        scenario.duration = 5
        let player = SyntheticPlayer(scenario: scenario), ball = SyntheticBall(player: player)
        return [-0.86, -0.42, -0.21, -0.004, 0.36].map { Figure(player, ball, at: 3 + $0) }
    }()

    /// Forehand and backhand at contact.
    static let groundstrokes: [Figure] = {
        let player = SyntheticPlayer(scenario: .demoRally(view: .side)), ball = SyntheticBall(player: player)
        return [StrokeType.forehand, .backhand].compactMap { type in
            player.scenario.strokes.filter { $0.type == type }.max { $0.quality < $1.quality }.map { Figure(player, ball, at: $0.contactTime - 0.01) }
        }
    }()

    /// - Parameters:
    ///   - origin: where the ground under the player's hips is.
    ///   - scale: points per meter.
    func draw(_ ctx: inout GraphicsContext, origin: CGPoint, scale: CGFloat, color: Color, opacity: Double = 1, racketColor: Color, showsBall: Bool = true) {
        let middle = self[.root].x
        func at(_ p: CGPoint) -> CGPoint { CGPoint(x: origin.x + (p.x - middle) * scale, y: origin.y - p.y * scale) }
        // The figure becomes see-through as a whole: its parts must not shine through each other.
        var whole = ctx
        whole.opacity = opacity
        whole.drawLayer { layer in
            func limb(_ points: [Joint], _ width: CGFloat, _ shade: Double) {
                var path = Path()
                path.addLines(points.map { at(self[$0]) })
                layer.stroke(path, with: .color(color.opacity(shade)), style: StrokeStyle(lineWidth: width * scale, lineCap: .round, lineJoin: .round))
            }
            // The far side of the body a little darker.
            var behind = layer
            behind.opacity = 0.62
            behind.drawLayer { far in
                for (points, width) in [([Joint.leftHip, .leftKnee, .leftAnkle], 0.12), ([.leftShoulder, .leftElbow, .leftWrist], 0.085)] {
                    var path = Path()
                    path.addLines(points.map { at(self[$0]) })
                    far.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width * scale, lineCap: .round, lineJoin: .round))
                }
            }
            var torso = Path()
            torso.addLines([.leftShoulder, .rightShoulder, .rightHip, .leftHip].map { at(self[$0]) })
            torso.closeSubpath()
            layer.fill(torso, with: .color(color))
            layer.stroke(torso, with: .color(color), style: StrokeStyle(lineWidth: 0.13 * scale, lineJoin: .round))
            limb([.rightHip, .rightKnee, .rightAnkle], 0.125, 1)
            // Head: a little beyond the neck, in line with the trunk.
            let neck = self[.neck], root = self[.root], l = max(0.01, hypot(neck.x - root.x, neck.y - root.y))
            let head = at(CGPoint(x: neck.x + (neck.x - root.x) / l * 0.20, y: neck.y + (neck.y - root.y) / l * 0.20)), r = 0.115 * scale
            layer.fill(Path(ellipseIn: CGRect(x: head.x - r, y: head.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
            // Racket: handle, and an oval along it.
            let hand = at(self[.rightWrist]), end = at(racket), angle = atan2(end.y - hand.y, end.x - hand.x)
            var handle = Path()
            handle.move(to: hand)
            handle.addLine(to: CGPoint(x: end.x - cos(angle) * 0.14 * scale, y: end.y - sin(angle) * 0.14 * scale))
            layer.stroke(handle, with: .color(racketColor), style: StrokeStyle(lineWidth: max(1.2, 0.035 * scale), lineCap: .round))
            let oval = Path(ellipseIn: CGRect(x: -0.17 * scale, y: -0.125 * scale, width: 0.34 * scale, height: 0.25 * scale))
                .applying(CGAffineTransform(rotationAngle: angle)).applying(CGAffineTransform(translationX: end.x, y: end.y))
            layer.fill(oval, with: .color(racketColor.opacity(0.18)))
            layer.stroke(oval, with: .color(racketColor), lineWidth: max(1.2, 0.03 * scale))
            limb([.rightShoulder, .rightElbow, .rightWrist], 0.09, 1)
        }
        if showsBall, let ball {
            let p = at(ball), r = max(2.5, 0.055 * scale)
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(Theme.ball))
        }
    }
}

/// A serve from the toss to the finish, in five pictures side by side.
struct ServeSequence: View {
    var body: some View {
        Canvas { ctx, size in
            let figures = Figure.serve
            // The first one holds the racket behind the body, the last one in front.
            let gaps = CGFloat(figures.count - 1), left = figures[0].reach.left, right = figures[figures.count - 1].reach.right
            // The ball at contact is at about 2.8 m.
            let scale = min(size.height / 3.15, size.width / (0.98 * gaps + left + right))
            let step = (size.width - (left + right) * scale) / gaps, ground = size.height - 0.10 * scale
            var line = Path()
            line.move(to: CGPoint(x: 0, y: ground + 0.05 * scale)); line.addLine(to: CGPoint(x: size.width, y: ground + 0.05 * scale))
            ctx.stroke(line, with: .color(.white.opacity(0.25)), lineWidth: 1.5)
            for (i, f) in figures.enumerated() {
                f.draw(&ctx, origin: CGPoint(x: left * scale + step * CGFloat(i), y: ground), scale: scale, color: .white,
                       opacity: [0.42, 0.62, 0.62, 1, 0.42][i], racketColor: .white)
            }
        }
        .accessibilityLabel("Drawing of a serve in five steps, from the toss to the finish")
    }
}

/// A single figure, for small pictures.
struct FigureIcon: View {
    var figure: Figure
    var color: Color
    /// Starts at the left edge instead of standing in the middle, to line up with text below.
    var isLeading = false
    var body: some View {
        Canvas { ctx, size in
            let all = figure.joints + [figure.racket] + [figure.ball].compactMap { $0 }
            let top = (all.map(\.y).max() ?? 2) + 0.2, scale = (size.height - 6) / top
            figure.draw(&ctx, origin: CGPoint(x: isLeading ? figure.reach.left * scale : size.width / 2, y: size.height - 3), scale: scale, color: color, racketColor: color)
        }
        .accessibilityHidden(true)
    }
}
