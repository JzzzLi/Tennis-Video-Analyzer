import Testing
import Foundation
@testable import TennisKit

@Suite("Signal processing")
struct SignalTests {
    @Test func lowPassKeepsSlowAndRemovesFastComponents() {
        let fs = 60.0
        let t = (0..<600).map { Double($0) / fs }
        let slow = t.map { sin(2 * .pi * 1.0 * $0) }
        let fast = t.map { 0.5 * sin(2 * .pi * 20.0 * $0) }
        let y = Signal.lowPass(zip(slow, fast).map(+), cutoff: 4, sampleRate: fs)
        // Zero-lag: the filtered signal matches the slow component (ignore the edges).
        let err = (60..<540).map { abs(y[$0] - slow[$0]) }.max()!
        #expect(err < 0.05)
    }

    @Test func lowPassHandlesGaps() {
        var x = (0..<200).map { Double($0) * 0.1 }
        for i in 90..<110 { x[i] = .nan }
        let y = Signal.lowPass(x, cutoff: 5, sampleRate: 60)
        #expect(y[95].isNaN)
        #expect(abs(y[50] - 5.0) < 0.05)
        #expect(abs(y[150] - 15.0) < 0.05)
    }

    @Test func fillGapsInterpolatesOnlyShortGaps() {
        var x = (0..<30).map(Double.init)
        x[5] = .nan; x[6] = .nan
        for i in 15..<25 { x[i] = .nan }
        let y = Signal.fillGaps(x, maxGap: 3)
        #expect(abs(y[5] - 5) < 1e-9 && abs(y[6] - 6) < 1e-9)
        #expect(y[20].isNaN)
    }

    @Test func derivativeOfQuadratic() {
        let t = (0..<100).map { Double($0) / 50 }
        let x = t.map { 3 * $0 * $0 }
        let v = Signal.derivative(x, times: t)
        #expect(abs(v[50] - 6 * t[50]) < 1e-6)
    }

    @Test func findPeaksRespectsDistanceAndHeight() {
        var x = [Double](repeating: 0, count: 100)
        x[10] = 5; x[12] = 4; x[50] = 3; x[80] = 0.5
        let p = Signal.findPeaks(x, minHeight: 1, minDistance: 5)
        #expect(p == [10, 50])
        #expect(Signal.prominence(x, peak: 50, window: 20) == 3)
    }

    @Test func downsampleKeepsMaxima() {
        let t = (0..<1000).map(Double.init)
        var v = [Double](repeating: 0, count: 1000)
        v[437] = 9
        let d = Signal.downsample(times: t, values: v, maxPoints: 50)
        #expect(d.count <= 51)
        #expect(d.contains { $0.v == 9 })
    }
}

@Suite("Geometry and statistics")
struct GeometryTests {
    @Test func homographyRoundTrip() throws {
        // Court corners seen by a tilted camera.
        let court = [Vec2(-4.115, 0), Vec2(4.115, 0), Vec2(4.115, 11.885), Vec2(-4.115, 11.885), Vec2(0, 6.4)]
        let truth = Homography([120, -15, 640, 4, -30, 650, 0.0, -0.028, 1])
        let image = court.compactMap { truth.apply($0) }
        let fit = try #require(Homography.fit(from: image, to: court))
        for (i, c) in zip(image, court) {
            let back = try #require(fit.apply(i))
            #expect(back.distance(to: c) < 1e-6)
        }
        let inv = try #require(fit.inverse)
        let p = try #require(inv.apply(Vec2(1, 2)))
        #expect(p.distance(to: truth.apply(Vec2(1, 2))!) < 1e-6)
    }

    @Test func statistics() {
        #expect(Stats.median([5, 1, 3]) == 3)
        #expect(Stats.percentile([0, 10], 50) == 5)
        #expect(abs((Stats.standardDeviation([2, 4, 4, 4, 5, 5, 7, 9]) ?? 0) - 2.138) < 0.01)
        let fit = Stats.linearFit(x: [0, 1, 2], y: [1, 3, 5])
        #expect(abs((fit?.slope ?? 0) - 2) < 1e-12)
    }

    @Test func angles() {
        #expect(abs((Angle.interior(Vec2(1, 0), Vec2(0, 0), Vec2(0, 1)) ?? 0) - 90) < 1e-9)
        // Image coordinates (y down): straight up is 0°.
        #expect(abs(Angle.fromVertical(Vec2(0, -1))) < 1e-9)
    }

    @Test func monotoneKeyframesDoNotOvershoot() {
        var track = ScalarTrack()
        track.add(0, 0); track.add(1, 10); track.add(2, 10); track.add(3, 0)
        track.finalize()
        let values = stride(from: 0.0, through: 3.0, by: 0.01).map { track.value($0) }
        #expect(values.max()! <= 10 + 1e-9)
        #expect(values.min()! >= -1e-9)
    }
}

@Suite("Ball detection and tracking")
struct BallTests {
    /// A grey, slightly noisy court with a yellow ball (radius 3 px) at `ball`.
    func frame(ball: Vec2?, seed: UInt64) -> FramePlanes {
        let w = 320, h = 180
        var rng = SeededRandom(seed: seed)
        var luma = [UInt8](repeating: 0, count: w * h), yellow = luma
        for i in 0..<(w * h) { luma[i] = UInt8(100 + Int(rng.gaussian() * 2).clamped(to: -6...6)) }
        if let ball {
            for y in max(0, Int(ball.y) - 4)...min(h - 1, Int(ball.y) + 4) {
                for x in max(0, Int(ball.x) - 4)...min(w - 1, Int(ball.x) + 4) where Vec2(Double(x), Double(y)).distance(to: ball) <= 3 {
                    luma[y * w + x] = 200
                    yellow[y * w + x] = UInt8(FramePlanes.yellowness(r: 220, g: 235, b: 60))
                }
            }
        }
        return FramePlanes(width: w, height: h, scale: 1, luma: luma, yellow: yellow)
    }

    @Test func yellownessGate() {
        #expect(FramePlanes.yellowness(r: 220, g: 235, b: 60) > 100)     // optic yellow
        #expect(FramePlanes.yellowness(r: 250, g: 250, b: 250) == 0)      // white line
        #expect(FramePlanes.yellowness(r: 230, g: 120, b: 40) == 0)       // orange clay / skin
    }

    @Test func detectsAndTracksAMovingBall() throws {
        let fs = 60.0
        let n = 40
        let path = (0..<n).map { i -> Vec2 in
            let t = Double(i) / fs
            return Vec2(30 + 300 * t, 40 + 60 * t + 0.5 * 400 * t * t)   // px, px/s, px/s²
        }
        let frames = (0..<n).map { frame(ball: path[$0].y < 175 ? path[$0] : nil, seed: UInt64($0)) }
        let detector = BallDetector()
        var candidates = [[BallCandidate]](repeating: [], count: n)
        for i in 1..<(n - 1) { candidates[i] = detector.detect(prev: frames[i - 1], cur: frames[i], next: frames[i + 1]) }
        let found = (1..<(n - 1)).filter { i in candidates[i].contains { $0.position.distance(to: path[i]) < 3 } }.count
        #expect(found >= n - 6)

        let times = (0..<n).map { Double($0) / fs }
        let tracks = BallTracker.track(candidates: candidates, times: times, frameDiagonal: 367)
        let track = try #require(tracks.max { $0.points.count < $1.points.count })
        #expect(track.points.count >= n - 8)
        let out = try #require(BallTracker.outgoingVelocity(tracks: tracks, contactTime: times[2], hand: path[2], maxDistance: 30))
        #expect(abs(out.velocity.x - 300) < 30)
    }

    @Test func ignoresStaticYellowObjects() {
        // A yellow sign that never moves is not a ball.
        let a = frame(ball: Vec2(100, 100), seed: 1), b = frame(ball: Vec2(100, 100), seed: 2), c = frame(ball: Vec2(100, 100), seed: 3)
        #expect(BallDetector().detect(prev: a, cur: b, next: c).isEmpty)
    }
}

@Suite("Units and corrections")
struct UnitTests {
    @Test("Heights as people write them", arguments: [
        ("182", 182.0), ("182 cm", 182), ("1.82", 182), ("1,82 m", 182), ("5'11", 180.34), ("5′ 11″", 180.34), ("6'", 182.88), ("5 ft 11 in", 180.34),
    ])
    func heights(text: String, cm: Double) throws {
        #expect(abs(try #require(BodyHeight.centimeters(from: text)) - cm) < 0.01)
    }

    @Test("Nonsense heights are refused", arguments: ["", "abc", "18", "999", "5'14", "1 8 2", "-"])
    func badHeights(text: String) { #expect(BodyHeight.centimeters(from: text) == nil) }

    @Test("Speed units") func speeds() {
        #expect(SpeedUnit.kmh.format(10) == "36 km/h")
        #expect(SpeedUnit.mph.format(10) == "22 mph")
        #expect(SpeedUnit.mps.format(10) == "10.0 m/s")
        #expect(SpeedUnit.kmh.format(nil) == "–")
        #expect(SpeedUnit.usual(for: Locale(identifier: "en_US")) == .mph)
        #expect(SpeedUnit.usual(for: Locale(identifier: "de_DE")) == .kmh)
    }

    @Test("A corrected stroke type sticks, also after a new scan at another frame rate")
    func corrections() throws {
        func scan(fps: Double) -> (ScanResult, SyntheticPlayer) {
            var scenario = SyntheticScenario.demoRally(view: .side)
            scenario.fps = fps
            let player = SyntheticPlayer(scenario: scenario)
            return (SyntheticScan.make(player: player), player)
        }
        var settings = AnalysisSettings()
        let first = try AnalysisPipeline.analyze(scan: scan(fps: 60).0, settings: settings)
        let stroke = try #require(first.strokes.first { $0.type == .forehand })
        let serve = try #require(first.strokes.first { $0.type == .serve })
        settings.correctType(at: try #require(stroke.detectedTime), to: .forehandVolley)
        settings.correctType(at: try #require(serve.detectedTime), to: .overhead)
        for fps in [60.0, 120.0] {
            let again = try AnalysisPipeline.analyze(scan: scan(fps: fps).0, settings: settings)
            #expect(again.strokes.count == first.strokes.count)
            let edited = again.strokes.filter(\.typeEditedByUser)
            #expect(edited.map(\.type) == [.forehandVolley, .overhead])
            #expect(edited.first.map { abs($0.contactTime - stroke.contactTime) < 0.1 } == true)
        }
        settings.correctType(at: try #require(stroke.detectedTime) + 0.02, to: .backhand)
        #expect(settings.strokeTypeOverrides.count == 2, "a second correction replaces the first")
    }
}
