import Testing
import Foundation
@testable import TennisKit

/// A camera held by hand or following the player: how it turned is worked out from the pictures, and the analysis then comes
/// to the same results as with one on a tripod.
@Suite("Moving camera")
struct MovingCameraTests {
    /// From a camera's picture to the one it shows after turning by these angles (degrees) and zooming. Both have the same size.
    static func turn(_ yaw: Double, _ pitch: Double, roll: Double = 0, zoom: Double = 1, field: Double, width w: Double, height h: Double) -> Homography {
        let f = w / 2 / tan(Angle.radians(field) / 2), a = Angle.radians(yaw), b = Angle.radians(pitch), c = Angle.radians(roll)
        let sideways = Homography([cos(a), 0, -sin(a), 0, 1, 0, sin(a), 0, cos(a)])
        let upwards = Homography([1, 0, 0, 0, cos(b), -sin(b), 0, sin(b), cos(b)])
        let tilted = Homography([cos(c), -sin(c), 0, sin(c), cos(c), 0, 0, 0, 1])
        let before = Homography([1 / f, 0, -w / 2 / f, 0, 1 / f, -h / 2 / f, 0, 0, 1])
        let after = Homography([f * zoom, 0, w / 2, 0, f * zoom, h / 2, 0, 0, 1])
        return after * tilted * upwards * sideways * before
    }

    // MARK: Pictures

    /// A wall full of irregular patches, as seen by a camera.
    struct Scenery {
        static let width = 480, height = 270, field = 55.0
        private let size = 1100
        private let wall: [Float]

        init(seed: UInt64 = 3) {
            var rng = SeededRandom(seed: seed), wall = [Float](repeating: 110, count: size * size)
            for (cell, strength) in [(60, 34.0), (22, 30.0), (9, 24.0)] {
                let n = size / cell + 2, grey = (0..<n * n).map { _ in Float((rng.uniform() - 0.5) * 2 * strength) }
                for y in 0..<size {
                    for x in 0..<size { wall[y * size + x] += grey[(y / cell) * n + x / cell] }
                }
            }
            self.wall = wall
        }

        /// - Parameter player: where somebody stands who has nothing to do with how the camera moves.
        func picture(_ look: Homography, player: Vec2? = nil, noise: UInt64 = 1) -> FramePlanes {
            let back = look.inverse!, w = Self.width, h = Self.height
            var rng = SeededRandom(seed: noise), out = [UInt8](repeating: 0, count: w * h)
            for y in 0..<h {
                for x in 0..<w {
                    let p = back.apply(Vec2(Double(x) + 0.5, Double(y) + 0.5))!
                    let u = max(0, min(Double(size) - 2, p.x + Double(size - w) / 2)), v = max(0, min(Double(size) - 2, p.y + Double(size - h) / 2))
                    let i = Int(v) * size + Int(u), a = Float(u - u.rounded(.down)), b = Float(v - v.rounded(.down))
                    var grey = (wall[i] * (1 - a) + wall[i + 1] * a) * (1 - b) + (wall[i + size] * (1 - a) + wall[i + size + 1] * a) * b
                    if let player, abs(Double(x) - player.x) < 26, abs(Double(y) - player.y) < 60 { grey = (x / 5 + y / 9) % 2 == 0 ? 30 : 215 }
                    out[y * w + x] = UInt8(max(0, min(255, grey + Float(rng.gaussian() * 2))))
                }
            }
            return FramePlanes(width: w, height: h, scale: 1, luma: out, yellow: [UInt8](repeating: 0, count: w * h))
        }
        static func look(_ yaw: Double, _ pitch: Double, roll: Double = 0, zoom: Double = 1) -> Homography {
            MovingCameraTests.turn(yaw, pitch, roll: roll, zoom: zoom, field: field, width: Double(width), height: Double(height))
        }
    }

    @Test("How the camera turned and zoomed is found in the pictures, whoever walks through them")
    func following() {
        let scenery = Scenery(), n = 70
        let looks = (0..<n).map { i in
            let t = Double(i) / 30
            return Scenery.look(9 * sin(1.7 * t), 3 * sin(2.6 * t + 1), roll: 1.2 * sin(3 * t), zoom: 1 + 0.12 * sin(1.3 * t))
        }
        let tracker = CameraTracker(fieldOfView: 65)       // The lens isn't known exactly.
        for (i, look) in looks.enumerated() { tracker.add(scenery.picture(look, player: Vec2(120 + 4 * Double(i), 150), noise: UInt64(i + 1))) }
        #expect(tracker.lost == 0)
        let motion = tracker.motion(scale: 4)              // In a 1920 pixel wide video.
        #expect(motion.count == n)
        #expect(abs(tracker.foundField - Scenery.field) < 4, "\(tracker.foundField)°")
        let up = Homography([4, 0, 0, 0, 4, 0, 0, 0, 1]), down = up.inverse!
        var off: [Double] = []
        for i in stride(from: 0, to: n, by: 3) {
            let truth = up * looks[motion.frame] * looks[i].inverse! * down, found = motion.toFixed(i)
            for p in [Vec2(960, 540), Vec2(300, 200), Vec2(1620, 200), Vec2(300, 880), Vec2(1620, 880)] { off.append(found.apply(p)!.distance(to: truth.apply(p)!)) }
        }
        off.sort()
        #expect(off[off.count / 2] < 2.5 && off.last! < 9, "half of the places are off by up to \(off[off.count / 2]) px, the worst by \(off.last!) px")
    }

    @Test("A camera on a tripod is told from one that moves, and from one that was only set up")
    func moving() {
        let scenery = Scenery()
        func moves(_ looks: [Homography]) -> Bool {
            CameraTracker.moves(looks.enumerated().map { i, look in
                let p = scenery.picture(look, player: Vec2(60 + 40 * Double(i), 150), noise: UInt64(i + 1))
                return (p.luma, p.width, p.height)
            })
        }
        #expect(!moves((0..<9).map { _ in Scenery.look(0, 0) }))
        #expect(!moves((0..<9).map { Scenery.look($0 == 0 ? 20 : 0, $0 == 0 ? 8 : 0) }))
        #expect(moves((0..<9).map { Scenery.look(5 * sin(Double($0)), 0) }))
        // Held as still as anyone can.
        #expect(moves((0..<9).map { Scenery.look(0.5 * sin(Double($0) * 2), 0.4 * cos(Double($0) * 3)) }))
    }

    @Test("A ball with one side in the shade is found, in small videos too, where its colour runs out further", arguments: [(2.0, 1.2), (4.0 / 3, 2.6)])
    func shadedBall(scale: Double, blur: Double) {
        #expect(Self.balls(scale: scale, blur: blur).count == 1)
        #expect(Self.balls(scale: scale, blur: blur).first.map { $0.position.distance(to: Vec2(142, 88.5) * scale) < 3 } ?? false)
    }
    /// A ball crossing a dark curtain close to the camera, lit from the right.
    static func balls(scale: Double, blur: Double) -> [BallCandidate] {
        func planes(_ ball: Vec2) -> FramePlanes {
            let w = 960, h = 540
            var yellow = [UInt8](repeating: 46, count: w * h)
            for y in 0..<h {
                for x in 0..<w {
                    let d = Vec2(Double(x), Double(y)).distance(to: ball) - 6, light = (0.7 + 0.06 * (Double(x) - ball.x)).clamped(to: 0.35...1)
                    yellow[y * w + x] = UInt8(46 + 190 * light * (1 - ((d + blur) / (2 * blur)).clamped(to: 0...1)))
                }
            }
            return FramePlanes(width: w, height: h, scale: scale, luma: [UInt8](repeating: 60, count: w * h), yellow: yellow)
        }
        return BallDetector().detect(prev: planes(Vec2(110, 90)), cur: planes(Vec2(140, 88)), next: planes(Vec2(170, 87)))
    }

    // MARK: Geometry

    @Test("A camera that is turned sees every place where the mapping says")
    func turnedCamera() throws {
        let camera = FilmingTests.camera(6, 1.8, -6), h = Self.turn(7, -2, roll: 1.5, zoom: 1.25, field: camera.fieldOfViewDegrees, width: 1920, height: 1080)
        let turned = try #require(camera.turned(by: h))
        #expect(abs(turned.focal / camera.focal - 1.25) < 1e-6)
        for p in [Vec3(0, 0, 0), Vec3(4.1, 0, 11.9), Vec3(-3, 1.2, 6), Vec3(1, 2.6, 0.3)] {
            let before = try #require(camera.project(p)), after = try #require(turned.project(p))
            #expect(try #require(h.apply(before)).distance(to: after) < 0.01)
        }
        let inverse = try #require(h.inverse), back = try #require(turned.turned(by: inverse)), place = Vec3(2, 0.5, 8)
        let first = try #require(camera.project(place)), again = try #require(back.project(place))
        #expect(first.distance(to: again) < 0.01)
    }

    // MARK: The whole analysis

    /// The same video as if the camera had followed the player by hand.
    static func followed(_ still: ScanResult) -> (scan: ScanResult, looks: [Homography]) {
        var scan = still
        let court = still.court!, w = still.video.displayWidth, h = still.video.displayHeight, fixed = still.times.count / 2
        let looks = still.times.map { t in
            turn(6 * sin(0.9 * t), 1.5 * sin(1.7 * t + 1), roll: 0.8 * sin(1.1 * t), zoom: 1.05 + 0.12 * sin(0.6 * t), field: court.fieldOfViewDegrees, width: w, height: h)
        }
        scan.people = zip(still.people, looks).map { people, look in people.map { $0.carried(by: look) } }
        scan.ballCandidates = zip(still.ballCandidates, looks).map { balls, look in
            balls.compactMap { $0.carried(by: look) }.filter { $0.position.x >= 0 && $0.position.y >= 0 && $0.position.x < w && $0.position.y < h }
        }
        scan.motion = CameraMotion(looks.map { looks[fixed] * $0.inverse! }, fixed: fixed)
        scan.court = court.turned(by: looks[fixed])
        return (scan, looks)
    }

    @Test("Strokes, speeds and landing places are those of a camera that stands still", arguments: [(6.0, -6.0), (0, -6.5), (8.5, 0)], [false, true])
    func sameResults(place: (Double, Double), serves: Bool) throws {
        var scenario: SyntheticScenario = serves ? .servePractice(view: .back, handedness: .right) : .demoRally(view: .back, handedness: .right)
        scenario.imageWidth = 1920; scenario.imageHeight = 1080
        let player = SyntheticPlayer(scenario: scenario, camera: FilmingTests.simulated(place.0, 1.8, place.1, field: 70), baseYaw: 0, basePosition: .zero, isOpponent: false)
        var settings = AnalysisSettings()
        settings.playerHeightCm = scenario.heightMeters * 100
        let still = SyntheticScan.make(player: player, court: true), (moved, looks) = Self.followed(still)
        let a = try AnalysisPipeline.analyze(scan: still, settings: settings), b = try AnalysisPipeline.analyze(scan: moved, settings: settings)
        #expect(a.motion == nil && b.motion != nil)
        #expect(b.strokes.map(\.type) == player.scenario.strokes.map(\.type))
        #expect(a.strokes.count == b.strokes.count)
        for (x, y) in zip(a.strokes, b.strokes) {
            #expect(abs(x.contactTime - y.contactTime) < 0.04)
            if let v = x.ballSpeed, let u = y.ballSpeed { #expect(abs(u / v - 1) < 0.05, "\(u) instead of \(v)") }
            // From beside the court the ball is soon out of the picture, at another moment if the camera turns.
            if let p = x.shot?.landing, let q = y.shot?.landing { #expect(p.distance(to: q) < (place.1 < -3 ? 0.6 : 1.5)) }
        }
        #expect(b.strokes.filter { $0.ballSpeed != nil }.count >= a.strokes.filter { $0.ballSpeed != nil }.count - 1)
        #expect(abs((a.movement.distanceMeters ?? 0) - (b.movement.distanceMeters ?? 0)) < 0.12 * max(5, a.movement.distanceMeters ?? 0))
        // What is drawn over a picture is where the player is in that picture.
        #expect(a.timeline.count == b.timeline.count)
        for i in stride(from: 5, to: a.timeline.count, by: 17) {
            guard let s = a.timeline[i].skeleton, let u = b.timeline[i].skeleton else { continue }
            let hip = Joint.root.rawValue
            #expect(u.points[hip].distance(to: looks[i].apply(s.points[hip])!) < 6)
        }
    }

    @Test("The movement is stored with the results and read back")
    func stored() throws {
        let looks = (0..<5).map { Scenery.look(Double($0), 0.3 * Double($0)) }, motion = CameraMotion(looks.map { looks[2] * $0.inverse! }, fixed: 2)
        let back = try JSONDecoder().decode(CameraMotion.self, from: JSONEncoder().encode(motion))
        #expect(back == motion && back.frame == 2)
        let p = Vec2(100, 80), there = motion.map(from: 0, to: 4).apply(p)!
        #expect(there.distance(to: looks[4].apply(looks[0].inverse!.apply(p)!)!) < 0.01)
        let other = motion.fixed(to: 4)
        #expect(other.toFixed(4).apply(p)!.distance(to: p) < 0.01 && other.map(from: 0, to: 4).apply(p)!.distance(to: there) < 0.02)
    }
}
