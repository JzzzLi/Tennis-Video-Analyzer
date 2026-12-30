import Testing
import Foundation
@testable import TennisKit

/// Where the camera stands: the advice about it, and that the places the app recommends keep what it promises.
@Suite("Filming")
struct FilmingTests {

    // MARK: Advice

    static func video(rate: Double = 60, width: Double = 1920, height: Double = 1080, lens: Double? = nil) -> VideoInfo {
        var v = VideoInfo(fileName: "a.mov", duration: 20, frameRate: rate, naturalWidth: width, naturalHeight: height, displayWidth: width, displayHeight: height, orientationRaw: 1)
        v.focalLength35mm = lens
        return v
    }
    static func camera(_ x: Double, _ y: Double, _ z: Double, field: Double = 61) -> CourtCamera {
        CourtCamera(Self.simulated(x, y, z, field: field))
    }
    static func simulated(_ x: Double, _ y: Double, _ z: Double, field: Double = 61, towards: Vec3 = Vec3(0, 1.1, 1.5)) -> SyntheticCamera {
        SyntheticCamera(position: Vec3(x, y, z), target: towards, focal: 960 / tan(Angle.radians(field) / 2), imageWidth: 1920, imageHeight: 1080)
    }

    @Test("The recommended places leave nothing to improve", arguments: [-1.0, 1], [1.6, 3])
    func bestPlace(side: Double, height: Double) {
        let check = FilmingCheck(video: Self.video(), camera: Self.camera(side * FilmingCheck.best.aside, height, -FilmingCheck.best.behind))
        #expect(check.hints.isEmpty, "\(check.hints)")
    }

    @Test("What makes a video hard to measure is told, the most useful first")
    func hints() {
        func hints(_ camera: CourtCamera?, _ video: VideoInfo = Self.video(), player: Vec2 = .zero) -> [FilmingCheck.Hint] { FilmingCheck(video: video, camera: camera, player: player).hints }
        #expect(hints(Self.camera(0, 1.6, -6)) == [.toTheSide])
        #expect(hints(Self.camera(0, 1.6, -6), Self.video(rate: 30)) == [.faster, .toTheSide])
        // Behind the middle, but the player stands far to the side.
        #expect(hints(Self.camera(0, 1.6, -6), player: Vec2(3.5, 0)) == [])
        #expect(hints(Self.camera(9, 1.6, 0.5)) == [.behindBaseline])
        #expect(hints(Self.camera(6, 1.6, 6)) == [.fromBehind])
        #expect(hints(Self.camera(6, 0.4, -6)) == [.higher])
        #expect(hints(Self.camera(2, 1.6, -3)) == [.stepBack])
        #expect(hints(Self.camera(10, 2, -14)) == [.comeCloser])
        #expect(hints(Self.camera(6, 1.6, -6, field: 100)).contains(.normalLens))
        #expect(hints(nil) == [.showCourt])
        #expect(hints(nil, Self.video(rate: 25, width: 720, height: 1280)) == [.showCourt, .turnSideways, .faster, .sharper])
    }

    @Test("The camera's place in words")
    func words() {
        #expect(FilmingCheck.Place(Self.camera(0.1, 1.62, -6.1)).text(.kmh) == "6 m behind the baseline, in the middle, 1.6 m high")
        #expect(FilmingCheck.Place(Self.camera(-8.4, 2, 0.3)).text(.kmh) == "level with the baseline, 8 m left of the middle, 2.0 m high")
        #expect(FilmingCheck.Place(Self.camera(3, 2, 4)).text(.mph) == "13 ft in front of the baseline, 10 ft right of the middle, 7 ft high")
        let check = FilmingCheck(video: Self.video(rate: 29.97), camera: Self.camera(2, 1.6, -6))
        #expect(check.title(.toTheSide, .kmh) == "Step about 4 m to the side")
        #expect(check.reason(.faster).contains("This video has 30."))
        for hint in FilmingCheck.Hint.allCases { #expect(!check.title(hint, .kmh).isEmpty && !check.reason(hint).isEmpty) }
    }

    // MARK: What the places show

    static func session(_ camera: SyntheticCamera, serves: Bool, hand: Side = .right, seed: UInt64 = 7, court: Bool = true, ball: Bool = true) throws -> (SyntheticPlayer, AnalysisReport) {
        var scenario: SyntheticScenario = serves ? .servePractice(view: .back, handedness: hand) : .demoRally(view: .back, handedness: hand)
        scenario.imageWidth = 1920; scenario.imageHeight = 1080; scenario.seed = seed
        let player = SyntheticPlayer(scenario: scenario, camera: camera, baseYaw: 0, basePosition: .zero, isOpponent: false)
        var settings = AnalysisSettings()
        settings.playerHeightCm = scenario.heightMeters * 100
        settings.lensFieldOfViewDegrees = camera.fieldOfViewDegrees
        settings.trackBall = ball
        var scan = SyntheticScan.make(player: player, ballCandidates: ball, court: court)
        scan.ballTracked = ball
        return (player, try AnalysisPipeline.analyze(scan: scan, settings: settings))
    }

    @Test("From a back corner every stroke is found, with its ball", arguments: [-1.0, 1], [false, true])
    func backCorner(side: Double, serves: Bool) throws {
        let (player, report) = try Self.session(Self.simulated(side * 6, 1.8, -6), serves: serves)
        #expect(report.strokes.map(\.type) == player.scenario.strokes.map(\.type))
        #expect(FilmingCheck(report).hints.isEmpty)
        for (found, truth) in zip(report.strokes, player.scenario.strokes) {
            #expect(abs(found.contactTime - truth.contactTime) < 0.06)
            #expect(abs(try #require(found.ballSpeed) / truth.ballSpeed - 1) < 0.06, "\(found.ballSpeed!) instead of \(truth.ballSpeed)")
            #expect(found.shot?.landing != nil)
        }
    }

    @Test("Strokes are found from far away too", arguments: [Vec3(0, 2, -11), Vec3(9, 2, -9), Vec3(-8.5, 1.7, 0)])
    func farAway(place: Vec3) throws {
        for serves in [false, true] {
            let (player, report) = try Self.session(Self.simulated(place.x, place.y, place.z), serves: serves)
            #expect(report.strokes.map(\.type) == player.scenario.strokes.map(\.type))
        }
    }

    /// The ball comes from behind the camera and flies back to it: in the picture that hardly looks like a hit.
    @Test("From straight in front, at the other end of the court", arguments: [UInt64(7), 38, 69])
    func otherEnd(seed: UInt64) throws {
        let (player, report) = try Self.session(Self.simulated(0, 1.7, 28, field: 30, towards: Vec3(0, 1.1, 0)), serves: false, seed: seed)
        #expect(report.cameraView == .front)
        #expect(report.strokes.map(\.type) == player.scenario.strokes.map(\.type))
    }

    /// Without a ball only the movement tells when it was hit, with which hand, and which stroke it was.
    @Test("Without a visible ball strokes stay what they are", arguments: [Vec3(0, 1.8, -6.5), Vec3(6, 1.8, -6), Vec3(8.5, 1.5, 0.3)], [Side.right, .left])
    func noBall(place: Vec3, hand: Side) throws {
        let (player, report) = try Self.session(Self.simulated(place.x, place.y, place.z), serves: false, hand: hand, ball: false)
        #expect(report.handedness == hand)
        for truth in player.scenario.strokes {
            let found = try #require(SyntheticAnalysisTests.match(truth, in: report, tolerance: 0.15), "nothing at \(truth.contactTime)")
            #expect(found.type == truth.type, "\(found.type) instead of \(truth.type) at \(truth.contactTime)")
            #expect(abs(found.contactTime - truth.contactTime) < 0.08, "\(truth.type) at \(found.contactTime) instead of \(truth.contactTime)")
        }
        #expect(report.strokes.count == player.scenario.strokes.count)
    }

    /// Where the ball comes into sight only on its way out, it seems to have been hit late, when the hand has already
    /// crossed the body: that must not turn a forehand into a backhand.
    @Test("A ball lost around the hit does not change the stroke", arguments: [-6.5, -9], [Side.right, .left])
    func ballLostAtTheHit(behind: Double, hand: Side) throws {
        var scenario = SyntheticScenario.demoRally(view: .back, handedness: hand)
        scenario.imageWidth = 1920; scenario.imageHeight = 1080
        let camera = Self.simulated(0, 1.8, behind)
        let player = SyntheticPlayer(scenario: scenario, camera: camera, baseYaw: 0, basePosition: .zero, isOpponent: false)
        var scan = SyntheticScan.make(player: player, court: true)
        for (i, t) in scan.times.enumerated() where scenario.strokes.contains(where: { t > $0.contactTime - 0.25 && t < $0.contactTime + 0.12 }) {
            scan.ballCandidates[i] = []
        }
        scan.faintBalls = nil
        let report = try AnalysisPipeline.analyze(scan: scan, settings: AnalysisSettings())
        #expect(report.strokes.map(\.type) == scenario.strokes.map(\.type))
        for (found, truth) in zip(report.strokes, scenario.strokes) { #expect(abs(found.contactTime - truth.contactTime) < 0.13, "\(truth.type) at \(found.contactTime) instead of \(truth.contactTime)") }
    }

    // MARK: Turning the trunk

    /// The turn of the shoulders or hips away from the net, degrees.
    static func turn(_ player: SyntheticPlayer, _ left: Joint, _ right: Joint, _ t: Double) -> Double {
        let pose = player.pose(at: t), d = pose[right] - pose[left]
        return Angle.degrees(atan2(-d.z, d.x))
    }

    /// Where the line of sight meets the turned shoulders at a right angle, they look equally wide over a large range of
    /// angles. That happens on forehands from the player's other side, and on backhands from the hitting side. One picture tells the
    /// turn to some 5 degrees at best: single strokes may be off by more, but rarely by much, and the value says by how much it may be.
    @Test("The turn of the shoulders and hips is measured well from everywhere", arguments: [
        Vec3(0, 1.8, -6.5), Vec3(6, 1.8, -6), Vec3(-6, 1.8, -6), Vec3(-4, 1.8, -7), Vec3(8.5, 1.5, -2), Vec3(-8.5, 1.5, 0.3), Vec3(7, 1.8, 5)])
    func trunkTurn(place: Vec3) throws {
        var off: [MetricKey: [(by: Double, stated: Double)]] = [:]
        for seed in [UInt64(7), 38, 91] {
            let (player, report) = try Self.session(Self.simulated(place.x, place.y, place.z), serves: false, seed: seed)
            for truth in player.scenario.strokes where truth.type.isGroundstroke {
                let found = try #require(SyntheticAnalysisTests.match(truth, in: report)), way = truth.type == .backhand ? -1.0 : 1
                let most = try #require(stride(from: truth.contactTime - 1, through: truth.contactTime, by: 0.01).max { way * Self.turn(player, .leftShoulder, .rightShoulder, $0) < way * Self.turn(player, .leftShoulder, .rightShoulder, $1) })
                for (key, left, right) in [(MetricKey.shoulderTurn, Joint.leftShoulder, Joint.rightShoulder), (.hipTurn, .leftHip, .rightHip)] {
                    guard let m = found.metric(key) else {
                        #expect(found.unmeasured?.contains { $0.key == key } == true, "\(key) of the \(truth.type) at \(truth.contactTime): no value and no reason")
                        continue
                    }
                    off[key, default: []].append((abs(m.value - way * Self.turn(player, left, right, most)), m.sight?.error ?? 0))
                }
            }
        }
        for (key, all) in off {
            #expect(all.count >= 13, "\(key): only \(all.count) of 15 measured")
            let mean = all.map(\.by).reduce(0, +) / Double(all.count)
            #expect(mean < 10, "\(key): off by \(mean)° on average")
            #expect(all.filter { $0.by > 20 }.count <= 2, "\(key): \(all.map { Int($0.by) })")
            #expect(all.filter { $0.by > 2 * max(5, $0.stated) }.count <= 2, "\(key): off by more than was said: \(all.map { "\(Int($0.by)) ± \(Int($0.stated))" })")
        }
        #expect(off.count == 2)
    }

    @Test("From an unknown diagonal no turn is made up")
    func unknownDiagonal() throws {
        let (_, report) = try Self.session(Self.simulated(6, 1.8, -6), serves: false, court: false)
        #expect(report.cameraView == .sideBack)
        #expect(report.strokes.allSatisfy { $0.metric(.shoulderTurn) == nil && $0.metric(.hipTurn) == nil })
    }

    // MARK: Finding the court

    /// From the side often only one line across the court is in the picture, and none of the far half.
    @Test("The court is found from the side, or not at all", arguments: [1.0, -1])
    func courtFromTheSide(side: Double) {
        var found = 0
        let places = [Vec3(8.4, 1.6, -1.2), Vec3(9.3, 2.1, 0.4), Vec3(7.9, 2.8, 1.5), Vec3(10.2, 1.5, -0.6), Vec3(8.8, 3.4, 0.9), Vec3(9.8, 1.8, 2.1)]
        for (i, p) in places.enumerated() {
            let camera = Self.camera(side * p.x, p.y, p.z), picture = CourtTests.picture(of: camera, seed: UInt64(20 + i))
            guard let f = CourtFinder.find(in: picture, fieldOfView: 63), f.isCertain else { continue }
            found += 1
            let off = [f.camera, f.camera.fromOtherEnd].map { $0.position.distance(to: camera.position) }.min()!
            #expect(off < 0.5, "from \(p): \(off) m off")
        }
        #expect(found >= 5, "\(found) of \(places.count)")
    }
}
