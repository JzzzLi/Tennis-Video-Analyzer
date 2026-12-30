import Foundation
import Testing
@testable import TennisKit

/// What real footage taught about measuring: a joint that is not really seen must not become a fault of the player.
@Suite("Measuring only what is seen") struct MeasuringTests {

    @Test("A nose far from the neck is left out")
    func strayHead() {
        var frames = (0..<30).map { f -> Skeleton? in
            var s = PlayerReturnTests.body(at: 600, 400, height: 210, frame: f)
            for j in [Joint.nose, .leftEye] { s.confidences[j.rawValue] = 0.6 }
            return s
        }
        let size = BodyScale.estimate(frames, sampleRate: 30), own = frames[11]!.points[Joint.nose.rawValue]
        frames[12]!.set(.nose, own + Vec2(30, -140), confidence: 0.5)
        StrayJoints.removeFarHead(&frames, bodyHeight: size)
        #expect(frames[12]?[.nose] == nil)
        #expect(frames[12]?[.leftEye] != nil)
        #expect(frames[11]?[.nose] == own)
    }

    @Test("Feet below the picture are not measured")
    func cutFeet() {
        var body = PlayerReturnTests.body(at: 600, 400, height: 210, frame: 0)
        let feet = Side.allCases.map { body.points[Joint.ankle($0).rawValue].y }, low = feet.max()!
        // The whole body in the picture: nothing changes.
        var people = [[body]]
        StrayJoints.removeCutFeet(&people, height: low + 60)
        #expect(people[0][0] == body)
        // The picture ends at the ankles.
        StrayJoints.removeCutFeet(&people, height: low + 3)
        #expect(Side.allCases.allSatisfy { people[0][0][.ankle($0)] == nil })
        #expect(Side.allCases.allSatisfy { people[0][0][.knee($0)] != nil })
        // Guessed close to the edge.
        for side in Side.allCases { body.confidences[Joint.ankle(side).rawValue] = 0.4 }
        people = [[body]]
        StrayJoints.removeCutFeet(&people, height: low + 20)
        #expect(Side.allCases.allSatisfy { people[0][0][.ankle($0)] == nil })
    }

    /// The arm is seen stretched in the first pictures, which tells how long it is, and then as given.
    static func arm(elbow: Vec2, hand: Vec2) -> Double? {
        let h = 210.0
        let frames = (0..<60).map { f -> Skeleton? in
            var s = PlayerReturnTests.body(at: 600, 400, height: h, frame: 0)
            let shoulder = s.points[Joint.rightShoulder.rawValue]
            let (e, w) = f < 30 ? (Vec2(BodyModel.upperArmRatio, 0), Vec2(BodyModel.upperArmRatio + BodyModel.forearmRatio, 0)) : (elbow, hand)
            s.set(.rightElbow, shoulder + e * h, confidence: 0.9)
            s.set(.rightWrist, shoulder + w * h, confidence: 0.9)
            return s
        }
        let kin = Kinematics(series: PoseSeries(frames: frames, times: (0..<60).map { Double($0) / 30 }, sampleRate: 30))
        return MetricExtractor.armExtension(kin, .right, 48)
    }

    @Test("An arm that reaches away from the camera is not a bent arm")
    func armExtension() throws {
        let upper = BodyModel.upperArmRatio, fore = BodyModel.forearmRatio
        // Stretched across the picture, and bent at a right angle in it.
        #expect(try #require(Self.arm(elbow: Vec2(upper, 0), hand: Vec2(upper + fore, 0))) > 0.95)
        let bent = try #require(Self.arm(elbow: Vec2(0, upper), hand: Vec2(fore, upper)))
        #expect(abs(bent - (upper * upper + fore * fore).squareRoot() / (upper + fore)) < 0.05)
        // Pointing a little away from the camera it is still seen to be straight; far away nobody can tell.
        #expect(try #require(Self.arm(elbow: Vec2(0.93 * upper, 0), hand: Vec2(0.93 * (upper + fore), 0))) > 0.95)
        #expect(Self.arm(elbow: Vec2(0.3 * upper, 0), hand: Vec2(0.3 * (upper + fore), 0)) == nil)
    }

    /// The picture of the finish is taken when the hand has come to its end, not when it was lost from sight.
    @Test("The follow-through is over when the hand is far from the hit", arguments: [CameraView.back, .sideBack, .side])
    func finish(view: CameraView) throws {
        let (player, report) = try SyntheticAnalysisTests.analyze(.demoRally(view: view))
        for truth in player.scenario.strokes where truth.type.isGroundstroke {
            let found = try #require(SyntheticAnalysisTests.match(truth, in: report)), time = try #require(found.moment(.finish)).time
            #expect((0.11...0.56).contains(time - found.contactTime) && found.endTime >= time)
            func way(_ t: Double) -> Double {
                let hit = player.pose(at: truth.contactTime), p = player.pose(at: t), hand = Joint.wrist(player.scenario.handedness)
                return (p[hand] - p[.neck]).distance(to: hit[hand] - hit[.neck])
            }
            let most = stride(from: 0.12, through: 0.55, by: 0.01).map { way(truth.contactTime + $0) }.max()!
            // (From the side the picture doesn't show how far the hand goes across.)
            #expect(way(time) > (view == .side ? 0.6 : 0.8) * most, "\(truth.type) at \(truth.contactTime): \(way(time) / most) of the way after \(time - truth.contactTime) s")
        }
    }

    @Test("Hidden most of the time, the hand says nothing about the finish")
    func hiddenFinish() {
        let frames = (0..<90).map { f -> Skeleton? in
            var s = PlayerReturnTests.body(at: 600, 400, height: 210, frame: 0)
            if (32...60).contains(f), f % 4 != 0 { for j in [Joint.leftWrist, .rightWrist] { s.confidences[j.rawValue] = 0 } }
            return s
        }
        let kin = Kinematics(series: PoseSeries(frames: frames, times: (0..<90).map { Double($0) / 30 }, sampleRate: 30))
        let swing = SwingWindow(side: .right, start: 20, backswingEnd: 25, contact: 30, end: 33, peakSpeed: 5)
        #expect(MetricExtractor.finish(swing, type: .forehand, kin: kin, dominant: .right) == 39)
    }

    /// The mark lies on the ball where it is seen, and is not left behind where it was.
    @Test func ballOnScreen() {
        var track = BallTrack(frames: [2, 3, 5, 9, 10, 11, 14], points: [2, 3, 5, 9, 10, 11, 14].map { Vec2(Double($0) * 10, 100) }, times: [2, 3, 5, 9, 10, 11, 14].map { Double($0) / 30 })
        track.joints = [6]      // it bounced between 11 and 14
        let raw = BallTracker.positions(tracks: [track], frameCount: 16), shown = BallTracker.filled(raw, tracks: [track])
        #expect(shown[4] == Vec2(40, 100))                                  // missed in one picture
        #expect((6...8).allSatisfy { shown[$0] == nil })                    // too long to know
        #expect(shown[12] == nil && shown[13] == nil && shown[15] == nil)
        #expect(raw.indices.allSatisfy { raw[$0] == nil || raw[$0] == shown[$0] })
    }

    /// Somebody in a yellow shirt behind the court is noticed whenever they move a little. A ball passes by, and a toss leaves the hand.
    @Test func yellowShirt() {
        let fps = 30.0, n = 360, times = (0..<n).map { Double($0) / fps }, diagonal = 2203.0
        var candidates = [[BallCandidate]](repeating: [], count: n)
        func spot(_ x: Double, _ y: Double) -> BallCandidate { BallCandidate(position: Vec2(x, y), radius: 5, score: 0.3, width: 9) }
        for second in 0..<12 {
            for k in 0..<10 { candidates[second * 30 + 5 + k].append(spot(1500 + (second % 2 == 0 ? 1 : -1) * (Double(k) - 4.5) * 7, 300 + Double(k))) }
        }
        for k in 0..<18 { candidates[60 + k].append(spot(400 + 62 * Double(k), 520 - 16 * Double(k) + 0.6 * Double(k * k))) }
        // The ball is held for three seconds, then goes up and comes down again.
        for k in 0..<90 { candidates[150 + k].append(spot(800 + Double(k % 3), 600 + Double(k % 2))) }
        for k in 0..<28 { let t = Double(k) / fps; candidates[240 + k].append(spot(800 + 20 * t, 600 - 1250 * t + 1300 * t * t)) }

        let shirt = BallTrack(frames: Array(65..<75), points: (0..<10).map { Vec2(1500 + (Double($0) - 4.5) * 7, 300 + Double($0)) }, times: (65..<75).map { Double($0) / fps })
        #expect(BallTracker.isBallLike(shirt, frameDiagonal: diagonal, fps: fps))
        #expect(BallTracker.isFixture(shirt, candidates: candidates, frameDiagonal: diagonal, fps: fps))
        let tracks = BallTracker.track(candidates: candidates, times: times, frameDiagonal: diagonal)
        #expect(tracks.allSatisfy { !$0.points.contains { $0.distance(to: Vec2(1500, 305)) < 60 } || $0.pathLength > 600 }, "the shirt is not a ball")
        #expect(tracks.contains { $0.times[0] < 2.1 && $0.points[0].x < 600 && $0.points[$0.count - 1].x > 1300 }, "the ball that flies past is")
        #expect(tracks.contains { t in t.times[t.count - 1] > 8.6 && t.points.contains { $0.y < 320 } && t.points.contains { $0.y > 550 } }, "and so is the toss")
    }

    /// Square to the camera the shoulders look about equally wide between 60 and 120 degrees.
    @Test("From the side a full turn is not taken for a small one", arguments: [Vec3(9, 1.5, 0.3), Vec3(8, 1.6, -3), Vec3(-9, 1.5, 0.3)])
    func turnFromTheSide(place: Vec3) throws {
        var scenario = SyntheticScenario.demoRally(view: .side)
        scenario.imageWidth = 1920; scenario.imageHeight = 1080; scenario.fps = 24
        let player = SyntheticPlayer(scenario: scenario, camera: FilmingTests.simulated(place.x, place.y, place.z), baseYaw: 0, basePosition: .zero, isOpponent: false)
        var scan = SyntheticScan.make(player: player, court: true)
        // Shoulders look narrower than they are, by another amount in every stroke, as real detectors have it.
        for (f, t) in scan.times.enumerated() {
            let k = scenario.strokes.indices.min { abs(scenario.strokes[$0].contactTime - t) < abs(scenario.strokes[$1].contactTime - t) }!, narrower = [1, 0.9, 0.95, 0.86][k % 4]
            for i in scan.people[f].indices {
                let a = scan.people[f][i].points[Joint.leftShoulder.rawValue], b = scan.people[f][i].points[Joint.rightShoulder.rawValue], m = Vec2.midpoint(a, b)
                scan.people[f][i].points[Joint.leftShoulder.rawValue] = m + (a - m) * narrower
                scan.people[f][i].points[Joint.rightShoulder.rawValue] = m + (b - m) * narrower
            }
        }
        let report = try AnalysisPipeline.analyze(scan: scan, settings: PlayerReturnTests.settings(player))
        for truth in scenario.strokes where truth.type.isGroundstroke {
            let found = try #require(SyntheticAnalysisTests.match(truth, in: report))
            let turn = 35 + 55 * truth.quality + (truth.type == .backhand ? 10 : 0)
            if let v = found.metric(.shoulderTurn)?.value { #expect(v > turn - 20, "\(truth.type) at \(truth.contactTime): \(v) instead of \(turn)") }
        }
    }
    /// On a back that is turned to a camera at the side both shoulders are often found near its middle, and seem to face the net.
    /// Then nothing is said about how far they turned, or about what is right, but not that they hardly did.
    @Test("A back turned to the camera doesn't count as shoulders that weren't turned", arguments: [Vec3(6, 1.8, -6), Vec3(8, 1.6, -3)], [0.0, 0.2, 0.4])
    func shouldersOnTheBack(place: Vec3, width: Double) throws {
        var scenario = SyntheticScenario.demoRally(view: .side)
        scenario.imageWidth = 1920; scenario.imageHeight = 1080
        let player = SyntheticPlayer(scenario: scenario, camera: FilmingTests.simulated(place.x, place.y, place.z), baseYaw: 0, basePosition: .zero, isOpponent: false)
        var scan = SyntheticScan.make(player: player, court: true)
        func backIsSeen(_ t: Double) -> Bool {
            let pose = player.pose(at: t), chest = (pose[.rightShoulder] - pose[.leftShoulder]).cross(Vec3(0, 1, 0)).normalized
            return chest.dot((player.camera.position - pose[.neck]).normalized) < -0.5
        }
        for f in scan.people.indices where backIsSeen(scan.times[f]) {
            for i in scan.people[f].indices {
                let p = scan.people[f][i]
                guard let l = p[.leftShoulder], let r = p[.rightShoulder], let a = p[.leftHip], let b = p[.rightHip] else { continue }
                let middle = Vec2.midpoint(l, r), hips = Vec2.midpoint(a, b), side = (r - l) * (0.5 * BodyModel.hipToTorso / BodyModel.shoulderToTorso)
                scan.people[f][i].points[Joint.leftShoulder.rawValue] = .lerp(middle, l, width)
                scan.people[f][i].points[Joint.rightShoulder.rawValue] = .lerp(middle, r, width)
                // This player turns the hips as far as the shoulders.
                scan.people[f][i].points[Joint.leftHip.rawValue] = hips - side
                scan.people[f][i].points[Joint.rightHip.rawValue] = hips + side
            }
        }
        let report = try AnalysisPipeline.analyze(scan: scan, settings: PlayerReturnTests.settings(player))
        for truth in scenario.strokes where truth.type.isGroundstroke {
            let turn = try #require(SyntheticAnalysisTests.match(truth, in: report)).metric(.shoulderTurn)?.value
            let real = 35 + 55 * truth.quality + 10
            if truth.type == .backhand { #expect(turn == nil || turn! > real - 20, "backhand at \(truth.contactTime): \(turn ?? .nan)° instead of \(real)°") }
        }
    }
}
