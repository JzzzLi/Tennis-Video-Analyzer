import CoreGraphics
import Foundation
import Testing
@testable import TennisKit

/// What an ordinary video from the side of the court shows: arms that are a blur whenever the ball is hit, and others
/// standing around.
@Suite("Blurred arms and bystanders") struct BodySwingTests {

    /// A rally filmed from the side at 24 pictures a second. Around every hit the arms are not found, and no ball is seen.
    static func rally(from place: Vec3, hand: Side, blur: Double) -> (SyntheticPlayer, ScanResult) {
        var scenario = SyntheticScenario.demoRally(view: .side, handedness: hand)
        scenario.imageWidth = 1920; scenario.imageHeight = 1080; scenario.fps = 24
        let player = SyntheticPlayer(scenario: scenario, camera: FilmingTests.simulated(place.x, place.y, place.z), baseYaw: 0, basePosition: .zero, isOpponent: false)
        var scan = SyntheticScan.make(player: player, ballCandidates: false, court: false)
        scan.ballTracked = false
        for (f, t) in scan.times.enumerated() where scenario.strokes.contains(where: { abs($0.contactTime - t) < blur }) {
            for i in scan.people[f].indices {
                for joint in [Joint.leftWrist, .rightWrist, .leftElbow, .rightElbow] { scan.people[f][i].remove(joint) }
            }
        }
        return (player, scan)
    }

    @Test("From the side the trunk tells the strokes", arguments: [-1.0, 1], [Side.right, .left])
    func blurredArms(side: Double, hand: Side) throws {
        let (player, scan) = Self.rally(from: Vec3(8.5 * side, 1.5, 0.3), hand: hand, blur: 0.17)
        for declared in [Handedness.auto, hand == .right ? .right : .left] {
            var settings = PlayerReturnTests.settings(player)
            settings.handedness = declared
            let report = try AnalysisPipeline.analyze(scan: scan, settings: settings)
            #expect(report.handedness == hand)
            #expect(report.strokes.map(\.type) == player.scenario.strokes.map(\.type))
            for (found, truth) in zip(report.strokes, player.scenario.strokes) {
                #expect(abs(found.contactTime - truth.contactTime) < 0.25, "\(truth.type) at \(found.contactTime) instead of \(truth.contactTime)")
            }
        }
    }

    /// Two pictures in which half of the player's body was found on a bystander, and the player close to them.
    @Test("A detection gone wrong does not lose the player")
    func brokenDetection() {
        let tracker = PlayerTracker(frameRate: 30)
        for f in 0..<400 {
            var player = PlayerReturnTests.body(at: 600 + Double(f) * 0.2, 400, height: 210, frame: f)
            if (200..<202).contains(f) {
                for j in [Joint.nose, .leftEye, .rightEye, .leftEar, .rightEar, .neck, .leftShoulder, .rightShoulder, .leftElbow, .rightElbow] {
                    player.points[j.rawValue] = player.points[j.rawValue] + Vec2(95, -70)
                }
            }
            tracker.add(frame: f, candidates: [PlayerReturnTests.body(at: 700, 330, height: 150, frame: f), player])
        }
        let main = tracker.mainPlayer()
        #expect(main.count >= 398)
        #expect(main.allSatisfy { f, s in (200..<202).contains(f) || abs((s.rootPoint?.x ?? 0) - 600 - Double(f) * 0.2) < 25 })
    }

    /// The camera swings round so fast that its movement is misjudged: on the court everybody seems to leap aside, but in the
    /// picture the player stays where they were.
    @Test("A leap of the camera does not lose the player")
    func cameraLeaps() {
        let tracker = PlayerTracker(frameRate: 24)
        for f in 0..<300 {
            let there = f < 150 ? 0.0 : -430
            let player = PlayerReturnTests.body(at: 640, 400, height: 200, frame: f), other = PlayerReturnTests.body(at: f < 150 ? 1000 : 1200, 300, height: 90, frame: f)
            func moved(_ s: Skeleton) -> Skeleton { var s = s; s.points = s.points.map { $0 + Vec2(there, 0) }; return s }
            tracker.add(frame: f, candidates: [moved(player), moved(other)], seen: [player, other])
        }
        let main = tracker.mainPlayer()
        #expect(main.count == 300)
        #expect(main.allSatisfy { f, s in abs((s.rootPoint?.x ?? 0) - (f < 150 ? 640 : 210)) < 30 })
    }

    /// How the trunk turns before and during every stroke, and what the hands say about which one hits.
    @Test("What the trunk shows")
    func turning() throws {
        let (player, scan) = Self.rally(from: Vec3(8.5, 1.5, 0.3), hand: .right, blur: 0)
        let kin = Kinematics(series: PoseSeries(frames: scan.people.map(\.first), times: scan.times, sampleRate: 24))
        // Seen from the right, a right-hander shows the chest before a forehand and the back before a backhand.
        for stroke in player.scenario.strokes where stroke.type.isGroundstroke {
            let before = try #require(BodySwings.woundUp(kin, before: kin.series.frame(at: stroke.contactTime - 0.1)))
            #expect(stroke.type == .forehand ? before < -0.4 : before > 0.4, "\(before) before a \(stroke.type)")
        }
        let swings = BodySwings.find(kin, side: .right)
        #expect(swings.map { $0.isServe ? StrokeType.serve : $0.direction > 0 ? .forehand : .backhand } == player.scenario.strokes.map(\.type))
        for swing in swings where !swing.isServe {
            let hand = try #require(BodySwings.hittingHand(swing, kin: kin, facing: 1))
            #expect(hand.side == .right || hand.weight < 0.3)
        }
    }
}
