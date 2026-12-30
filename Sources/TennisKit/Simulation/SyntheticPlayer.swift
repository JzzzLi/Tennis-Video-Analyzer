import Foundation

/// One stroke in a synthetic scenario.
public struct SyntheticStroke: Sendable, Hashable {
    public var type: StrokeType
    public var contactTime: Double
    /// 0 = poor technique (little turn, no knee bend, late contact...), 1 = textbook.
    public var quality: Double
    public var splitStep: Bool
    /// Outgoing ball speed, m/s.
    public var ballSpeed: Double
    /// Serves: time from letting go of the ball to hitting it, s. The longer, the higher the toss.
    public var tossTime: Double
    /// Where the ball lands on the court (x for a right-hander; mirrored for a left-hander); nil = a usual place.
    public var target: Vec2?
    /// Groundstrokes: how far the shoulders turn away from the net before the swing, degrees; nil = as far as the quality says.
    public var turn: Double?

    public init(type: StrokeType, contactTime: Double, quality: Double, splitStep: Bool = true, ballSpeed: Double = 28, tossTime: Double = 0.95, target: Vec2? = nil, turn: Double? = nil) {
        self.type = type
        self.contactTime = contactTime
        self.quality = quality
        self.splitStep = splitStep
        self.ballSpeed = ballSpeed
        self.tossTime = tossTime
        self.target = target
        self.turn = turn
    }
}

/// A scripted practice session for the procedural player.
public struct SyntheticScenario: Sendable {
    public var strokes: [SyntheticStroke]
    public var duration: Double
    public var fps: Double = 60
    public var heightMeters: Double = 1.80
    public var handedness: Side = .right
    public var view: CameraView = .back
    public var imageWidth: Double = 1280
    public var imageHeight: Double = 720
    public var noisePixels: Double = 1.0
    public var dropoutRate: Double = 0.01
    /// Probability per frame that the "detector" mislabels left/right (to test the repair step).
    public var swapGlitchRate: Double = 0
    public var includeOpponent: Bool = true
    /// How much of the picture's height the player fills.
    public var playerFill: Double = 0.42
    public var seed: UInt64 = 7

    public init(strokes: [SyntheticStroke], duration: Double, fps: Double = 60, view: CameraView = .back,
                handedness: Side = .right) {
        self.strokes = strokes.sorted { $0.contactTime < $1.contactTime }
        self.duration = duration
        self.fps = fps
        self.view = view
        self.handedness = handedness
    }

    /// The demo session: a rally of groundstrokes of varying quality, a volley and a serve.
    public static func demoRally(view: CameraView, handedness: Side = .right, fps: Double = 60) -> SyntheticScenario {
        SyntheticScenario(strokes: [
            SyntheticStroke(type: .forehand, contactTime: 2.6, quality: 0.92, splitStep: true, ballSpeed: 31),
            SyntheticStroke(type: .backhand, contactTime: 5.8, quality: 0.80, splitStep: true, ballSpeed: 27),
            SyntheticStroke(type: .forehand, contactTime: 9.0, quality: 0.35, splitStep: false, ballSpeed: 21),
            SyntheticStroke(type: .backhand, contactTime: 12.2, quality: 0.55, splitStep: true, ballSpeed: 24),
            SyntheticStroke(type: .forehand, contactTime: 15.4, quality: 0.75, splitStep: true, ballSpeed: 28),
            SyntheticStroke(type: .serve, contactTime: 19.6, quality: 0.85, splitStep: false, ballSpeed: 43),
        ], duration: 21.2, fps: fps, view: view, handedness: handedness)
    }

    /// Serve practice: five serves of varying quality, one with a very high and one with a low toss.
    public static func servePractice(view: CameraView, handedness: Side = .right, fps: Double = 60) -> SyntheticScenario {
        SyntheticScenario(strokes: [
            SyntheticStroke(type: .serve, contactTime: 3.2, quality: 0.80, splitStep: false, ballSpeed: 43, tossTime: 0.98, target: Vec2(-0.7, 17.5)),
            SyntheticStroke(type: .serve, contactTime: 8.2, quality: 0.92, splitStep: false, ballSpeed: 47, tossTime: 0.94, target: Vec2(-3.3, 17.4)),
            SyntheticStroke(type: .serve, contactTime: 13.2, quality: 0.35, splitStep: false, ballSpeed: 35, tossTime: 1.35, target: Vec2(-1.8, 19.7)),
            SyntheticStroke(type: .serve, contactTime: 18.2, quality: 0.86, splitStep: false, ballSpeed: 45, tossTime: 0.97, target: Vec2(-2.3, 17.5)),
            SyntheticStroke(type: .serve, contactTime: 23.2, quality: 0.55, splitStep: false, ballSpeed: 39, tossTime: 0.72, target: Vec2(-1.2, 17.2)),
        ], duration: 24.8, fps: fps, view: view, handedness: handedness)
    }

    /// Net play: volleys on both wings and an overhead smash.
    public static func netDrill(view: CameraView, handedness: Side = .right, fps: Double = 60) -> SyntheticScenario {
        SyntheticScenario(strokes: [
            SyntheticStroke(type: .forehandVolley, contactTime: 2.4, quality: 0.85, splitStep: true, ballSpeed: 18),
            SyntheticStroke(type: .backhandVolley, contactTime: 4.9, quality: 0.75, splitStep: true, ballSpeed: 16),
            SyntheticStroke(type: .forehandVolley, contactTime: 7.4, quality: 0.40, splitStep: false, ballSpeed: 14),
            SyntheticStroke(type: .backhandVolley, contactTime: 9.9, quality: 0.60, splitStep: true, ballSpeed: 15),
            SyntheticStroke(type: .overhead, contactTime: 13.0, quality: 0.80, splitStep: false, ballSpeed: 30),
        ], duration: 14.6, fps: fps, view: view, handedness: handedness)
    }
}

/// Pinhole camera looking at the court.
public struct SyntheticCamera: Sendable {
    public var position: Vec3
    public var forward: Vec3
    public var right: Vec3
    public var up: Vec3
    public var focal: Double
    public var cx: Double
    public var cy: Double

    public init(position: Vec3, target: Vec3, focal: Double, imageWidth: Double, imageHeight: Double) {
        self.position = position
        forward = (target - position).normalized
        right = Vec3.up.cross(forward).normalized
        up = forward.cross(right).normalized
        self.focal = focal
        cx = imageWidth / 2
        cy = imageHeight / 2
    }

    public func depth(_ p: Vec3) -> Double { (p - position).dot(forward) }

    /// Field of view across the long side of the image, degrees.
    public var fieldOfViewDegrees: Double { Angle.degrees(2 * atan(max(cx, cy) / focal)) }

    public func project(_ p: Vec3) -> Vec2? {
        let d = p - position
        let z = d.dot(forward)
        guard z > 0.1 else { return nil }
        return Vec2(cx + focal * d.dot(right) / z, cy - focal * d.dot(up) / z)
    }

    /// Standard placements used by the demo and the tests. The player stands at the centre of the
    /// near baseline (court x = 0, y = 0); world: X = player's right, Y = up, Z = towards the net.
    public static func standard(for view: CameraView, imageWidth: Double, imageHeight: Double, playerHeight: Double, fill: Double = 0.42) -> SyntheticCamera {
        let pos: Vec3, target: Vec3
        switch view {
        case .side: pos = Vec3(8.5, 1.3, 0.3); target = Vec3(0, 0.95, 0.3)
        case .sideBack: pos = Vec3(5.6, 2.0, -5.4); target = Vec3(0, 0.9, 0.6)
        case .sideFront: pos = Vec3(5.6, 2.0, 6.0); target = Vec3(0, 0.9, 0)
        case .front: pos = Vec3(0, 3.2, 24.5); target = Vec3(0, 0.9, 0)
        default: pos = Vec3(0, 2.4, -6.6); target = Vec3(0, 0.85, 2.5)
        }
        // Choose the focal length so the player fills that much of the frame height.
        let dist = (Vec3(0, 0.9, 0) - pos).length
        let focal = fill * imageHeight * dist / playerHeight
        return SyntheticCamera(position: pos, target: target, focal: focal, imageWidth: imageWidth, imageHeight: imageHeight)
    }
}

extension CourtCamera {
    /// A simulated camera, as the analysis would describe it.
    public init(_ c: SyntheticCamera) {
        self.init(position: c.position, axes: Axes(right: c.right, up: c.up, forward: c.forward), focal: c.focal, width: 2 * c.cx, height: 2 * c.cy)
    }
}

/// A 3D pose of the procedural player.
public struct SyntheticPose: Sendable {
    public var joints: [Vec3]         // indexed by Joint.rawValue
    public var headYaw: Double        // radians
    public var racketHead: Vec3       // centre of the racket head
    public subscript(_ j: Joint) -> Vec3 { joints[j.rawValue] }
}

/// Procedurally animated tennis player: keyframed trunk rotation, knee bend, hand paths and
/// footwork, with analytic two-bone IK for elbows and knees. Generates ground-truth data for
/// tests and the demo session (no real person is needed).
public final class SyntheticPlayer: @unchecked Sendable {
    public let scenario: SyntheticScenario
    public let camera: SyntheticCamera
    /// Base yaw (radians): 0 = facing +Z (the net). π for the opponent.
    let baseYaw: Double
    let basePosition: Vec3
    let isOpponent: Bool

    private var rootX = ScalarTrack(), rootZ = ScalarTrack()
    private var yawS = ScalarTrack(), yawH = ScalarTrack(), drop = ScalarTrack(), lean = ScalarTrack()
    /// Serves: shoulder line tilted (degrees, + = tossing side up) and trunk leaning sideways (+ = to the tossing side).
    private var tilt = ScalarTrack(), side = ScalarTrack()
    /// Direction of the stance, as a share of the hips' turn (feet stay planted while the hips open).
    private var feet = ScalarTrack()
    private var wristD = PathTrack(), wristN = PathTrack()
    /// 0 = hands free, 1 = non-dominant hand on the grip (two-handed backhand).
    private var grip = ScalarTrack()
    /// 1 = the hitting elbow points up beside the head, so that the forearm hangs down behind the back.
    private var elbowUp = ScalarTrack()
    /// When the hitting elbow stays out at the side however low the hand is: from the trophy position to the hit.
    private var elbowOut: [ClosedRange<Double>] = []
    private var handKeysD: [(t: Double, p: Vec3, v: Vec3?)] = [], handKeysN: [(t: Double, p: Vec3, v: Vec3?)] = []
    private var hops: [(t: Double, height: Double, duration: Double)] = []

    public convenience init(scenario: SyntheticScenario) {
        let cam = SyntheticCamera.standard(for: scenario.view, imageWidth: scenario.imageWidth,
                                           imageHeight: scenario.imageHeight, playerHeight: scenario.heightMeters,
                                           fill: scenario.playerFill)
        self.init(scenario: scenario, camera: cam, baseYaw: 0, basePosition: .zero, isOpponent: false)
    }

    init(scenario: SyntheticScenario, camera: SyntheticCamera, baseYaw: Double, basePosition: Vec3, isOpponent: Bool) {
        self.scenario = scenario
        self.camera = camera
        self.baseYaw = baseYaw
        self.basePosition = basePosition
        self.isOpponent = isOpponent
        buildChoreography()
    }

    /// A far-court opponent who shuffles side to side (exercises the player-selection logic).
    public func makeOpponent() -> SyntheticPlayer {
        var s = scenario
        s.strokes = []
        s.includeOpponent = false
        s.seed = scenario.seed &+ 99
        return SyntheticPlayer(scenario: s, camera: camera, baseYaw: .pi, basePosition: Vec3(0, 0, CourtModel.length), isOpponent: true)
    }

    public var frameTimes: [Double] {
        let n = Int((scenario.duration * scenario.fps).rounded(.down))
        return (0..<n).map { Double($0) / scenario.fps }
    }

    // MARK: Choreography

    private func buildChoreography() {
        let m = scenario.handedness.sign      // mirror for left-handers
        // Hand keys are arm vectors: wrist minus the same-side shoulder, in court axes
        // (x = player's right, y = up, z = towards the net), body heights. Their length stays
        // below the arm's reach (≈0.33) so the elbow never snaps straight.
        let readyD = Vec3(-0.03, -0.20, 0.17), readyN = Vec3(0.03, -0.20, 0.17)
        func keyPose(_ t: Double, ys: Double, yh: Double, d: Double, l: Double = 6, tilt tl: Double = 0, side sd: Double = 0, feet ft: Double? = nil) {
            yawS.add(t, ys * m); yawH.add(t, yh * m); drop.add(t, d); lean.add(t, l)
            tilt.add(t, tl); side.add(t, sd); feet.add(t, (ft ?? 0.4 * yh) * m)
        }
        func hands(_ t: Double, _ dd: Vec3?, _ nn: Vec3?, vD: Vec3? = nil, vN: Vec3? = nil) {
            if let dd { handKeysD.append((t, Vec3(dd.x * m, dd.y, dd.z), vD.map { Vec3($0.x * m, $0.y, $0.z) })) }
            if let nn { handKeysN.append((t, Vec3(nn.x * m, nn.y, nn.z), vN.map { Vec3($0.x * m, $0.y, $0.z) })) }
        }
        func move(_ t: Double, x: Double, z: Double) { rootX.add(t, x); rootZ.add(t, z) }

        // Waiting. (A clip may begin in the middle of the first stroke, so this may lie before its start.)
        let begin = min(0, (scenario.strokes.first?.contactTime ?? 0) - 4.5)
        keyPose(begin, ys: 0, yh: 0, d: 0.01)
        hands(begin, readyD, readyN)
        move(begin, x: 0, z: 0)
        grip.add(begin, 0)
        elbowUp.add(begin, 0)
        if isOpponent {
            // Side-to-side shuffle.
            var t = 0.0
            var side = 1.0
            while t < scenario.duration + 3 {
                move(t + 1.2, x: 1.8 * side, z: 0)
                move(t + 3.0, x: 1.8 * side, z: 0)
                side = -side
                t += 3.0
            }
            finalizeTracks()
            return
        }

        for s in scenario.strokes {
            let tc = s.contactTime
            let q = s.quality.clamped(to: 0...1)
            // Shoulder turn at the end of the backswing, degrees. (Backhands add 10 to it.)
            let turn = s.turn.map { s.type == .backhand ? $0 - 10 : $0 } ?? 35 + 55 * q
            let hipTurn = 0.7 * turn
            let load = 0.015 + 0.075 * q           // knee bend (hip drop), body heights
            let inFront = 0.03 + 0.17 * q          // contact point ahead of the hips, body heights
            let finishH = 0.70 + 0.22 * q          // hand height at the finish, body heights

            switch s.type {
            case .serve:
                // The usual serve: ball released about a second before contact, deepest knee bend some 0.4 s
                // before it, then up off the ground and into the court.
                let toss = s.tossTime, load = tc - 0.42, up = tc - toss + 0.25
                move(tc - toss - 2.2, x: 0, z: 0); move(tc - toss - 1.6, x: 0.6 * m, z: 0)
                move(tc - 0.45, x: 0.6 * m, z: 0); move(tc, x: 0.6 * m, z: 0.36 * q)
                move(tc + 0.35, x: 0.6 * m, z: 0.60 * q); move(tc + 1.2, x: 0.6 * m, z: 0.70 * q)
                keyPose(tc - toss - 1.6, ys: 0, yh: 0, d: 0.01)
                keyPose(tc - toss - 1.1, ys: 75, yh: 70, d: 0.01, l: 2, feet: 62)
                keyPose(tc - toss, ys: 80, yh: 70, d: 0.02, l: 0, tilt: 8, feet: 62)
                keyPose(load, ys: 82, yh: 68, d: 0.015 + 0.10 * q, l: -4, tilt: -4 + 34 * q, side: 0, feet: 62)
                keyPose(tc - 0.14, ys: 50, yh: 35, d: 0.02, l: 0, tilt: -5, side: 10, feet: 62)
                keyPose(tc, ys: 10, yh: 5, d: 0.0, l: 2 + 7 * q, tilt: -10 - 22 * q, side: 4 + 22 * q, feet: 50)
                keyPose(tc + 0.30, ys: -25, yh: -15, d: 0.05, l: 20, tilt: 0, side: 8, feet: 0)
                keyPose(tc + 1.0, ys: 0, yh: 0, d: 0.01)
                hops.append((tc - 0.09, 0.065 * q, 0.28))
                hands(tc - toss - 1.6, readyD, readyN)
                hands(tc - toss - 1.05, Vec3(0.02, -0.22, 0.18), Vec3(0.12, -0.20, 0.16))
                hands(tc - toss - 0.35, Vec3(0.04, -0.30, 0.04), Vec3(0.10, -0.27, 0.10))
                // The tossing arm goes straight up and stays there; the racket hand goes up behind the head.
                hands(up, nil, Vec3(0.04, 0.12 + 0.19 * q, 0.10), vN: .zero)
                hands(load, Vec3(0.03, 0.02 + 0.13 * q, -0.17), nil, vD: .zero)      // trophy: elbow out at shoulder height, bent to a right angle
                if up < load - 0.12 { hands(load - 0.05, nil, Vec3(0.02, 0.10 + 0.19 * q, 0.12), vN: .zero) }
                let serveSpeed = 4.6 + 1.4 * q
                let sDrop = Vec3(0.05, -0.02, -0.16), sAfter = Vec3(-0.08, 0.15, 0.26)
                hands(tc - 0.14, sDrop, Vec3(-0.06, -0.10, 0.18), vD: Vec3(0, 1.4, 0.6))
                elbowOut.append(load...tc)
                elbowUp.add(tc - 0.30, 0); elbowUp.add(tc - 0.12, 1); elbowUp.add(tc - 0.09, 1); elbowUp.add(tc, 0); elbowUp.add(tc + 0.1, 0)
                hands(tc, Vec3(-0.06, 0.16 + 0.135 * q, 0.02 + 0.10 * q), Vec3(-0.10, -0.20, 0.12),
                      vD: (sAfter - sDrop).normalized * serveSpeed)
                hands(tc + 0.10, sAfter, Vec3(-0.10, -0.25, 0.05))
                hands(tc + 0.35, Vec3(-0.22, -0.20, 0.12), Vec3(-0.02, -0.28, 0.05), vD: .zero, vN: .zero)
                hands(tc + 1.0, readyD, readyN)

            case .overhead:
                // Smash: back-pedal under the lob, point at the ball, short trophy, hit.
                move(tc - 1.8, x: 0, z: 0); move(tc - 0.6, x: 0.3 * m, z: -1.2)
                move(tc + 0.4, x: 0.3 * m, z: -1.2); move(tc + 1.6, x: 0, z: 0)
                keyPose(tc - 1.8, ys: 0, yh: 0, d: 0.01)
                keyPose(tc - 0.9, ys: 70, yh: 60, d: 0.03, l: 0)
                keyPose(tc - 0.35, ys: 75, yh: 60, d: 0.02 + 0.06 * q, l: -3)
                keyPose(tc, ys: 10, yh: 5, d: 0.0, l: 10)
                keyPose(tc + 0.30, ys: -25, yh: -15, d: 0.03, l: 16)
                keyPose(tc + 1.2, ys: 0, yh: 0, d: 0.01)
                hands(tc - 1.8, readyD, readyN)
                hands(tc - 0.9, Vec3(0.06, 0.06, -0.08), Vec3(0.10, 0.18, 0.18))
                hands(tc - 0.35, Vec3(0.05, 0.15, -0.10), Vec3(0.06, 0.24, 0.16), vD: .zero)
                let speed = 4.4 + 1.2 * q
                let oDrop = Vec3(0.03, 0.02, -0.16), oAfter = Vec3(-0.08, 0.13, 0.27)
                hands(tc - 0.15, oDrop, Vec3(-0.02, 0.05, 0.20), vD: Vec3(0, 1.4, 0.4))
                hands(tc, Vec3(-0.03, 0.26 + 0.04 * q, 0.12), Vec3(-0.10, -0.18, 0.12),
                      vD: (oAfter - oDrop).normalized * speed)
                hands(tc + 0.10, oAfter, Vec3(-0.10, -0.24, 0.05))
                hands(tc + 0.35, Vec3(-0.22, -0.20, 0.12), Vec3(-0.02, -0.28, 0.05), vD: .zero, vN: .zero)
                hands(tc + 1.2, readyD, readyN)

            case .forehand, .backhand, .forehandVolley, .backhandVolley, .unknown:
                let backhand = s.type == .backhand || s.type == .backhandVolley
                let volley = s.type.isVolley
                let lateral = (backhand ? -1.6 : 1.6) * m
                // Footwork: split step, run to the ball, recover to the centre.
                move(tc - 1.35, x: 0, z: 0)
                move(tc - 0.45, x: lateral, z: volley ? 0.6 : 0)
                move(tc + 0.45, x: lateral, z: volley ? 0.6 : 0)
                move(tc + 1.35, x: 0, z: 0)
                if s.splitStep { hops.append((tc - 1.5, 0.06, 0.24)) }

                if volley {
                    let sx = backhand ? -1.0 : 1.0
                    keyPose(tc - 0.7, ys: 0, yh: 0, d: 0.02)
                    keyPose(tc - 0.25, ys: sx * 30, yh: sx * 15, d: load)
                    keyPose(tc, ys: sx * 10, yh: 0, d: load)
                    keyPose(tc + 0.6, ys: 0, yh: 0, d: 0.02)
                    hands(tc - 0.7, readyD, readyN)
                    // Short punch: forward and slightly down, firm finish.
                    let punch = 2.4 + 0.8 * q
                    if backhand {
                        hands(tc - 0.25, Vec3(-0.20, -0.02, 0.10), Vec3(-0.04, -0.08, 0.20), vD: .zero)
                        hands(tc, Vec3(-0.12, -0.09, 0.26), Vec3(0.10, -0.14, 0.10), vD: Vec3(0.1, -0.25, 0.95).normalized * punch)
                        hands(tc + 0.12, Vec3(-0.09, -0.14, 0.30), Vec3(0.14, -0.16, 0.06), vD: .zero)
                    } else {
                        hands(tc - 0.25, Vec3(0.15, -0.02, 0.02), Vec3(0.12, -0.10, 0.18), vD: .zero)
                        hands(tc, Vec3(0.12, -0.08, 0.24), Vec3(-0.06, -0.14, 0.12), vD: Vec3(-0.1, -0.25, 0.95).normalized * punch)
                        hands(tc + 0.12, Vec3(0.10, -0.13, 0.30), Vec3(-0.10, -0.16, 0.08), vD: .zero)
                    }
                    hands(tc + 0.6, readyD, readyN)
                    continue
                }

                let sx = backhand ? -1.0 : 1.0
                keyPose(tc - 1.6, ys: 0, yh: 0, d: 0.01)
                keyPose(tc - 0.95, ys: 0, yh: 0, d: 0.01)
                keyPose(tc - 0.42, ys: sx * (backhand ? turn + 10 : turn), yh: sx * hipTurn, d: load)
                keyPose(tc - 0.18, ys: sx * (turn - 10), yh: sx * (hipTurn - 12), d: load, l: 8)
                keyPose(tc, ys: sx * (backhand ? 12 : 5), yh: -sx * 5, d: load * 0.5, l: 10)
                keyPose(tc + 0.12, ys: -sx * 15, yh: -sx * 15, d: load * 0.3, l: 8)
                keyPose(tc + 0.40, ys: -sx * 30, yh: -sx * 25, d: 0.01, l: 6)
                keyPose(tc + 1.1, ys: 0, yh: 0, d: 0.01)

                hands(tc - 1.6, readyD, readyN)
                hands(tc - 0.95, readyD, readyN)
                let swingSpeed = 3.6 + 1.4 * q          // arm-vector speed at contact, body heights / s
                if backhand {
                    // Two-handed backhand: the non-dominant hand rides on the grip (see `grip`).
                    grip.add(tc - 0.95, 0); grip.add(tc - 0.65, 1); grip.add(tc + 0.50, 1); grip.add(tc + 1.1, 0)
                    // With both hands on it the racket goes no further back than the shoulders take it: an arm can't reach through the chest.
                    let less = Angle.radians(max(0, 86 - turn))
                    let slot = Self.rotateY(less, Vec3(-0.17, -0.22, -0.10)), after = Vec3(-0.12, -0.06, 0.26)
                    hands(tc - 0.42, Self.rotateY(less, Vec3(-0.19, -0.04, -0.20)), nil, vD: .zero)
                    hands(tc - 0.18, slot, nil)
                    hands(tc, Vec3(-0.21, -0.20, inFront - 0.06), nil, vD: (after - slot).normalized * (0.9 * swingSpeed))
                    hands(tc + 0.10, after, nil)
                    hands(tc + 0.40, Vec3(0.10, finishH - 0.80, 0.05), nil, vD: .zero)
                } else {
                    let slot = Vec3(0.10, -0.27, -0.10), after = Vec3(0.02, -0.10, 0.27)
                    hands(tc - 0.42, Vec3(0.10, -0.02, -0.25), Vec3(0.22, -0.06, 0.12), vD: .zero, vN: .zero)
                    hands(tc - 0.18, slot, Vec3(0.10, -0.20, 0.12))
                    hands(tc, Vec3(0.13, -0.23, inFront - 0.03), Vec3(-0.08, -0.22, 0.10),
                          vD: (after - slot).normalized * swingSpeed)
                    hands(tc + 0.10, after, Vec3(-0.12, -0.22, 0.02))
                    hands(tc + 0.40, Vec3(-0.29, finishH - 0.82, -0.05), Vec3(-0.05, -0.15, 0.10), vD: .zero, vN: .zero)
                }
                hands(tc + 1.1, readyD, readyN)
            }
        }
        finalizeTracks()
    }

    private func finalizeTracks() {
        rootX.finalize(); rootZ.finalize(); yawS.finalize(); yawH.finalize(); drop.finalize(); lean.finalize()
        tilt.finalize(); side.finalize(); feet.finalize()
        grip.finalize()
        elbowUp.finalize()
        // The arms turn with the trunk: store hand keys in the trunk's frame so the hands sweep
        // arcs around the body between keys (and the trunk's rotation adds to the hand speed).
        for (keys, isD) in [(handKeysD, true), (handKeysN, false)] {
            for k in keys {
                let yaw = -Angle.radians(yawS.value(k.t))
                let p = Self.rotateY(yaw, k.p), v = k.v.map { Self.rotateY(yaw, $0) }
                if isD { wristD.add(k.t, p, velocity: v) } else { wristN.add(k.t, p, velocity: v) }
            }
        }
        handKeysD = []; handKeysN = []
        wristD.finalize(); wristN.finalize()
    }

    /// Rotates a court-axes offset by a yaw angle (radians) about the vertical axis.
    static func rotateY(_ yaw: Double, _ a: Vec3) -> Vec3 {
        let c = cos(yaw), s = sin(yaw)
        return Vec3(c * a.x + s * a.z, a.y, -s * a.x + c * a.z)
    }

    // MARK: Pose

    public func pose(at t: Double) -> SyntheticPose {
        let H = scenario.heightMeters
        let dom = scenario.handedness
        let rx = rootX.value(t), rz = rootZ.value(t)
        var hop = 0.0
        for h in hops where t >= h.t && t <= h.t + h.duration {
            hop = max(hop, h.height * H * sin(.pi * (t - h.t) / h.duration))
        }
        let thetaS = baseYaw + Angle.radians(yawS.value(t))
        let thetaH = baseYaw + Angle.radians(yawH.value(t))
        let leanR = Angle.radians(lean.value(t))
        func R(_ th: Double) -> Vec3 { Vec3(cos(th), 0, -sin(th)) }
        func F(_ th: Double) -> Vec3 { Vec3(sin(th), 0, cos(th)) }
        // Local (player) frame -> world: rotate court-frame offsets by the base yaw.
        func world(_ local: Vec3) -> Vec3 {
            let c = cos(baseYaw), s = sin(baseYaw)
            return basePosition + Vec3(c * local.x + s * local.z, local.y, -s * local.x + c * local.z)
        }

        var j = [Vec3](repeating: .zero, count: Joint.count)
        let d = drop.value(t) * H
        let rootPos = world(Vec3(rx, 0, rz)) + Vec3(0, 0.53 * H - d + hop, 0)
        j[Joint.root.rawValue] = rootPos
        j[Joint.leftHip.rawValue] = rootPos - R(thetaH) * (0.055 * H)
        j[Joint.rightHip.rawValue] = rootPos + R(thetaH) * (0.055 * H)
        // Sideways lean and tilt: towards the tossing side, away from the hitting hand.
        let sideR = Angle.radians(side.value(t)), tiltR = Angle.radians(tilt.value(t))
        let trunk = (Vec3.up * cos(leanR) + F(thetaS) * sin(leanR) - R(thetaS) * (dom.sign * tan(sideR))).normalized
        let neck = rootPos + trunk * (0.29 * H)
        j[Joint.neck.rawValue] = neck
        let hittingSide = R(thetaS) * (dom.sign * cos(tiltR)) - Vec3.up * sin(tiltR)
        j[Joint.shoulder(dom).rawValue] = neck + hittingSide * (0.10 * H)
        j[Joint.shoulder(dom.opposite).rawValue] = neck - hittingSide * (0.10 * H)

        let headYaw = baseYaw + 0.6 * (thetaS - baseYaw)
        j[Joint.nose.rawValue] = neck + Vec3.up * (0.105 * H) + F(headYaw) * (0.055 * H)
        j[Joint.leftEye.rawValue] = neck + Vec3.up * (0.12 * H) + F(headYaw) * (0.045 * H) - R(headYaw) * (0.03 * H)
        j[Joint.rightEye.rawValue] = neck + Vec3.up * (0.12 * H) + F(headYaw) * (0.045 * H) + R(headYaw) * (0.03 * H)
        j[Joint.leftEar.rawValue] = neck + Vec3.up * (0.105 * H) - F(headYaw) * (0.005 * H) - R(headYaw) * (0.07 * H)
        j[Joint.rightEar.rawValue] = neck + Vec3.up * (0.105 * H) - F(headYaw) * (0.005 * H) + R(headYaw) * (0.07 * H)

        // Hands: arm vectors from the shoulders (court axes, body heights), then two-bone IK.
        func armWorld(_ a: Vec3) -> Vec3 { Self.rotateY(thetaS, a) * H }
        let domShoulder = dom == .right ? Joint.rightShoulder : .leftShoulder
        let ndShoulder = dom == .right ? Joint.leftShoulder : .rightShoulder
        let wd = j[domShoulder.rawValue] + armWorld(wristD.value(t))
        var wn = j[ndShoulder.rawValue] + armWorld(wristN.value(t))
        let g = grip.value(t).clamped(to: 0...1)
        if g > 0 {
            // Two-handed grip: the top hand sits just above the bottom hand on the handle.
            let onGrip = wd + armWorld(Vec3(-0.03 * dom.sign, 0.02, 0.0))
            wn = wn * (1 - g) + onGrip * g
        }
        let outD = R(thetaS) * dom.sign, outN = -outD
        func elbowPole(_ shoulder: Vec3, _ wrist: Vec3, _ out: Vec3, staysOut: Bool = false) -> Vec3 {
            staysOut || wrist.y > shoulder.y ? out * 1.0 - F(thetaS) * 0.5 + Vec3.up * 0.1 : Vec3(0, -1, 0) + out * 0.5 - F(thetaS) * 0.2
        }
        let up = elbowUp.value(t).clamped(to: 0...1)
        let (ed, wdS) = Self.ik(base: j[domShoulder.rawValue], target: wd, l1: 0.186 * H, l2: 0.146 * H,
                                pole: elbowPole(j[domShoulder.rawValue], wd, outD, staysOut: elbowOut.contains { $0.contains(t) }) * (1 - up) + (outD * 0.6 + Vec3.up * 0.8 + F(thetaS) * 0.1) * up)
        let (en, wnS) = Self.ik(base: j[ndShoulder.rawValue], target: wn, l1: 0.186 * H, l2: 0.146 * H,
                                pole: elbowPole(j[ndShoulder.rawValue], wn, outN))
        j[Joint.elbow(dom).rawValue] = ed; j[Joint.wrist(dom).rawValue] = wdS
        j[Joint.elbow(dom.opposite).rawValue] = en; j[Joint.wrist(dom.opposite).rawValue] = wnS

        // Feet: stance around the root, stepping while moving.
        let vxz = Vec2(rootX.value(t + 0.02) - rootX.value(t - 0.02), rootZ.value(t + 0.02) - rootZ.value(t - 0.02)) / 0.04
        let speed = vxz.length
        let phase = 2 * Double.pi * 3.4 * t
        let stepLift = 0.07 * min(1, speed / 1.5)
        let footYaw = baseYaw + Angle.radians(feet.value(t))
        for side in Side.allCases {
            let lift = max(0, (side == .left ? 1 : -1) * sin(phase)) * stepLift + hop * 1.2
            let foot = world(Vec3(rx, 0, rz)) + R(footYaw) * (side.sign * 0.13 * H) + Vec3(0, 0.039 * H + lift, 0)
            let hip = j[Joint.hip(side).rawValue]
            let (knee, ankle) = Self.ik(base: hip, target: foot, l1: 0.245 * H, l2: 0.246 * H, pole: F(thetaH))
            j[Joint.knee(side).rawValue] = knee
            j[Joint.ankle(side).rawValue] = ankle
        }

        // Racket: extends from the hitting hand along the forearm, angled outwards.
        let forearm = (wdS - ed).normalized
        // Low hands hold the racket out to the side; with the hand high above the shoulder it points up.
        let above = ((wdS.y - j[domShoulder.rawValue].y) / (0.2 * H)).clamped(to: 0...1)
        let racketDir = (forearm + outD * (0.6 - 0.7 * above) + Vec3.up * (0.1 + 0.7 * above)).normalized
        let racketHead = wdS + racketDir * 0.48
        return SyntheticPose(joints: j, headYaw: headYaw, racketHead: racketHead)
    }

    /// Analytic two-bone inverse kinematics. Returns (middle joint, end effector).
    static func ik(base: Vec3, target: Vec3, l1: Double, l2: Double, pole: Vec3) -> (Vec3, Vec3) {
        let reach = (l1 + l2) * 0.999
        var dir = target - base
        var dist = dir.length
        var end = target
        if dist > reach { dir = dir.normalized; end = base + dir * reach; dist = reach }
        if dist < max(1e-6, abs(l1 - l2) * 1.001) {
            dist = max(abs(l1 - l2) * 1.001, 1e-3)
            end = base + (dir.length > 1e-9 ? dir.normalized : Vec3(0, -1, 0)) * dist
        }
        let u = (end - base) / dist
        let a = (l1 * l1 - l2 * l2 + dist * dist) / (2 * dist)
        let h = max(0, l1 * l1 - a * a).squareRoot()
        var w = pole - u * pole.dot(u)
        if w.length < 1e-6 { w = abs(u.y) < 0.9 ? Vec3.up.cross(u) : Vec3(1, 0, 0).cross(u) }
        return (base + u * a + w.normalized * h, end)
    }

    // MARK: Observations

    /// What a 2D pose detector would report for this frame: projected joints with noise,
    /// realistic visibility of face landmarks, random dropouts and optional left/right flips.
    public func observedSkeleton(at t: Double, frameIndex: Int) -> Skeleton? {
        var rng = SeededRandom(seed: scenario.seed &+ UInt64(frameIndex) &* 7919 &+ (isOpponent ? 13 : 0))
        let p = pose(at: t)
        let toCamera = (camera.position - p[.neck])
        let flat = Vec3(toCamera.x, 0, toCamera.z).normalized
        let faceDir = Vec3(sin(p.headYaw), 0, cos(p.headYaw))
        let faceDot = faceDir.dot(flat)
        let rightDir = Vec3(cos(p.headYaw), 0, -sin(p.headYaw))
        var sk = Skeleton()
        var inside = 0
        for j in Joint.allCases {
            guard let q = camera.project(p[j]) else { continue }
            var conf: Float = 0.85
            switch j {
            case .nose, .leftEye, .rightEye:
                conf = faceDot > 0.15 ? 0.8 : (faceDot > -0.25 ? 0.35 : 0.05)
                if j != .nose {
                    let sideDot = (j == .leftEye ? -rightDir : rightDir).dot(flat)
                    if faceDot < 0.5 && sideDot < -0.2 { conf = 0.05 }
                }
            case .leftEar, .rightEar:
                let out = j == .leftEar ? -rightDir : rightDir
                conf = out.dot(flat) > -0.35 ? 0.7 : 0.05
            default:
                break
            }
            if rng.uniform() < scenario.dropoutRate { continue }
            let noisy = Vec2(q.x + rng.gaussian() * scenario.noisePixels, q.y + rng.gaussian() * scenario.noisePixels)
            guard noisy.x >= 0, noisy.y >= 0, noisy.x < scenario.imageWidth, noisy.y < scenario.imageHeight else { continue }
            inside += 1
            sk.set(j, noisy, confidence: conf)
        }
        guard inside >= 6 else { return nil }
        if scenario.swapGlitchRate > 0, rng.uniform() < scenario.swapGlitchRate { sk = sk.mirroredLabels() }
        return sk
    }

    /// What a close look at this frame would say about how the trunk lies in space. As with real people the angles are about right,
    /// but on a back that has turned past the camera it is chance which side seems to be the nearer one.
    public func observedLook(at t: Double, frameIndex: Int) -> BodyLook {
        var rng = SeededRandom(seed: scenario.seed &+ UInt64(frameIndex) &* 104_729 &+ 3)
        let p = pose(at: t), sight = p[.neck] - camera.position, ahead = Vec3(sight.x, 0, sight.z).normalized, across = Vec3.up.cross(ahead).normalized
        func angle(_ left: Joint, _ right: Joint) -> Double { let d = p[right] - p[left]; return Angle.degrees(atan2(-d.dot(ahead), d.dot(across))) }
        let shoulders = angle(.leftShoulder, .rightShoulder), hips = angle(.leftHip, .rightHip)
        // Looks that lie close together are mostly off in the same way.
        var slow = SeededRandom(seed: scenario.seed &+ UInt64(max(0, t) / 0.6) &* 15_485_863 &+ 5)
        let offS = 7 * slow.gaussian() + 8 * rng.gaussian(), offH = 7 * slow.gaussian() + 8 * rng.gaussian()
        let yaw = Angle.degrees(atan2(-ahead.x, ahead.z)), isPast = abs(shoulders) < 90 && shoulders * yaw < 0
        let way = rng.uniform() < (isPast ? 0.5 : 0.04) ? -1.0 : 1
        return BodyLook(frame: frameIndex, shoulders: way * (BodyLook.seen(shoulders) + offS), hips: way * (BodyLook.seen(hips) + offH))
    }
}

// MARK: - Keyframe tracks

/// Scalar keyframes with shape-preserving cubic (PCHIP) interpolation: motion flows through
/// intermediate keys (no stop at every key) without overshooting, and holds stay still.
struct ScalarTrack: Sendable {
    private(set) var keys: [(t: Double, v: Double)] = []
    private var slopes: [Double] = []
    mutating func add(_ t: Double, _ v: Double) { keys.append((t, v)) }
    mutating func finalize() {
        keys.sort { $0.t < $1.t }
        var out: [(t: Double, v: Double)] = []
        for k in keys { if let last = out.last, abs(last.t - k.t) < 1e-6 { out[out.count - 1] = k } else { out.append(k) } }
        keys = out
        // Fritsch–Butland tangents.
        let n = keys.count
        slopes = [Double](repeating: 0, count: n)
        guard n >= 3 else { return }
        for i in 1..<(n - 1) {
            let h0 = keys[i].t - keys[i - 1].t, h1 = keys[i + 1].t - keys[i].t
            let d0 = (keys[i].v - keys[i - 1].v) / h0, d1 = (keys[i + 1].v - keys[i].v) / h1
            guard d0 * d1 > 0 else { continue }
            slopes[i] = 3 * (h0 + h1) / ((2 * h1 + h0) / d0 + (h1 + 2 * h0) / d1)
        }
    }
    func value(_ t: Double) -> Double {
        guard let first = keys.first else { return 0 }
        if t <= first.t { return first.v }
        guard let last = keys.last, t < last.t else { return keys.last!.v }
        var lo = 0, hi = keys.count - 1
        while hi - lo > 1 { let mid = (lo + hi) / 2; if keys[mid].t <= t { lo = mid } else { hi = mid } }
        let a = keys[lo], b = keys[hi]
        let dt = b.t - a.t
        let s = (t - a.t) / dt
        let s2 = s * s, s3 = s2 * s
        let h00 = 2 * s3 - 3 * s2 + 1, h10 = s3 - 2 * s2 + s, h01 = -2 * s3 + 3 * s2, h11 = s3 - s2
        let ma = lo < slopes.count ? slopes[lo] : 0, mb = hi < slopes.count ? slopes[hi] : 0
        return a.v * h00 + ma * dt * h10 + b.v * h01 + mb * dt * h11
    }
}

/// 3D keyframes with cubic Hermite interpolation: smooth, continuous velocity. Keys may carry an
/// explicit velocity (units per second); otherwise a Catmull–Rom tangent is used.
struct PathTrack: Sendable {
    private(set) var keys: [(t: Double, p: Vec3, v: Vec3?)] = []
    mutating func add(_ t: Double, _ p: Vec3, velocity: Vec3? = nil) { keys.append((t, p, velocity)) }
    mutating func finalize() {
        keys.sort { $0.t < $1.t }
        var out: [(t: Double, p: Vec3, v: Vec3?)] = []
        for k in keys { if let last = out.last, abs(last.t - k.t) < 1e-6 { out[out.count - 1] = k } else { out.append(k) } }
        keys = out
    }
    private func tangent(_ i: Int) -> Vec3 {
        if let v = keys[i].v { return v }
        guard i > 0, i < keys.count - 1 else { return .zero }
        let prev = keys[i - 1], cur = keys[i], next = keys[i + 1]
        if (cur.p - prev.p).length < 1e-6 || (next.p - cur.p).length < 1e-6 { return .zero }   // holds stay still
        return (next.p - prev.p) / (next.t - prev.t)
    }
    func value(_ t: Double) -> Vec3 {
        guard let first = keys.first else { return .zero }
        if t <= first.t { return first.p }
        guard let last = keys.last, t < last.t else { return keys.last!.p }
        var lo = 0, hi = keys.count - 1
        while hi - lo > 1 { let mid = (lo + hi) / 2; if keys[mid].t <= t { lo = mid } else { hi = mid } }
        let a = keys[lo], b = keys[hi]
        let dt = b.t - a.t
        let s = (t - a.t) / dt
        let s2 = s * s, s3 = s2 * s
        let h00 = 2 * s3 - 3 * s2 + 1, h10 = s3 - 2 * s2 + s, h01 = -2 * s3 + 3 * s2, h11 = s3 - s2
        return a.p * h00 + tangent(lo) * (h10 * dt) + b.p * h01 + tangent(hi) * (h11 * dt)
    }
}
