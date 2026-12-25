import Foundation
import Testing
@testable import TennisKit

/// Failure modes seen on real footage of small players, reproduced on synthetic sessions.
@Suite("Robustness on imperfect detections")
struct RobustnessTests {

    /// Corrupts arm detections the way a pose model does on a small, blurred player.
    static func corrupt(_ people: inout [[Skeleton]], seed: UInt64) -> Set<Int> {
        var rng = SeededRandom(seed: seed)
        var touched = Set<Int>()
        var f = 5
        while f < people.count - 12 {
            let length = Int.random(in: 1...9, using: &rng), kind = Int.random(in: 0..<4, using: &rng)
            for i in f..<(f + length) where !people[i].isEmpty {
                var s = people[i][0]
                let h = s.boundingBox.map { Double($0.height) } ?? 100
                let l = s.points[Joint.leftWrist.rawValue], r = s.points[Joint.rightWrist.rawValue]
                switch kind {
                case 0:     // both labels on the right hand
                    s.set(.leftWrist, r + Vec2(0.01 * h, -0.01 * h), confidence: 0.5)
                case 1:     // both labels on the left hand
                    s.set(.rightWrist, l + Vec2(-0.01 * h, 0.01 * h), confidence: 0.5)
                case 2:     // arms swapped
                    s.swapLeftRight([.leftElbow, .rightElbow, .leftWrist, .rightWrist])
                default:    // hand placed somewhere else (only for a moment)
                    if i < f + 2 { s.set(.rightWrist, r + Vec2(0.45 * h, 0.3 * h), confidence: 0.4) }
                }
                people[i][0] = s
                touched.insert(i)
            }
            f += length + Int.random(in: 4...20, using: &rng)
        }
        return touched
    }

    @Test("Hands never teleport", arguments: [CameraView.back, .side, .sideBack])
    func limbTracker(view: CameraView) {
        let player = SyntheticPlayer(scenario: .demoRally(view: view))
        var scan = SyntheticScan.make(player: player)
        let truth = scan.people.map(\.first)
        let touched = Self.corrupt(&scan.people, seed: 7)
        var frames = scan.people.map(\.first)
        let scale = BodyScale.estimate(frames, sampleRate: player.scenario.fps)
        LimbTracker.clean(&frames, times: scan.times, bodyHeight: scale)

        func jumps(_ s: [Skeleton?]) -> Int {
            var n = 0
            for j in [Joint.leftWrist, .rightWrist] {
                for i in 1..<s.count {
                    guard let a = s[i]?[j], let b = s[i - 1]?[j], scale[i].isFinite else { continue }
                    if a.distance(to: b) / scale[i] / (scan.times[i] - scan.times[i - 1]) > 14 { n += 1 }
                }
            }
            return n
        }
        #expect(jumps(scan.people.map(\.first)) > 50)
        #expect(jumps(frames) == 0)

        // Whatever is kept must be the right hand in the right place.
        var kept = 0, wrong = 0
        for i in frames.indices {
            for j in [Joint.leftWrist, .rightWrist] {
                guard let a = frames[i]?[j], let b = truth[i]?[j], scale[i].isFinite else { continue }
                kept += 1
                if a.distance(to: b) / scale[i] > 0.12 { wrong += 1 }
            }
        }
        #expect(touched.count > 200)
        #expect(Double(wrong) / Double(kept) < 0.03, "\(wrong) of \(kept) wrist positions wrong")
        #expect(Double(kept) / Double(2 * frames.count) > 0.75)
    }

    @Test("Strokes survive corrupted hands", arguments: [CameraView.back, .side, .sideBack])
    func strokesSurvive(view: CameraView) throws {
        let player = SyntheticPlayer(scenario: .demoRally(view: view))
        var scan = SyntheticScan.make(player: player)
        _ = Self.corrupt(&scan.people, seed: 11)
        var settings = AnalysisSettings()
        settings.playerHeightCm = 180
        let report = try AnalysisPipeline.analyze(scan: scan, settings: settings)
        let correct = player.scenario.strokes.filter { s in
            report.strokes.contains { abs($0.contactTime - s.contactTime) < 0.15 && $0.type == s.type }
        }.count
        #expect(correct >= 5)
        #expect(report.strokes.count <= player.scenario.strokes.count + 1)
        #expect(report.handedness == .right)
        #expect(report.summary.maxHandSpeed < 20, "\(report.summary.maxHandSpeed) m/s is not humanly possible here")
    }

    @Test("Ball flight gives the exact contact, and the toss marks a serve")
    func ballContacts() throws {
        let player = SyntheticPlayer(scenario: .demoRally(view: .side))
        let scan = SyntheticScan.make(player: player)
        let kin = Kinematics(series: PoseSeries(frames: scan.people.map(\.first), times: scan.times, sampleRate: player.scenario.fps))
        let diagonal = (scan.video.displayWidth * scan.video.displayWidth + scan.video.displayHeight * scan.video.displayHeight).squareRoot()
        let tracks = BallTracker.track(candidates: scan.ballCandidates, times: scan.times, frameDiagonal: diagonal)
        let launches = BallContacts.launches(tracks: tracks, kin: kin, sideness: 1, picture: scan.video.displaySize)
        #expect(launches.count >= 4)
        for l in launches {
            let nearest = try #require(player.scenario.strokes.min { abs($0.contactTime - l.time) < abs($1.contactTime - l.time) })
            #expect(abs(nearest.contactTime - l.time) < 0.04, "launch at \(l.time) but contact at \(nearest.contactTime)")
        }
        let serve = try #require(player.scenario.strokes.first { $0.type == .serve })
        let toss = try #require(BallContacts.toss(before: serve.contactTime, tracks: tracks, kin: kin))
        #expect(toss.hand == .left)
        #expect(toss.peakHeight > 1.2)
        for s in player.scenario.strokes where s.type.isGroundstroke {
            #expect(BallContacts.toss(before: s.contactTime, tracks: tracks, kin: kin) == nil)
        }
    }

    @Test("Bounces are found where the ball lands, and nowhere else", arguments: [CameraView.back, .sideBack], [60.0, 120])
    func bounces(view: CameraView, fps: Double) {
        var scenario = SyntheticScenario.demoRally(view: view)
        scenario.fps = fps
        let player = SyntheticPlayer(scenario: scenario)
        let scan = SyntheticScan.make(player: player)
        let diagonal = (scan.video.displayWidth * scan.video.displayWidth + scan.video.displayHeight * scan.video.displayHeight).squareRoot()
        let tracks = BallTracker.track(candidates: scan.ballCandidates, times: scan.times, frameDiagonal: diagonal)
        let found = tracks.flatMap { t in BallTracker.bounces(in: t, frameDiagonal: diagonal).map { t.times[$0.index] } }
        // Bounces inside the picture, with the ball in view for a moment before and after.
        let ball = SyntheticBall(player: player)
        func visible(_ t: Double) -> Bool {
            guard let p = ball.position(at: t), let q = player.camera.project(p) else { return false }
            return q.x > 0 && q.y > 0 && q.x < scan.video.displayWidth && q.y < scan.video.displayHeight
        }
        let real = ball.bounceTimes.filter { visible($0 - 0.12) && visible($0) && visible($0 + 0.12) }
        #expect(real.count >= 2)
        let missed = real.filter { t in !found.contains { abs($0 - t) < 0.05 } }
        let wrong = found.filter { t in !ball.bounceTimes.contains { abs($0 - t) < 0.05 } }
        #expect(Double(missed.count) <= 0.25 * Double(real.count), "missed \(missed)")
        #expect(wrong.count <= 1, "not bounces: \(wrong)")
    }

    @Test("Serve recognised from the ball when the racket arm can't be tracked")
    func serveWithoutArm() throws {
        let player = SyntheticPlayer(scenario: .demoRally(view: .side))
        var scan = SyntheticScan.make(player: player)
        let serve = try #require(player.scenario.strokes.first { $0.type == .serve })
        // Motion blur: the racket arm is missing for the whole swing.
        for i in scan.times.indices where abs(scan.times[i] - serve.contactTime) < 0.45 && !scan.people[i].isEmpty {
            scan.people[i][0].remove(.rightWrist); scan.people[i][0].remove(.rightElbow)
        }
        let report = try AnalysisPipeline.analyze(scan: scan, settings: AnalysisSettings())
        let found = try #require(report.strokes.min { abs($0.contactTime - serve.contactTime) < abs($1.contactTime - serve.contactTime) })
        #expect(abs(found.contactTime - serve.contactTime) < 0.06)
        #expect(found.type == .serve)
        #expect(report.handedness == .right)
    }
}
