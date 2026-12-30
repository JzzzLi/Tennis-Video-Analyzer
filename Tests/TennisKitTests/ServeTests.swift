import Foundation
import Testing
@testable import TennisKit

/// What the synthetic player really does in a serve, measured on the three-dimensional model.
struct ServeTruth {
    var load = 0.0, release = 0.0, peakTime = 0.0
    /// When the hand is lowest against the elbow, behind the back.
    var drop = 0.0
    var values: [MetricKey: Double] = [:]

    init(_ player: SyntheticPlayer, _ s: SyntheticStroke) {
        let H = player.scenario.heightMeters, d = player.scenario.handedness, nd = d.opposite, tc = s.contactTime
        let ball = SyntheticBall(player: player)
        release = tc - s.tossTime
        // Deepest knee bend.
        let times = stride(from: tc - 0.9, through: tc - 0.1, by: 1.0 / 240).map { $0 }
        load = times.min { player.pose(at: $0)[.root].y < player.pose(at: $1)[.root].y } ?? tc - 0.4
        drop = stride(from: tc - 0.3, through: tc - 0.04, by: 1.0 / 240).min { a, b in
            let p = player.pose(at: a), q = player.pose(at: b)
            return p[.wrist(d)].y - p[.elbow(d)].y < q[.wrist(d)].y - q[.elbow(d)].y
        } ?? tc
        let trophy = player.pose(at: load), hit = player.pose(at: tc)
        func angle(_ a: Vec3, _ b: Vec3, _ c: Vec3) -> Double {
            Angle.degrees(acos(((a - b).normalized.dot((c - b).normalized)).clamped(to: -1...1)))
        }
        values[.kneeFlexion] = (Side.allCases.map { angle(trophy[.hip($0)], trophy[.knee($0)], trophy[.ankle($0)]) }.reduce(0, +)) / 2
        values[.trophyElbowAngle] = angle(trophy[.shoulder(d)], trophy[.elbow(d)], trophy[.wrist(d)])
        let line = trophy[.shoulder(nd)] - trophy[.shoulder(d)]
        values[.shoulderTilt] = Angle.degrees(asin(line.y / line.length))
        // Against the line through both shoulders, as far out as the elbow is.
        values[.trophyElbow] = (trophy[.elbow(d)].y - trophy[.shoulder(d)].y) / H + BodyModel.upperArmRatio * line.y / line.length
        values[.driveTime] = tc - load
        values[.legDrive] = (stride(from: tc - 0.03, through: tc + 0.1, by: 1.0 / 240).map { player.pose(at: $0)[.root].y }.max()! - trophy[.root].y) / H
        values[.jump] = (Side.allCases.map { hit[.ankle($0)].y }.min()! / H - BodyModel.ankleHeightRatio)
        // The toss.
        let flight = stride(from: release + 0.002, through: tc - 0.002, by: 0.002).compactMap { t in ball.position(at: t).map { (t, $0) } }
        let top = flight.max { $0.1.y < $1.1.y }!
        peakTime = top.0
        let contact = hit.racketHead, foot = trophy[.ankle(nd)]
        values[.tossPeak] = top.1.y / H
        values[.tossDrop] = (top.1.y - contact.y) / H
        values[.tossTime] = s.tossTime
        values[.ballContactHeight] = contact.y / H
        values[.tossInFront] = (contact.z - foot.z) / H
        values[.tossSide] = (contact.x - foot.x) / H * d.sign
        values[.tossHeight] = stride(from: tc - 2, through: tc - 0.15, by: 1.0 / 120).map { player.pose(at: $0)[.wrist(nd)].y }.max()! / H
        values[.armExtension] = hit[.shoulder(d)].distance(to: hit[.wrist(d)]) / (0.332 * H)
        values[.intoCourt] = (player.pose(at: tc + 0.375)[.root].z - trophy[.root].z) / H
        values[.serveFinishHeight] = stride(from: tc + 0.05, through: tc + 0.8, by: 1.0 / 120).map { player.pose(at: $0)[.wrist(d)].y }.min()! / H
        values[.ballSpeed] = s.ballSpeed
    }
}

@Suite("Serves") struct ServeTests {

    /// Five serves, one with a very high toss (out of the picture) and one with a low one: all are recognised, and
    /// what is measured agrees with the three-dimensional model.
    @Test("Serve measurements agree with the truth", arguments: [CameraView.back, .sideBack, .side, .sideFront, .front], [Side.right, .left])
    func measurements(view: CameraView, hand: Side) throws {
        let (player, report) = try SyntheticAnalysisTests.analyze(.servePractice(view: view, handedness: hand))
        #expect(report.strokes.map(\.type) == player.scenario.strokes.map(\.type))
        #expect(report.handedness == hand)
        let tolerance: [MetricKey: Double] = [.tossPeak: 0.16, .tossDrop: 0.12, .tossTime: 0.05, .tossInFront: 0.12, .tossSide: 0.10, .kneeFlexion: 12, .trophyElbow: 0.08, .legDrive: 0.04,
                                              .driveTime: 0.12, .ballContactHeight: 0.07, .intoCourt: 0.05]
        for s in player.scenario.strokes {
            let found = try #require(SyntheticAnalysisTests.match(s, in: report)), truth = ServeTruth(player, s)
            for (key, limit) in tolerance {
                guard let measured = found.metric(key)?.value, let real = truth.values[key] else { continue }
                // Where the knees point towards the camera, only what is too short for any straight leg in a real video counts as a
                // bend. This model has exact legs, and seems to bend them that much less.
                let most = key == .kneeFlexion && !view.isEndOn ? 2 * Angle.degrees(asin(min(1, sin(Angle.radians(real / 2)) / Kinematics.straightLeg(seenFrom: view)))) : real
                #expect(measured >= real - limit && measured <= most + limit, "\(key.rawValue) at \(s.contactTime): \(measured) instead of \(real)")
            }
            #expect(found.metric(.tossPeak) != nil && found.metric(.kneeFlexion) != nil)
            let speed = try #require(found.ballSpeed)
            #expect(abs(speed - s.ballSpeed) < 0.12 * s.ballSpeed, "\(speed) instead of \(s.ballSpeed) m/s")
            #expect(found.keyMoments.map(\.time) == found.keyMoments.map(\.time).sorted())
            // The racket hangs down behind the back just before the hit, long after the knees were bent.
            let drop = try #require(found.moment(.drop)).time, trophy = try #require(found.moment(.trophy)).time
            #expect(abs(drop - truth.drop) < 0.05, "the racket drops at \(drop - s.contactTime) instead of \(truth.drop - s.contactTime)")
            #expect(drop - trophy > 0.09)
        }
    }

    /// With a calibrated court: where each serve landed, and whether it was in. The third one is long.
    @Test("Serves land where they really do", arguments: [Side.right, .left])
    func landings(hand: Side) throws {
        let camera = SyntheticPlayer(scenario: .servePractice(view: .back)).camera
        let (player, report) = try SyntheticAnalysisTests.analyze(.servePractice(view: .back, handedness: hand)) { $0.court = DemoSession.calibration(for: camera) }
        for s in player.scenario.strokes {
            let detail = try #require(SyntheticAnalysisTests.match(s, in: report)?.serve), target = try #require(s.target)
            let landing = try #require(detail.landing)
            #expect(abs(landing.x - target.x * hand.sign) < 0.25 && abs(landing.y - target.y) < 0.6, "\(landing) instead of \(target)")
            #expect(detail.landedIn == (target.y < CourtModel.netY + CourtModel.serviceLineFromNet))
        }
        let summary = try #require(ServeSummary(report.strokes))
        #expect(summary.landingsKnown == 5 && summary.landingsIn == 4)
    }

    /// Close to the line one pixel decides: then nothing is claimed.
    @Test func serveOnTheLine() throws {
        let camera = SyntheticPlayer(scenario: .servePractice(view: .back)).camera
        let h = try #require(DemoSession.calibration(for: camera)?.imageToCourt)
        func verdict(_ y: Double) -> Bool? {
            camera.project(Vec3(-1.5, BallPhysics.radius, y)).flatMap { CourtModel.serveWasIn(ballAt: $0, pixelError: 1.5, serverX: 0, imageToCourt: h) }
        }
        let line = CourtModel.netY + CourtModel.serviceLineFromNet
        #expect(verdict(line - 1) == true)
        #expect(verdict(line + 1) == false)
        #expect(verdict(line + 0.05) == nil)
    }

    /// Serves that are all alike must not be called unsteady because of what the camera adds.
    @Test("The same serve five times is steady", arguments: [CameraView.back, .sideBack, .side])
    func steadyServes(view: CameraView) throws {
        func practice(_ change: (Int, inout SyntheticStroke) -> Void) throws -> ServeSummary {
            var sc = SyntheticScenario.servePractice(view: view)
            sc.strokes = sc.strokes.enumerated().map { i, s in
                var s = SyntheticStroke(type: .serve, contactTime: s.contactTime, quality: 0.85, splitStep: false, ballSpeed: 44, tossTime: 0.97, target: Vec2(-1.5, 17.5))
                change(i, &s)
                return s
            }
            return try #require(ServeSummary(try SyntheticAnalysisTests.analyze(sc).1.strokes))
        }
        let same = try practice { _, _ in }
        #expect(same.serves.count == 5)
        #expect(same.spreads.count >= 5)
        #expect(try #require(same.steadiness) > 85, "\(same.spreads.map { "\($0.key.rawValue) \(Int($0.steadiness))" })")
        let wild = try practice { i, s in s.tossTime = [0.7, 1.2, 0.95, 1.3, 0.8][i]; s.quality = [0.9, 0.5, 0.8, 0.4, 0.7][i]; s.ballSpeed = [48, 34, 44, 38, 50][i] }
        #expect(try #require(wild.steadiness) < 60)
        #expect(try #require(wild.spreads.first { $0.key == .tossPeak }).steadiness < 30)
    }

    @Test func gaugesHoldTheirTargets() {
        for type in StrokeType.allCases {
            for key in MetricKey.allCases {
                guard let g = QualityScorer.gauge(for: key, type: type) else { continue }
                #expect(g.scale.lowerBound <= g.target.lowerBound && g.scale.upperBound >= g.target.upperBound, "\(key) \(type)")
                #expect(g.scale.lowerBound.isFinite && g.scale.upperBound.isFinite)
                #expect(g.position(g.target.lowerBound) < g.position(g.target.upperBound))
            }
        }
    }

    /// Everything the analysis can criticise comes with something to practise.
    @Test func everyTipHasADrill() {
        for type in StrokeType.allCases where type != .unknown {
            for key in MetricKey.allCases {
                guard let r = QualityScorer.rubric(key, for: type), r.tipLow != nil || r.tipHigh != nil else { continue }
                #expect(Coaching.drill(for: key, type: type, value: r.ideal.lowerBound) != nil, "\(key.rawValue) for \(type.rawValue)")
            }
        }
    }

    /// In front of a busy background the ball is made out only when it has left the hand, and its highest point is often above the picture.
    @Test("A toss seen late and in two pieces is put together", arguments: [CameraView.back, .sideBack, .side], [24.0, 60])
    func tossInPieces(view: CameraView, fps: Double) throws {
        var scenario = SyntheticScenario.servePractice(view: view)
        scenario.fps = fps
        let player = SyntheticPlayer(scenario: scenario)
        var scan = SyntheticScan.make(player: player)
        for s in scenario.strokes {
            let truth = ServeTruth(player, s)
            for (f, t) in scan.times.enumerated() where (truth.release - 1.5..<truth.release + 0.12).contains(t) || abs(t - truth.peakTime) < 0.12 { scan.ballCandidates[f] = [] }
        }
        let report = try AnalysisPipeline.analyze(scan: scan, settings: PlayerReturnTests.settings(player))
        #expect(report.strokes.map(\.type) == scenario.strokes.map(\.type))
        var measured = 0
        for s in scenario.strokes {
            let found = try #require(SyntheticAnalysisTests.match(s, in: report)), truth = ServeTruth(player, s)
            guard let time = found.metric(.tossTime)?.value else { continue }
            measured += 1
            #expect(abs(time - s.tossTime) < 0.11, "\(time) instead of \(s.tossTime) s")
            if let drop = found.metric(.tossDrop)?.value { #expect(abs(drop - truth.values[.tossDrop]!) < 0.12, "\(drop) instead of \(truth.values[.tossDrop]!)") }
        }
        // At 24 pictures a second the ball may be out of the picture again after three or four of them, which is too little.
        #expect(measured >= (fps > 30 ? 5 : view == .side ? 1 : 4), "\(measured)")
    }

    /// How long the ball was in the air can't be said if the video begins after it was let go; how far it fell can.
    @Test("A video that begins with the ball in the air", arguments: [CameraView.sideBack, .side])
    func tossCutOff(view: CameraView) throws {
        let serve = SyntheticStroke(type: .serve, contactTime: 0.8, quality: 0.8, splitStep: false, ballSpeed: 42, tossTime: 0.95)
        let (player, report) = try SyntheticAnalysisTests.analyze(SyntheticScenario(strokes: [serve], duration: 2, fps: 60, view: view))
        let found = try #require(report.strokes.first), truth = ServeTruth(player, serve)
        #expect(report.strokes.count == 1 && found.type == .serve && abs(found.contactTime - 0.8) < 0.05)
        #expect(found.metric(.tossTime) == nil && found.serve?.releaseTime == nil && found.moment(.release) == nil)
        let drop = try #require(found.metric(.tossDrop)).value
        #expect(abs(drop - truth.values[.tossDrop]!) < 0.12, "\(drop) instead of \(truth.values[.tossDrop]!)")
    }

    /// Saying what the video shows settles what the camera can get wrong.
    @Test func contentSetting() throws {
        let serves = try SyntheticAnalysisTests.analyze(.demoRally(view: .side)) { $0.content = .serves }.1
        #expect(!serves.strokes.isEmpty && serves.strokes.allSatisfy { $0.type == .serve })
        let rally = try SyntheticAnalysisTests.analyze(.servePractice(view: .side)) { $0.content = .rally }.1
        #expect(rally.serves.isEmpty)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] != nil))
    func debugServes() throws {
        let hand: Side = ProcessInfo.processInfo.environment["TENNIS_LEFTY"] != nil ? .left : .right
        for view in [CameraView.back, .sideBack, .side, .sideFront, .front] {
            let (player, report) = try SyntheticAnalysisTests.analyze(.servePractice(view: view, handedness: hand))
            print("\n=== \(view.rawValue): seen as \(report.cameraView.rawValue) (\(String(format: "%.2f", report.cameraViewConfidence))), \(report.handedness.rawValue)-handed, strokes \(report.strokes.map { "\($0.type.shortName)@\(String(format: "%.2f", $0.contactTime))" })")
            let keys: [MetricKey] = [.tossPeak, .tossDrop, .tossTime, .tossInFront, .tossSide, .tossHeight, .kneeFlexion, .shoulderTilt, .trophyElbow, .trophyElbowAngle, .legDrive, .driveTime, .jump,
                                     .ballContactHeight, .armExtension, .trunkTilt, .intoCourt, .serveFinishHeight, .ballSpeed]
            let truths = player.scenario.strokes.map { ServeTruth(player, $0) }
            let found = player.scenario.strokes.map { SyntheticAnalysisTests.match($0, in: report) }
            for k in keys {
                var line = k.rawValue.padding(toLength: 20, withPad: " ", startingAt: 0)
                for (t, f) in zip(truths, found) {
                    let m = f?.metric(k).map { String(format: "%.2f", $0.value) } ?? "–", r = t.values[k].map { String(format: "%.2f", $0) } ?? "?"
                    line += "\(m)/\(r)".padding(toLength: 15, withPad: " ", startingAt: 0)
                }
                print(line)
            }
            var line = "load, release, peak ".padding(toLength: 20, withPad: " ", startingAt: 0)
            for (t, f) in zip(truths, found) {
                line += [(f?.serve?.trophyTime, t.load), (f?.serve?.releaseTime, t.release), (f?.serve?.ballPeakTime, t.peakTime)].map { a, b in a.map { String(format: "%+.2f", $0 - b) } ?? "–" }.joined(separator: " ")
                    .padding(toLength: 19, withPad: " ", startingAt: 0)
            }
            print(line)
            print("drop before contact ".padding(toLength: 20, withPad: " ", startingAt: 0) + zip(player.scenario.strokes, found).map { s, f in (f?.serve?.dropTime.map { String(format: "%.2f", s.contactTime - $0) } ?? "–").padding(toLength: 15, withPad: " ", startingAt: 0) }.joined())
            print("score (quality)     " + zip(player.scenario.strokes, found).map { s, f in "\(f.map { String(format: "%.0f", $0.score) } ?? "–") (\(s.quality))".padding(toLength: 15, withPad: " ", startingAt: 0) }.joined())
            for f in found.compactMap({ $0 }) { print("   #\(f.id): " + f.tips.joined(separator: " | ")) }
        }
    }
}

extension ServeTests {
    /// Where serve speeds and the height from the toss come from, against the truth.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] != nil))
    func debugServeSpeed() throws {
        for view in [CameraView.side, .sideFront, .sideBack, .back] {
            let player = SyntheticPlayer(scenario: .servePractice(view: view)), sc = player.scenario, cam = player.camera
            let scan = SyntheticScan.make(player: player), ball = SyntheticBall(player: player)
            let diag = (sc.imageWidth * sc.imageWidth + sc.imageHeight * sc.imageHeight).squareRoot()
            let tracker = PlayerTracker(frameRate: sc.fps)
            for (f, c) in scan.people.enumerated() { tracker.add(frame: f, candidates: c) }
            let main = tracker.mainPlayer()
            var frames = scan.times.indices.map { main[$0] }
            LimbTracker.clean(&frames, times: scan.times, bodyHeight: BodyScale.estimate(frames, sampleRate: sc.fps))
            let kin = Kinematics(series: PoseSeries(frames: frames, times: scan.times, sampleRate: sc.fps))
            let tracks = BallTracker.track(candidates: scan.ballCandidates, times: scan.times, frameDiagonal: diag)
            let launches = BallContacts.launches(tracks: tracks, kin: kin, sideness: view == .back ? 0 : 0.8, picture: CGSize(width: sc.imageWidth, height: sc.imageHeight))
            print("\n=== \(view.rawValue)")
            for s in sc.strokes {
                let tc = s.contactTime, f = kin.series.frame(at: tc), root = player.pose(at: tc)[.root]
                let truePx = cam.focal * sc.heightMeters / cam.depth(root)
                let p0 = ball.position(at: tc + 0.001)!, p1 = ball.position(at: tc + 0.011)!
                let v = (p1 - p0) / 0.01
                let seen = scan.times.filter { t in t > tc && (ball.position(at: t).flatMap { cam.project($0) }.map { $0.x >= 0 && $0.y >= 0 && $0.x < sc.imageWidth && $0.y < sc.imageHeight } ?? false) }.prefix { $0 < tc + 0.5 }.count
                var line = String(format: "%.1f: height px %.1f (true %.1f, %+.1f%%), ball %+.2f m further than the body; true v across %.1f, down %.1f, away %.1f; frames in picture %d", tc, kin.heightPx[f], truePx,
                                  100 * (kin.heightPx[f] / truePx - 1), cam.depth(p0) - cam.depth(root), v.dot(cam.right), -v.dot(cam.up), v.dot(cam.forward), seen)
                if let l = launches.first(where: { abs($0.time - tc) < 0.1 }) {
                    let t = tracks[l.track]
                    line += String(format: "\n      launch at %+.3f, start %d of %d, first sighting %+.3f, across %.1f m/s", l.time - tc, l.start, t.count, t.times[l.start] - tc, l.speed * sc.heightMeters)
                    let samples = (l.start..<t.count).filter { t.times[$0] - l.time <= 0.35 && t.times[$0] >= l.time }.map { (time: t.times[$0] - l.time, point: t.points[$0]) }
                    for offset in [0.0, cam.depth(p0) - cam.depth(root)] {
                        let fit = BallFlightFitter.fit(samples: samples, start: l.position, distance: cam.focal * sc.heightMeters / kin.heightPx[f] + offset, focal: cam.focal,
                                                       center: Vec2(cam.cx, cam.cy), noise: max(1.2, 0.0009 * diag))
                        line += fit.map { String(format: "\n      fit with offset %+.2f: %.1f ± %.1f m/s  (across %.1f, down %.1f, away %.1f ± %.1f), %d samples", offset, $0.speed, $0.speedError, $0.velocity.x, $0.velocity.y, $0.velocity.z, $0.depthError, samples.count) } ?? "\n      no fit from \(samples.count) samples"
                    }
                    line += "\n      off the true path, px: " + samples.prefix(12).map { q in ball.position(at: q.time + l.time).flatMap { cam.project($0) }.map { String(format: "%.1f", $0.distance(to: q.point)) } ?? "?" }.joined(separator: " ")
                } else { line += "\n      no launch" }
                print(line)
            }
        }
    }
}
