import Foundation
import Testing
@testable import TennisKit

/// Clips with a single stroke, cut close around it, as people often film or trim them.
@Suite("Short clips") struct ShortClipTests {
    struct Picture: CustomTestStringConvertible, Sendable {
        var width: Double, height: Double, fill: Double
        var testDescription: String { "\(Int(width))×\(Int(height))" }
        static let all = [Picture(width: 1280, height: 720, fill: 0.42), Picture(width: 720, height: 1280, fill: 0.26)]
    }

    /// The stroke is found once, named correctly, at the right moment and seen from the right side, also
    /// when the clip begins barely a second before contact and is held upright.
    @Test(arguments: [CameraView.back, .sideBack, .side], Picture.all)
    func singleStroke(view: CameraView, picture: Picture) throws {
        for (type, speed) in [(StrokeType.forehand, 26.0), (.backhand, 24), (.serve, 40)] {
            for (before, after) in [(2.6, 1.5), (1.5, 0.8), (1.2, 0.6)] {
                var s = SyntheticScenario(strokes: [SyntheticStroke(type: type, contactTime: before, quality: 0.8, ballSpeed: speed)],
                                          duration: before + after, fps: 60, view: view)
                s.imageWidth = picture.width; s.imageHeight = picture.height; s.playerFill = picture.fill
                let (_, r) = try SyntheticAnalysisTests.analyze(s)
                let what: Comment = "\(type.rawValue), \(before) s before and \(after) s after contact"
                #expect(r.strokes.map(\.type) == [type], what)
                #expect(r.cameraView == view, what)
                if let stroke = r.strokes.first {
                    #expect(abs(stroke.contactTime - before) < 0.05, what)
                    if let v = stroke.ballSpeed { #expect(abs(v - speed) < 0.15 * speed, what) }
                }
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] != nil))
    func debugShortClips() throws {
        for view in [CameraView.back, .sideBack, .side] {
            for (type, speed) in [(StrokeType.forehand, 26.0), (.backhand, 24), (.serve, 40)] {
                for (before, after) in [(2.6, 1.5), (1.5, 0.8), (1.2, 0.6), (0.9, 0.4)] {
                    for (w, h, fill) in [(1280.0, 720.0, 0.42), (720.0, 1280.0, 0.26)] {
                        var s = SyntheticScenario(strokes: [SyntheticStroke(type: type, contactTime: before, quality: 0.8, ballSpeed: speed)],
                                                  duration: before + after, fps: 60, view: view)
                        s.imageWidth = w; s.imageHeight = h; s.playerFill = fill
                        let (_, r) = try SyntheticAnalysisTests.analyze(s)
                        let found = r.strokes.map { "\($0.type.rawValue)@\(String(format: "%.2f", $0.contactTime - before)) score \(Int($0.score)) ball \($0.ballSpeed.map { String(format: "%.0f/%.0f", $0 * 3.6, speed * 3.6) } ?? "-")" }.joined(separator: ", ")
                        print("\(view.rawValue) \(type.rawValue) \(before)s before, \(after)s after, \(Int(w))x\(Int(h)): view \(r.cameraView.rawValue) | \(found.isEmpty ? "NOTHING" : found)")
                    }
                }
            }
        }
    }
}

extension ShortClipTests {
    /// Shows, step by step, what happens to the hand-speed peaks of clips in which nothing was found.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] != nil))
    func debugShortClipSteps() throws {
        for (view, type, before, after, w, h) in [(CameraView.side, StrokeType.forehand, 2.6, 1.5, 720.0, 1280.0), (.side, .serve, 2.6, 1.5, 720, 1280), (.side, .forehand, 0.9, 0.4, 720, 1280),
                                                  (.sideBack, .forehand, 0.9, 0.4, 720, 1280), (.back, .serve, 0.9, 0.4, 1280, 720)] {
            var s = SyntheticScenario(strokes: [SyntheticStroke(type: type, contactTime: before, quality: 0.8, ballSpeed: type == .serve ? 40 : 26)], duration: before + after, fps: 60, view: view)
            s.imageWidth = w; s.imageHeight = h; if h > w { s.playerFill = 0.26 }
            let player = SyntheticPlayer(scenario: s), scan = SyntheticScan.make(player: player)
            let tracker = PlayerTracker(frameRate: 60)
            for (f, c) in scan.people.enumerated() { tracker.add(frame: f, candidates: c) }
            let main = tracker.mainPlayer()
            var frames = scan.times.indices.map { main[$0] }
            let truth = scan.times.indices.map { player.observedSkeleton(at: scan.times[$0], frameIndex: $0) }
            let right = zip(frames, truth).filter { a, b in a?.rootPoint.flatMap { p in b?.rootPoint.map { $0.distance(to: p) < 20 } } ?? false }.count
            print("\n\(view.rawValue) \(type.rawValue) \(before)/\(after) \(Int(w))x\(Int(h)): frames of the real player \(right)/\(frames.count), seen \(frames.compactMap { $0 }.count)")
            LimbTracker.clean(&frames, times: scan.times, bodyHeight: BodyScale.estimate(frames, sampleRate: 60))
            let kin = Kinematics(series: PoseSeries(frames: frames, times: scan.times, sampleRate: 60))
            let diag = (w * w + h * h).squareRoot()
            let tracks = BallTracker.track(candidates: scan.ballCandidates, times: scan.times, frameDiagonal: diag)
            let ball = BallTracker.positions(tracks: tracks, frameCount: scan.times.count)
            let guess = ViewClassifier.classify(kin: kin)
            let launches = BallContacts.merge(BallContacts.launches(tracks: tracks, kin: kin, sideness: 0, picture: CGSize(width: w, height: h)),
                                              BallContacts.launches(tracks: tracks, kin: kin, sideness: 1, picture: CGSize(width: w, height: h)))
            print("  view \(guess.view.rawValue) \(guess.confidence) q \(guess.shoulderRatio), height \(Stats.median(kin.heightPx.filter(\.isFinite)) ?? 0) px, launches \(launches.map { String(format: "%.2f (%.0f m/s across, height %.2f)", $0.time, $0.speed * 1.8, $0.height) }), ball tracks \(tracks.map { String(format: "%.2f–%.2f (%d)", $0.times.first!, $0.times.last!, $0.count) })")
            let sl = kin.wristSpeed(.left), sr = kin.wristSpeed(.right)
            let all = zip(sl, sr).map { a, b in a.isFinite ? (b.isFinite ? max(a, b) : a) : b }
            let peaks = Signal.findPeaks(all, minHeight: StrokeDetector.minimumPeakSpeed, minDistance: 36)
            for p in peaks {
                print("  peak at \(String(format: "%.2f", scan.times[p])): speed \(String(format: "%.1f", all[p])), prominence \(String(format: "%.2f", Signal.prominence(all, peak: p, window: 60) / all[p])), body \(String(format: "%.2f", kin.rootSpeed.at(p))), ball contradicts \(StrokeDetector.ballContradicts(p, speed: all[p], kin: kin, ball: ball, ballSeen: 1, sideness: 0))")
            }
            print("  fastest hand around contact: \(String(format: "%.1f", all[max(0, Int(before * 60) - 10)...min(all.count - 1, Int(before * 60) + 10)].filter(\.isFinite).max() ?? .nan))")
        }
    }
}
