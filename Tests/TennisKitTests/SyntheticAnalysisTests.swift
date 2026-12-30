import Testing
import Foundation
@testable import TennisKit

/// End-to-end checks of the analysis on the procedural player, from each camera position.
/// The synthetic player knows the ground truth (stroke times and types, trunk turn, hand speed,
/// distance run), so the analysis can be graded against it.
@Suite("Synthetic sessions")
struct SyntheticAnalysisTests {

    static func analyze(_ scenario: SyntheticScenario, configure: (inout AnalysisSettings) -> Void = { _ in })
        throws -> (SyntheticPlayer, AnalysisReport) {
        let player = SyntheticPlayer(scenario: scenario)
        var settings = AnalysisSettings()
        settings.playerHeightCm = scenario.heightMeters * 100
        settings.lensFieldOfViewDegrees = player.camera.fieldOfViewDegrees
        configure(&settings)
        let report = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player), settings: settings)
        return (player, report)
    }

    static func match(_ truth: SyntheticStroke, in report: AnalysisReport, tolerance: Double = 0.12) -> StrokeResult? {
        report.strokes.first { abs($0.contactTime - truth.contactTime) <= tolerance }
    }

    /// True 3D speed (m/s) of the hitting hand around contact.
    static func trueHandSpeed(_ player: SyntheticPlayer, at tc: Double) -> Double {
        let hand = Joint.wrist(player.scenario.handedness)
        var best = 0.0
        let dt = 1.0 / 480
        for t in stride(from: tc - 0.05, through: tc + 0.05, by: dt) {
            best = max(best, player.pose(at: t + dt)[hand].distance(to: player.pose(at: t)[hand]) / dt)
        }
        return best
    }

    @Test("Rally: strokes found and classified", arguments: [CameraView.back, .sideBack, .side])
    func rallyStrokes(view: CameraView) throws {
        let (player, report) = try Self.analyze(.demoRally(view: view))
        #expect(report.cameraView == view, "auto-detected view")
        #expect(report.handedness == .right)
        var found = 0, correct = 0
        for s in player.scenario.strokes {
            guard let r = Self.match(s, in: report) else { continue }
            found += 1
            if r.type == s.type { correct += 1 }
        }
        #expect(found == player.scenario.strokes.count)
        #expect(correct == found)
        #expect(report.strokes.count == player.scenario.strokes.count, "no extra detections")
    }

    @Test("Rally: trunk turn matches the truth", arguments: [CameraView.back, .side])
    func trunkTurn(view: CameraView) throws {
        let (player, report) = try Self.analyze(.demoRally(view: view))
        var off: [Double] = []
        for s in player.scenario.strokes where s.type.isGroundstroke {
            let r = try #require(Self.match(s, in: report))
            let truth = 35 + 55 * s.quality + (s.type == .backhand ? 10 : 0)
            // Square to the camera a turn often can't be told, and is then left out.
            guard let measured = r.metric(.shoulderTurn)?.value else { #expect(view == .side, "stroke at \(s.contactTime)"); continue }
            #expect(abs(measured - truth) < 20, "stroke at \(s.contactTime): \(measured)° vs \(truth)°")
            off.append(abs(measured - truth))
        }
        #expect(off.reduce(0, +) < 10 * Double(off.count), "\(off)")
    }

    @Test("Rally: hand speed within 30% of the 3D truth", arguments: [CameraView.back, .side])
    func handSpeed(view: CameraView) throws {
        let (player, report) = try Self.analyze(.demoRally(view: view))
        for s in player.scenario.strokes where s.type.isGroundstroke {
            let r = try #require(Self.match(s, in: report))
            let truth = Self.trueHandSpeed(player, at: s.contactTime)
            #expect(abs(r.peakHandSpeed - truth) / truth < 0.30, "stroke at \(s.contactTime): \(r.peakHandSpeed) vs \(truth) m/s")
        }
    }

    @Test("Rally: distance covered within 15%", arguments: [CameraView.back, .sideBack, .side])
    func movement(view: CameraView) throws {
        let (player, report) = try Self.analyze(.demoRally(view: view))
        var dist = 0.0
        var prev: Vec3? = nil
        for t in stride(from: 0.0, to: player.scenario.duration, by: 1.0 / 120) {
            let r = player.pose(at: t)[.root]
            let g = Vec3(r.x, 0, r.z)
            if let prev, g.distance(to: prev) * 120 > 0.35 { dist += g.distance(to: prev) }
            prev = g
        }
        #expect(abs(report.movement.distanceMeters - dist) / dist < 0.15)
    }

    @Test("Better technique scores higher", arguments: [CameraView.back, .side])
    func scoresFollowQuality(view: CameraView) throws {
        let (player, report) = try Self.analyze(.demoRally(view: view))
        let forehands = player.scenario.strokes.filter { $0.type == .forehand }.compactMap { s in Self.match(s, in: report).map { (s.quality, $0.score) } }
        let best = try #require(forehands.max { $0.0 < $1.0 }), worst = try #require(forehands.min { $0.0 < $1.0 })
        #expect(best.1 > worst.1 + 8)
    }

    @Test("Court calibration from behind: exact footwork and ball speed via the bounce")
    func courtCalibrated() throws {
        let player = SyntheticPlayer(scenario: .demoRally(view: .back))
        let preset = CourtCalibration.Preset.nearHalfSingles
        let taps = preset.courtPoints.compactMap { player.camera.project(Vec3($0.x, 0, $0.y)) }
        try #require(taps.count == 4)
        var settings = AnalysisSettings()
        settings.playerHeightCm = 180
        settings.court = CourtCalibration(preset: preset, imagePoints: taps)
        let report = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player), settings: settings)
        #expect(report.movement.method == "court")
        #expect(!report.movement.courtPositions.isEmpty)
        var dist = 0.0
        var prev: Vec3? = nil
        for t in stride(from: 0.0, to: player.scenario.duration, by: 1.0 / 120) {
            let r = player.pose(at: t)[.root]
            let g = Vec3(r.x, 0, r.z)
            if let prev, g.distance(to: prev) * 120 > 0.35 { dist += g.distance(to: prev) }
            prev = g
        }
        #expect(abs(report.movement.distanceMeters - dist) / dist < 0.10)
        var measured = 0
        for s in player.scenario.strokes where s.type.isGroundstroke {
            guard let v = Self.match(s, in: report)?.ballSpeed else { continue }
            measured += 1
            #expect(abs(v - s.ballSpeed) / s.ballSpeed < 0.2, "stroke at \(s.contactTime): \(v) vs \(s.ballSpeed) m/s")
        }
        #expect(measured >= 3)
    }

    @Test("Side view: ball speed close to the truth")
    func ballSpeedFromTheSide() throws {
        let (player, report) = try Self.analyze(.demoRally(view: .side))
        var measured = 0
        for s in player.scenario.strokes where s.type.isGroundstroke {
            guard let v = Self.match(s, in: report)?.ballSpeed else { continue }
            measured += 1
            #expect(abs(v - s.ballSpeed) / s.ballSpeed < 0.2, "stroke at \(s.contactTime): \(v) vs \(s.ballSpeed) m/s")
        }
        #expect(measured >= 3)
    }

    @Test("Net play from the side: volleys and the smash")
    func netPlay() throws {
        let (player, report) = try Self.analyze(.netDrill(view: .side))
        for s in player.scenario.strokes {
            let r = try #require(Self.match(s, in: report), "stroke at \(s.contactTime)")
            #expect(r.type == s.type, "stroke at \(s.contactTime): \(r.type) vs \(s.type)")
        }
    }

    @Test("Smash is not mistaken for a serve", arguments: [CameraView.back, .sideBack, .side])
    func overhead(view: CameraView) throws {
        let (player, report) = try Self.analyze(.netDrill(view: view))
        let smash = try #require(player.scenario.strokes.last)
        #expect(Self.match(smash, in: report)?.type == .overhead)
    }

    @Test("Same strokes at every frame rate", arguments: [CameraView.back, .side, .sideBack], [30.0, 120, 240])
    func frameRates(view: CameraView, fps: Double) throws {
        var scenario = SyntheticScenario.demoRally(view: view)
        scenario.fps = fps
        let player = SyntheticPlayer(scenario: scenario)
        let report = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player), settings: AnalysisSettings())
        #expect(report.strokes.map(\.type) == scenario.strokes.map(\.type))
        for (found, real) in zip(report.strokes, scenario.strokes) {
            #expect(abs(found.contactTime - real.contactTime) < 0.05, "\(found.type) at \(found.contactTime), really \(real.contactTime)")
        }
    }

    @Test("Left-hander", arguments: [CameraView.back, .side])
    func leftHanded(view: CameraView) throws {
        let (player, report) = try Self.analyze(.demoRally(view: view, handedness: .left))
        #expect(report.handedness == .left)
        let types = player.scenario.strokes.map { Self.match($0, in: report)?.type }
        #expect(types == player.scenario.strokes.map(\.type))
    }

    @Test("Survives left/right label flips from the pose detector")
    func labelGlitches() throws {
        var scenario = SyntheticScenario.demoRally(view: .back)
        scenario.swapGlitchRate = 0.04
        let (player, report) = try Self.analyze(scenario)
        #expect(report.handedness == .right)
        let correct = player.scenario.strokes.filter { Self.match($0, in: report)?.type == $0.type }.count
        #expect(correct >= 5)
    }

    @Test("Slow-motion clips are analysed in real time")
    func slowMotion() throws {
        let player = SyntheticPlayer(scenario: .demoRally(view: .side))
        var scan = SyntheticScan.make(player: player)
        scan.times = scan.times.map { $0 * 4 }          // e.g. 240 fps exported to play at 60 fps
        var settings = AnalysisSettings()
        settings.playerHeightCm = 180
        settings.slowMotionFactor = 4
        settings.lensFieldOfViewDegrees = player.camera.fieldOfViewDegrees
        let report = try AnalysisPipeline.analyze(scan: scan, settings: settings)
        #expect(report.strokes.count == 6)
        let first = try #require(report.strokes.first)
        #expect(abs(first.contactTime - 4 * 2.6) < 0.4, "times stay in the clip's own timeline")
        #expect(first.peakHandSpeed > 6 && first.peakHandSpeed < 14, "speeds use real time")
    }

    @Test("No player in the video")
    func noPlayer() {
        let scan = ScanResult(video: VideoInfo(fileName: "empty.mov", duration: 2, frameRate: 30, naturalWidth: 640, naturalHeight: 360,
                                               displayWidth: 640, displayHeight: 360, orientationRaw: 1),
                              slowMotionFactor: 1, times: (0..<60).map { Double($0) / 30 },
                              people: [[Skeleton]](repeating: [], count: 60), ballCandidates: [[BallCandidate]](repeating: [], count: 60), ballTracked: true)
        #expect(throws: TennisKitError.self) { try AnalysisPipeline.analyze(scan: scan, settings: AnalysisSettings()) }
    }

    @Test("Report survives a JSON round trip")
    func reportCoding() throws {
        let (_, report) = try Self.analyze(.demoRally(view: .back))
        let data = try ReportFormatter.jsonData(report)
        let back = try ReportFormatter.decodeReport(data)
        #expect(back.strokes.count == report.strokes.count)
        #expect(back.strokes.first?.type == report.strokes.first?.type)
        #expect(!ReportFormatter.csv(report).isEmpty)
        #expect(ReportFormatter.text(report).contains("Forehand"))
    }
}
