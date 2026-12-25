import Testing
import Foundation
import CoreGraphics
@testable import TennisKit

/// The camera's place at the court, and everything that follows from it.
@Suite("Court")
struct CourtTests {
    static let size = Vec2(1920, 1080)

    /// Where people put their phones.
    static func camera(_ view: CameraView, shift: Vec3 = .zero, fieldOfView: Double = 61) -> CourtCamera {
        let position: Vec3, target: Vec3
        switch view {
        case .side: position = Vec3(9.5, 1.7, 0.5); target = Vec3(0, 0.9, 1)
        case .sideBack: position = Vec3(8.2, 1.7, -5.4); target = Vec3(0, 0.8, 5)
        case .sideFront: position = Vec3(8.5, 1.7, 8); target = Vec3(0, 0.8, 2)
        case .front: position = Vec3(0.5, 2.4, 25.5); target = Vec3(0, 0.8, 4)
        default: position = Vec3(0.6, 1.8, -6.2); target = Vec3(0.2, 0.8, 8)
        }
        let focal = size.x / 2 / tan(Angle.radians(fieldOfView) / 2)
        return CourtCamera(SyntheticCamera(position: position + shift, target: target + shift, focal: focal, imageWidth: size.x, imageHeight: size.y))
    }

    @Test("Court to picture and back", arguments: [CameraView.back, .sideBack, .side, .sideFront, .front])
    func roundTrip(view: CameraView) throws {
        var camera = Self.camera(view)
        for bend in [0.0, 0.02, -0.02] {
            camera.bend = bend
            var seen = 0
            for x in stride(from: -5.0, through: 5, by: 1) { for z in stride(from: -1.0, through: 23, by: 2) {
                guard let p = camera.project(Vec3(x, 0, z)), p.x > 0, p.y > 0, p.x < Self.size.x, p.y < Self.size.y else { continue }
                let back = try #require(camera.ground(at: p))
                #expect(back.distance(to: Vec2(x, z)) < 0.03)
                // The other end of the court looks just the same.
                let other = try #require(camera.fromOtherEnd.project(Vec3(-x, 0, CourtModel.length - z)))
                #expect(other.distance(to: p) < 0.01)
                seen += 1
            } }
            #expect(seen > 5)
        }
        camera.bend = 0
        let h = try #require(camera.imageToCourt), p = try #require(camera.project(Vec3(1, 0, 3)))
        #expect(try #require(h.apply(p)).distance(to: Vec2(1, 3)) < 1e-6)
        let small = camera.scaled(to: 960), q = try #require(small.project(Vec3(1, 1, 3)))
        #expect((q * 2).distance(to: try #require(camera.project(Vec3(1, 1, 3)))) < 1e-6)
    }

    @Test("From points marked by hand to the camera", arguments: [CameraView.back, .sideBack, .side, .sideFront, .front], [0.0, 3])
    func marks(view: CameraView, sloppiness: Double) throws {
        let camera = Self.camera(view)
        var rng = SeededRandom(seed: 5), tried = 0
        for preset in CourtCalibration.Preset.allCases {
            let spots = preset.courtPoints.compactMap { camera.project(Vec3($0.x, 0, $0.y)) }
            guard spots.count == 4 else { continue }
            let marks = CourtCalibration(preset: preset, imagePoints: spots.map { $0 + Vec2(rng.gaussian(), rng.gaussian()) * sloppiness })
            for known in [nil, 64.0] as [Double?] where sloppiness == 0 || known != nil {
                let found = try #require(marks.camera(width: Self.size.x, height: Self.size.y, fieldOfView: known), "\(preset)")
                let off = found.position.distance(to: camera.position)
                #expect(off < (sloppiness == 0 ? (known == nil ? 0.02 : 0.6) : 1.5), "\(preset): \(off) m, lens \(found.fieldOfViewDegrees)°")
                // What counts: where things are on the court around the player.
                for q in [Vec3(0, 0, 0.5), Vec3(2, 0, 1), Vec3(-1, 0, 4)] {
                    guard let p = camera.project(q), p.x > 0, p.x < Self.size.x, p.y > 0, p.y < Self.size.y, let g = found.ground(at: p) else { continue }
                    // Far from a low camera, a pixel is a long way on the ground.
                    let far = camera.depth(of: q), perPixel = far * far / (camera.position.y * camera.focal)
                    #expect(g.distance(to: Vec2(q.x, q.z)) < (sloppiness == 0 ? 0.05 : max(0.45, 3 * sloppiness * perPixel)), "\(preset): \(q) → \(g)")
                }
                tried += 1
            }
        }
        #expect(tried > 0)
    }

    @Test("Any four points in the picture are enough", arguments: [CameraView.back, .sideBack, .side, .sideFront, .front], [0.0, 4])
    func anyPoints(view: CameraView, sloppiness: Double) throws {
        var rng = SeededRandom(seed: 11)
        // Close behind the baseline too, where its corners are outside the picture.
        for shift in [Vec3.zero, Vec3(0, 0, view == .back ? 3 : 0.5)] {
            let camera = Self.camera(view, shift: shift), best = camera.bestLandmarks()
            #expect(best.count == 4 && Set(best.map(\.id)).count == 4)
            #expect(best.allSatisfy { $0.spot.x > 0 && $0.spot.y > 0 && $0.spot.x < Self.size.x && $0.spot.y < Self.size.y })
            if view == .back, shift.z > 0 { #expect(!camera.landmarksInPicture().contains { $0.landmark.place.y == 0 && abs($0.landmark.place.x) > 1 }) }
            let marks = best.map { CourtMark(landmark: $0.landmark, spot: $0.spot + Vec2(rng.gaussian(), rng.gaussian()) * sloppiness) }
            let stored = try JSONDecoder().decode(CourtCalibration.self, from: JSONEncoder().encode(CourtCalibration(marks: marks)))
            #expect(stored.marks.map(\.id) == marks.map(\.id) && zip(stored.marks, marks).allSatisfy { $0.spot.distance(to: $1.spot) < 0.1 })
            let found = try #require(stored.camera(width: Self.size.x, height: Self.size.y, fieldOfView: 63)), off = found.position.distance(to: camera.position)
            #expect(off < (sloppiness == 0 ? 0.6 : 1.5), "\(off) m")
            // Once moved onto the lines, that camera counts, whatever size the picture had.
            let exact = try #require(CourtCalibration(marks: marks, fitted: camera.scaled(to: 960)).camera(width: Self.size.x, height: Self.size.y, fieldOfView: 63))
            #expect(exact.position.distance(to: camera.position) < 1e-9 && abs(exact.focal - camera.focal) < 1e-6)
        }
    }

    /// Marking one point after the other, some of them outside the picture, easily leads to three on the same line.
    @Test("Three of the four points may lie on one line", arguments: [0.0, 3])
    func threeOnALine(sloppiness: Double) throws {
        // From a back corner, close by: the right end of the service line isn't in the picture.
        let camera = CourtCamera(position: Vec3(8.5, 1.62, -5.55), yaw: Angle.radians(-38), pitch: 0.09, roll: 0.01, focal: 960 / tan(Angle.radians(36.8)), width: Self.size.x, height: Self.size.y)
        var rng = SeededRandom(seed: 3)
        let marks = try [0, 2, 3, 4].map { id in
            let place = CourtModel.landmarks[id].place
            return CourtMark(landmark: CourtModel.landmarks[id], spot: try #require(camera.project(Vec3(place.x, 0, place.y))) + Vec2(rng.gaussian(), rng.gaussian()) * sloppiness)
        }
        #expect(CourtModel.besideTheLine(marks.map(\.landmark.place)) == 1)
        let found = try #require(CourtCalibration(marks: marks).camera(width: Self.size.x, height: Self.size.y, fieldOfView: 70)), off = found.position.distance(to: camera.position)
        #expect(off < (sloppiness == 0 ? 0.5 : 1.2), "\(off) m")
        for m in marks { #expect(try #require(found.project(Vec3(m.landmark.place.x, 0, m.landmark.place.y))).distance(to: m.spot) < 12) }

        // All on one line: the camera could be anywhere around it.
        let line = [0, 3, 4, 6].map { CourtModel.landmarks[$0] }
        #expect(CourtModel.besideTheLine(line.map(\.place)) == 0)
        #expect(CourtCamera.fit(to: line.compactMap { l in camera.project(Vec3(l.place.x, 0, l.place.y)).map { (place: l.place, spot: $0) } }, width: Self.size.x, height: Self.size.y, fieldOfView: 70) == nil)
    }

    @Test("Asks for points that help") func order() throws {
        var marked: [Int] = []
        for _ in 0..<4 { marked.append(try #require(CourtModel.nextLandmark(after: marked.last, marked: marked)).id) }
        #expect(marked == [0, 1, 2, 3])
        // The next in the row would be the third on the left singles line.
        #expect(CourtModel.nextLandmark(after: 3, marked: [0, 2, 3])?.id == 5)
        // Four on that line: one beside it, and none of those that are marked.
        #expect(CourtModel.nextLandmark(after: 6, marked: [0, 3, 4, 6]).map { abs($0.place.x + CourtModel.singlesHalfWidth) > 1 } == true)
        #expect(CourtModel.nextLandmark(after: nil, marked: CourtModel.landmarks.map(\.id)) == nil)
        #expect(CourtModel.besideTheLine([]) == 0 && CourtModel.besideTheLine([Vec2(0, 0), Vec2(1, 0)]) == 0)
        #expect(CourtModel.besideTheLine(CourtCalibration.Preset.fullSingles.courtPoints) == 2)
    }

    @Test("Marks stored by earlier versions still count")
    func oldMarks() throws {
        let camera = Self.camera(.sideBack), spots = CourtCalibration.Preset.nearHalfSingles.courtPoints.compactMap { camera.project(Vec3($0.x, 0, $0.y)) }
        let json = #"{"preset":"nearHalfSingles","imagePoints":["# + spots.map { "[\($0.x),\($0.y)]" }.joined(separator: ",") + "]}"
        let old = try JSONDecoder().decode(CourtCalibration.self, from: Data(json.utf8))
        #expect(old.marks.count == 4)
        #expect(try #require(old.camera(width: Self.size.x, height: Self.size.y)).position.distance(to: camera.position) < 0.05)
    }

    @Test("Lines are drawn only where the camera can see them")
    func seenLines() throws {
        // In the middle of the court, looking to the net: the lines behind it must not turn up upside down.
        let camera = CourtCamera(position: Vec3(0, 1.7, 5), yaw: 0.1, pitch: 0.1, roll: 0, focal: 1600, width: Self.size.x, height: Self.size.y)
        let rows = camera.seenLines()
        #expect(!rows.isEmpty && rows.allSatisfy { $0.count > 1 })
        let horizon = try #require(camera.project(Vec3(500, 0, 5000))).y
        #expect(rows.joined().allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.y > horizon - 1 })
        #expect(camera.seenNet().joined().count > 10)
        #expect(Self.camera(.back).seenLines().count == CourtModel.lines.count)
    }

    // MARK: Finding the lines

    static func picture(of camera: CourtCamera, seed: UInt64, withCourt: Bool = true) -> CourtFinder.Picture {
        let w = Int(camera.width), h = Int(camera.height)
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        var rng = SeededRandom(seed: seed)
        CourtPainter.paint(ctx, camera, &rng, withCourt: withCourt)
        var p = CourtFinder.Picture(ctx.makeImage()!)!
        for i in p.pixels.indices { p.pixels[i] = UInt8(max(0, min(255, Double(p.pixels[i]) + rng.gaussian() * 2))) }
        return p
    }

    @Test("The court is found by its lines", arguments: [CameraView.back, .sideBack, .side, .front], [UInt64(1), 2])
    func found(view: CameraView, seed: UInt64) throws {
        let camera = Self.camera(view), picture = Self.picture(of: camera, seed: seed)
        let found = try #require(CourtFinder.find(in: picture, fieldOfView: 66))
        #expect(found.isCertain, "support \(found.support), error \(found.error), \(found.linesAlong) + \(found.linesAcross) lines")
        let off = [found.camera, found.camera.fromOtherEnd].map { $0.position.distance(to: camera.position) }.min()!
        #expect(off < 0.25, "\(off) m off")
        #expect(abs(found.camera.fieldOfViewDegrees - camera.fieldOfViewDegrees) < 2)
    }

    @Test("No court is made up where there is none", arguments: [UInt64(1), 2, 3])
    func noCourt(seed: UInt64) {
        let picture = Self.picture(of: Self.camera(.back), seed: seed, withCourt: false)
        let found = CourtFinder.find(in: picture, fieldOfView: 61)
        #expect(found?.isCertain != true, "\(String(describing: found))")
    }

    @Test("Rough marks snap to the lines", arguments: [CameraView.back, .sideBack])
    func snap(view: CameraView) throws {
        let camera = Self.camera(view), picture = Self.picture(of: camera, seed: 4)
        var rng = SeededRandom(seed: 9)
        let preset = CourtCalibration.Preset.nearHalfSingles
        let spots = preset.courtPoints.compactMap { camera.project(Vec3($0.x, 0, $0.y)) }.map { $0 + Vec2(rng.gaussian(), rng.gaussian()) * 5 }
        let rough = try #require(CourtCalibration(preset: preset, imagePoints: spots).camera(width: Self.size.x, height: Self.size.y, fieldOfView: 63))
        let exact = try #require(CourtFinder.snap(rough, to: picture))
        #expect(exact.camera.position.distance(to: camera.position) < 0.15)
        // Marks that are nowhere near any lines stay as they are.
        var wrong = rough
        wrong.yaw += 0.5
        #expect(CourtFinder.snap(wrong, to: Self.picture(of: camera, seed: 4, withCourt: false)) == nil)
    }

    // MARK: The ball over the court

    @Test("A shot is followed through its bounce", arguments: [CameraView.back, .sideBack, .side, .front], [22.0, 31, 48])
    func follow(view: CameraView, speed: Double) throws {
        let camera = Self.camera(view), isServe = speed > 45
        var rng = SeededRandom(seed: UInt64(speed) + 3)
        let start = CourtFlightFitter.State(p: Vec3(isServe ? -0.2 : 0.8, isServe ? 2.6 : 1.0, 0.4), v: Vec3(-0.12 * speed, isServe ? -0.05 * speed : (speed < 25 ? 6.2 : 3.6), 0.98 * speed))
        let spin = CourtFlightFitter.Spin(top: 0.1, side: 0.02)
        let landing = try #require(CourtFlightFitter.fly(start, spin: spin, times: []).landing)
        let v = landing.state.v, rebound = Vec3(0.7 * v.x, -0.7 * v.y, 0.62 * v.z)
        let times = (0..<100).map { Double($0) / 60 }.filter { $0 < landing.time + 0.4 }
        let way = CourtFlightFitter.path(start, spin: spin, rebound: rebound, times: times).at
        var samples: [CourtFlightFitter.Sample] = [], spots: [(time: Double, candidates: [BallCandidate])] = []
        for (t, p) in zip(times, way) {
            var candidates = (0..<6).map { _ in BallCandidate(position: Vec2(rng.uniform() * 1920, 300 + rng.uniform() * 500), radius: 2, score: 0.15) }
            if let q = camera.project(p), q.x > 0, q.y > 0, q.x < 1920, q.y < 1080 {
                let spot = q + Vec2(rng.gaussian(), rng.gaussian()) * 0.6
                // The strict search sees it for a third of a second, then only a faint spot is left, and not always.
                if t < 0.35 { samples.append(.init(time: t, point: spot, width: 2 * BallPhysics.radius * camera.focal / camera.depth(of: p) * (1.1 + 0.1 * rng.gaussian()))) }
                else if rng.uniform() < 0.75 { candidates.append(BallCandidate(position: spot, radius: 2, score: 0.12)) }
            }
            spots.append((t, candidates))
        }
        // From in front the ball comes straight at the camera, from the side it is gone after a few pictures: whatever is said must hold.
        guard samples.count >= 4 else { return }
        let contact = try #require(camera.project(start.p))
        let e = CourtFlightFitter.Expectation(contact: contact, place: Vec2(start.p.x + 0.2, start.p.z - 0.25), isServe: isServe)
        let fit = try #require(CourtFlightFitter.follow(samples: samples, spots: spots, camera: camera, expecting: e, noise: 1, frameTime: 1.0 / 60))
        let truth = start.v.length
        #expect(abs(fit.speed - truth) < max(0.07 * truth, 2.5 * fit.speedError), "\(fit.speed) ± \(fit.speedError) instead of \(truth), bounce seen: \(fit.bounceSeen)")
        if view == .back || view == .sideBack {
            #expect(fit.bounceSeen)
            #expect(abs(fit.speed - truth) < 0.07 * truth, "\(fit.speed) instead of \(truth)")
            #expect(try #require(fit.landing).distance(to: Vec2(landing.state.p.x, landing.state.p.z)) < 0.5)
            #expect(abs(try #require(fit.landingTime) - landing.time) < 0.02)
            let over = try #require(CourtFlightFitter.netClearance(start, spin: spin))
            #expect(abs(try #require(fit.netClearance) - over) < 0.15)
        }
    }

    @Test("A path no ball would fly is refused")
    func refused() {
        let camera = Self.camera(.back)
        let circle = (0..<20).map { i in CourtFlightFitter.Sample(time: Double(i) / 60, point: Vec2(900 + 150 * cos(0.23 * Double(i)), 500 + 150 * sin(0.23 * Double(i)))) }
        #expect(CourtFlightFitter.follow(samples: circle, camera: camera, expecting: .init(contact: circle[0].point, place: Vec2(0, 0)), noise: 1, frameTime: 1.0 / 60) == nil)
    }

    @Test("Faint spots behind the net are found")
    func behindNet() throws {
        let camera = Self.camera(.back), w = 960, h = 540
        func planes(ballAt p: Vec2?, _ rng: inout SeededRandom) -> FramePlanes {
            var luma = [UInt8](repeating: 90, count: w * h), yellow = [UInt8](repeating: 40, count: w * h)
            // The mesh.
            for y in 0..<h { for x in 0..<w where (x + y) % 5 == 0 || (x - y + 2 * h) % 5 == 0 { luma[y * w + x] = 60 } }
            if let p { for dy in -2...2 { for dx in -2...2 where dx * dx + dy * dy <= 4 && (dx + dy) % 2 == 0 {
                let i = (Int(p.y) + dy) * w + Int(p.x) + dx
                luma[i] = 120; yellow[i] = 75
            } } }
            for i in luma.indices { luma[i] = UInt8(max(0, min(255, Double(luma[i]) + rng.gaussian() * 1.5))) }
            return FramePlanes(width: w, height: h, scale: 2, luma: luma, yellow: yellow)
        }
        let search = try #require(NetSearch(camera: camera, width: w, height: h))
        var rng = SeededRandom(seed: 3)
        let behind = try #require(camera.project(Vec3(-2, 0.4, 16))) / 2
        let found = search.find(planes(ballAt: behind, &rng), before: planes(ballAt: nil, &rng), after: planes(ballAt: nil, &rng))
        #expect(found.contains { $0.position.distance(to: behind * 2) < 4 }, "\(behind * 2): \(found.map(\.position))")
        #expect(found.count <= 12)
    }

    // MARK: Whole sessions

    @Test("With the court every shot gets a speed, a landing spot and a height over the net", arguments: [CameraView.back, .sideBack, .side], [Side.right, .left])
    func session(view: CameraView, hand: Side) throws {
        var scenario = SyntheticScenario.demoRally(view: view, handedness: hand)
        scenario.imageWidth = 1920; scenario.imageHeight = 1080
        let shift = scenario.strokes
        let c = Self.camera(view)
        let camera = SyntheticCamera(position: c.position, target: c.position + c.axes.forward, focal: c.focal, imageWidth: 1920, imageHeight: 1080)
        let player = SyntheticPlayer(scenario: scenario, camera: camera, baseYaw: 0, basePosition: .zero, isOpponent: false)
        let scan = SyntheticScan.make(player: player, court: true)
        // Nothing is set by hand.
        let report = try AnalysisPipeline.analyze(scan: scan, settings: AnalysisSettings())
        #expect(report.strokes.map(\.type) == shift.map(\.type))
        #expect(report.cameraView == view)
        #expect(report.handedness == hand)
        #expect(report.heightMeasured == true && abs(report.heightMeters - scenario.heightMeters) < 0.08, "\(report.heightMeters)")
        #expect(report.movement.method == "court")
        for (stroke, truth) in zip(report.strokes, shift) {
            let speed = try #require(stroke.ballSpeed, "no speed at \(truth.contactTime)")
            #expect(abs(speed - truth.ballSpeed) < 0.12 * truth.ballSpeed, "\(truth.type): \(speed) instead of \(truth.ballSpeed)")
            let shot = try #require(stroke.shot)
            #expect(shot.path.count > 10 && shot.path.count == shot.pathTimes.count)
            guard view == .back else { continue }
            let target = truth.type == .serve ? Vec2(-1.6 * hand.sign, 18.2) : Vec2((truth.type == .backhand ? 2.2 : -2.2) * hand.sign, 19.5)
            #expect(try #require(shot.landing).distance(to: target) < 1.2, "\(truth.type): \(shot.landing!) instead of \(target)")
            #expect(try #require(shot.netClearance) > 0)
        }
        if view == .back { #expect(report.strokes.last?.serve?.landedIn == true) }
    }

    /// Where a serve is hit from the front foot, and how high, follows from the line of sight to the ball.
    @Test("With the court serves are measured from the baseline", arguments: [CameraView.back, .sideBack, .side], [Side.right, .left])
    func serves(view: CameraView, hand: Side) throws {
        let player = SyntheticPlayer(scenario: .servePractice(view: view, handedness: hand))
        let report = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player, court: true), settings: AnalysisSettings())
        #expect(report.court != nil)
        let limits: [MetricKey: Double] = [.tossSide: 0.09, .tossInFront: 0.09, .ballContactHeight: 0.05]
        for s in player.scenario.strokes {
            let found = try #require(SyntheticAnalysisTests.match(s, in: report)), truth = ServeTruth(player, s)
            #expect(found.metric(view == .back ? .tossSide : .tossInFront) != nil && found.metric(.ballContactHeight) != nil)
            for (key, limit) in limits {
                guard let measured = found.metric(key)?.value, let real = truth.values[key] else { continue }
                #expect(abs(measured - real) <= limit, "\(key.rawValue) at \(s.contactTime): \(measured) instead of \(real)")
            }
        }
    }

    @Test("The player's end of the court is the one they stand on")
    func otherEnd() throws {
        var scenario = SyntheticScenario.demoRally(view: .back)
        scenario.duration = 8; scenario.strokes = Array(scenario.strokes.prefix(2))
        let player = SyntheticPlayer(scenario: scenario)
        var scan = SyntheticScan.make(player: player, court: true)
        let usual = try AnalysisPipeline.analyze(scan: scan, settings: AnalysisSettings())
        scan.court = scan.court?.fromOtherEnd
        let turned = try AnalysisPipeline.analyze(scan: scan, settings: AnalysisSettings())
        #expect(turned.cameraView == .back)
        #expect(turned.strokes.map(\.type) == usual.strokes.map(\.type))
        #expect(try #require(turned.court).position.distance(to: try #require(usual.court).position) < 1e-6)
    }

    @Test("A court on which the player can't be standing is ignored, and so is one the user calls wrong")
    func wrongCourt() throws {
        var scenario = SyntheticScenario.demoRally(view: .back)
        scenario.duration = 8; scenario.strokes = Array(scenario.strokes.prefix(2))
        var scan = SyntheticScan.make(player: SyntheticPlayer(scenario: scenario), court: true)
        var settings = AnalysisSettings()
        settings.ignoresFoundCourt = true
        #expect(try AnalysisPipeline.analyze(scan: scan, settings: settings).court == nil)
        scan.court?.position.x += 30
        let report = try AnalysisPipeline.analyze(scan: scan, settings: AnalysisSettings())
        #expect(report.court == nil && report.heightAssumed && report.heightMeasured == nil)
        #expect(report.strokes.count == 2)
    }

    @Test("The flight shows up in the report, the table and on the video")
    func flightInReport() throws {
        let c = Self.camera(.back)
        var scenario = SyntheticScenario.demoRally(view: .back, handedness: .right)
        scenario.imageWidth = 1920; scenario.imageHeight = 1080
        let camera = SyntheticCamera(position: c.position, target: c.position + c.axes.forward, focal: c.focal, imageWidth: 1920, imageHeight: 1080)
        let player = SyntheticPlayer(scenario: scenario, camera: camera, baseYaw: 0, basePosition: .zero, isOpponent: false)
        let report = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player, court: true), settings: AnalysisSettings())
        let stroke = try #require(report.strokes.first { $0.shot?.landing != nil }), shot = stroke.shot!, time = try #require(shot.flightTime)
        // While the ball is in the air and shortly after its bounce, not before the hit and not much later.
        #expect(report.flight(at: stroke.contactTime + 0.5 * time)?.id == stroke.id)
        #expect(report.flight(at: stroke.contactTime + time + 0.2)?.id == stroke.id)
        #expect(report.flight(at: stroke.contactTime - 0.1)?.id != stroke.id)
        #expect(report.flight(at: stroke.contactTime + time + 1.2)?.id != stroke.id)
        // In: well inside the singles court. Out: beyond the baseline. Undecided: as near to a line as the ball could be measured.
        var ball = stroke
        ball.type = .forehand
        for (spot, inside) in [(Vec2(0, 20), true), (Vec2(0, 25.5), false), (Vec2(5, 18), false), (Vec2(0, 23.75), nil)] as [(Vec2, Bool?)] {
            ball.shot?.landing = spot
            #expect(ball.landedIn == inside, "\(spot)")
        }
        let rows = ReportFormatter.csv(report).split(separator: "\n").map { $0.split(separator: ",", omittingEmptySubsequences: false) }
        #expect(Set(rows.map(\.count)).count == 1)
        let column = try #require(rows[0].firstIndex(of: "landing_along_m"))
        #expect(abs(try #require(Double(rows[1 + report.strokes.firstIndex { $0.id == stroke.id }!][column])) - shot.landing!.y) < 0.01)
        #expect(ReportFormatter.text(report).contains("over the net, landed"))
    }

    @Test("In or out")
    func inOrOut() {
        func shot(_ x: Double, _ y: Double, seen: Bool = true, error: Double = 0.2) -> ShotDetail {
            ShotDetail(speedError: 1, contact: .zero, contactHeight: 1, landing: Vec2(x, y), landingError: error, bounceSeen: seen)
        }
        #expect(shot(0, 20).isIn(doubles: false) == true)
        #expect(shot(0, 24.5).isIn(doubles: false) == false)
        #expect(shot(4.8, 20).isIn(doubles: false) == false)
        #expect(shot(4.8, 20).isIn(doubles: true) == true)
        #expect(shot(0, 23.8).isIn(doubles: false) == nil)                       // on the line, as far as anyone can tell
        #expect(shot(0, 23, seen: false, error: 1.5).isIn(doubles: false) == nil)
        #expect(shot(0, 11).isIn(doubles: false) == false)                       // into the net
        #expect(CourtModel.serveWasIn(Vec2(-2, 17), error: Vec2(0.1, 0.2), serverX: 1) == true)
        #expect(CourtModel.serveWasIn(Vec2(2, 17), error: Vec2(0.1, 0.2), serverX: 1) == false)
        #expect(CourtModel.serveWasIn(Vec2(-2, 18.3), error: Vec2(0.1, 0.2), serverX: 1) == nil)
    }

    @Test("Nothing is measured across a cut in the video")
    func cut() throws {
        var a = SyntheticScenario.demoRally(view: .back)
        a.strokes = [SyntheticStroke(type: .forehand, contactTime: 2, quality: 0.8), SyntheticStroke(type: .forehand, contactTime: 6.5, quality: 0.8)]
        a.duration = 8
        let camera = SyntheticPlayer(scenario: a).camera
        let here = SyntheticScan.make(player: SyntheticPlayer(scenario: a), court: true)
        let there = SyntheticScan.make(player: SyntheticPlayer(scenario: a, camera: camera, baseYaw: 0, basePosition: Vec3(1.6, 0, 0), isOpponent: false), court: true)
        // From the 4th second on the player stands elsewhere, from one picture to the next.
        var scan = here
        let from = scan.times.firstIndex { $0 >= 4 }!
        for i in from..<scan.times.count { scan.people[i] = there.people[i]; scan.ballCandidates[i] = there.ballCandidates[i] }
        let report = try AnalysisPipeline.analyze(scan: scan, settings: AnalysisSettings()), whole = try AnalysisPipeline.analyze(scan: here, settings: AnalysisSettings())
        #expect(report.strokes.map(\.type) == [.forehand, .forehand])
        #expect(report.movement.maxSpeed < whole.movement.maxSpeed + 0.8, "\(report.movement.maxSpeed) instead of \(whole.movement.maxSpeed)")
        #expect(report.movement.distanceMeters < whole.movement.distanceMeters + 1.0)
        let frames = scan.people.map(\.first)
        let series = PoseSeries(frames: frames, times: scan.times, sampleRate: 60)
        #expect(series.breaks == [from])
        #expect(PoseSeries(frames: here.people.map(\.first), times: here.times, sampleRate: 60).breaks.isEmpty)
    }
}

/// Draws a court the way a camera might see it, with things around that look like lines.
enum CourtPainter {
    static func paint(_ ctx: CGContext, _ camera: CourtCamera, _ r: inout SeededRandom, withCourt: Bool = true) {
        func shade(_ v: Double, _ alpha: Double = 1) -> CGColor { CGColor(gray: v, alpha: alpha) }
        func polygon(_ pts: [Vec3], _ color: CGColor) {
            var out: [Vec3] = []
            for i in pts.indices {
                let a = pts[i], b = pts[(i + 1) % pts.count], da = camera.depth(of: a), db = camera.depth(of: b)
                if da >= 0.2 { out.append(a) }
                if (da >= 0.2) != (db >= 0.2) { out.append(Vec3.lerp(a, b, (0.2 - da) / (db - da))) }
            }
            let q = out.compactMap { camera.project($0)?.cgPoint }
            guard q.count >= 3 else { return }
            ctx.setFillColor(color); ctx.beginPath(); ctx.addLines(between: q); ctx.closePath(); ctx.fillPath()
        }
        func u(_ a: Double, _ b: Double) -> Double { a + (b - a) * r.uniform() }
        ctx.setFillColor(shade(u(0.1, 0.8))); ctx.fill(CGRect(x: 0, y: 0, width: camera.width, height: camera.height))
        polygon([Vec3(-10, 0, -8), Vec3(10, 0, -8), Vec3(10, 0, 32), Vec3(-10, 0, 32)], shade(u(0.3, 0.6)))
        // Fence posts and rails.
        for x in stride(from: -10.0, through: 10, by: 2.5) { polygon([Vec3(x, 0, 32), Vec3(x + 0.08, 0, 32), Vec3(x + 0.08, 3.5, 32), Vec3(x, 3.5, 32)], shade(u(0.2, 0.9))) }
        for z in stride(from: -8.0, through: 32, by: 2.5) { for x in [-10.0, 10] { polygon([Vec3(x, 0, z), Vec3(x, 0, z + 0.08), Vec3(x, 3.5, z + 0.08), Vec3(x, 3.5, z)], shade(u(0.2, 0.9))) } }
        for y in [1.2, 2.4, 3.5] {
            let c = shade(u(0.2, 0.9))
            for x in [-10.0, 10] { polygon([Vec3(x, y, -8), Vec3(x, y, 32), Vec3(x, y + 0.06, 32), Vec3(x, y + 0.06, -8)], c) }
            polygon([Vec3(-10, y, 32), Vec3(10, y, 32), Vec3(10, y + 0.06, 32), Vec3(-10, y + 0.06, 32)], c)
        }
        let d = CourtModel.doublesHalfWidth, e = CourtModel.singlesHalfWidth, L = CourtModel.length, q = CourtModel.serviceLineFromBaseline, n = CourtModel.netY
        if withCourt {
            polygon([Vec3(-d, 0, 0), Vec3(d, 0, 0), Vec3(d, 0, L), Vec3(-d, 0, L)], shade(u(0.25, 0.5)))
            let white = shade(u(0.78, 0.95))
            func strip(_ x0: Double, _ z0: Double, _ x1: Double, _ z1: Double) { polygon([Vec3(x0, 0, z0), Vec3(x1, 0, z0), Vec3(x1, 0, z1), Vec3(x0, 0, z1)], white) }
            for m in [-1.0, 1] { strip(m * d, 0, m * (d - 0.05), L); strip(m * e, 0, m * (e - 0.05), L) }
            strip(-d, 0, d, 0.1); strip(-d, L - 0.1, d, L); strip(-e, q, e, q + 0.05); strip(-e, L - q - 0.05, e, L - q); strip(-0.025, q, 0.025, L - q)
            strip(-0.025, 0.1, 0.025, 0.2); strip(-0.025, L - 0.2, 0.025, L - 0.1)
            // The net: a see-through dark sheet with a white band.
            let post = d + 0.914
            polygon([Vec3(-post, 0, n), Vec3(post, 0, n), Vec3(post, 1.07, n), Vec3(0, 0.914, n), Vec3(-post, 1.07, n)], shade(0.1, 0.6))
            polygon([Vec3(-post, 1.0, n), Vec3(0, 0.85, n), Vec3(post, 1.0, n), Vec3(post, 1.07, n), Vec3(0, 0.914, n), Vec3(-post, 1.07, n)], white)
        }
        // A bench and somebody standing around.
        for k in 0..<4 { let y = 0.4 + 0.12 * Double(k); polygon([Vec3(8, y, 9), Vec3(8, y, 11), Vec3(8, y + 0.07, 11), Vec3(8, y + 0.07, 9)], shade(0.95)) }
        let x = u(-3, 3)
        polygon([Vec3(x - 0.25, 0, 0), Vec3(x + 0.25, 0, 0), Vec3(x + 0.25, 1.8, 0), Vec3(x - 0.25, 1.8, 0)], shade(u(0.1, 0.9)))
    }
}
