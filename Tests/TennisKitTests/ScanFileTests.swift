import Foundation
import Testing
@testable import TennisKit

/// Re-analyses detections saved by the app and prints the outcome. Only runs when asked:
///   TENNIS_SCAN=<path to scan.json> ./scripts/test.sh --filter scanFile
@Test(.enabled(if: ProcessInfo.processInfo.environment["TENNIS_SCAN"] != nil))
func scanFile() throws {
    let env = ProcessInfo.processInfo.environment
    let scan = try JSONDecoder().decode(ScanResult.self, from: Data(contentsOf: URL(fileURLWithPath: env["TENNIS_SCAN"]!)))
    var settings = AnalysisSettings()
    if let h = env["TENNIS_HAND"] { settings.handedness = h == "left" ? .left : .right }
    if let v = env["TENNIS_VIEW"], let view = CameraView(rawValue: v) { settings.cameraView = view }

    // Impossible hand jumps in the raw detections and after cleaning.
    let tracker = PlayerTracker(frameRate: 60)
    for (f, c) in scan.people.enumerated() { tracker.add(frame: f, candidates: c) }
    let main = tracker.mainPlayer()
    let raw = (0..<scan.times.count).map { main[$0] }
    var clean = raw
    let scale = BodyScale.estimate(raw, sampleRate: 60)
    LeftRightRepair.repair(&clean)
    let summary = LimbTracker.clean(&clean, times: scan.times, bodyHeight: scale)
    func jumps(_ frames: [Skeleton?]) -> String {
        [Joint.leftWrist, .rightWrist, .leftElbow, .rightElbow, .leftAnkle, .rightAnkle].map { j in
            var n = 0
            for i in 1..<frames.count {
                guard let a = frames[i]?[j], let b = frames[i - 1]?[j], scale[i].isFinite else { continue }
                if a.distance(to: b) / scale[i] / max(1.0 / 240, scan.times[i] - scan.times[i - 1]) > 14 { n += 1 }
            }
            return "\(j)=\(n)"
        }.joined(separator: " ")
    }
    print("frames with player: \(raw.compactMap { $0 }.count)/\(raw.count)")
    print("impossible jumps raw:     \(jumps(raw))")
    print("impossible jumps cleaned: \(jumps(clean))   (swapped \(summary.swapped), rejected \(summary.rejected))")

    let kin = Kinematics(series: PoseSeries(frames: clean, times: scan.times, sampleRate: 60))
    let diag = (scan.video.displayWidth * scan.video.displayWidth + scan.video.displayHeight * scan.video.displayHeight).squareRoot()
    let tracks = BallTracker.track(candidates: scan.ballCandidates, times: scan.times, frameDiagonal: diag)
    for l in BallContacts.launches(tracks: tracks, kin: kin, sideness: 0.8, picture: scan.video.displaySize) {
        let toss = BallContacts.toss(before: l.time, tracks: tracks, kin: kin)
        print("ball launch t=\(String(format: "%.3f", l.time)) speed \(String(format: "%.1f", l.speed)) H/s height \(String(format: "%.2f", l.height)) H incoming \(l.hasIncoming) at (\(Int(l.position.x)),\(Int(l.position.y))) toss \(toss.map { "\($0.hand) released \(String(format: "%.2f", $0.releaseTime)) peak \(String(format: "%.2f", $0.peakHeight))" } ?? "none")")
    }

    let r = try AnalysisPipeline.analyze(scan: scan, settings: settings)
    print("view \(r.cameraView.rawValue) (\(String(format: "%.2f", r.cameraViewConfidence))) hand \(r.handedness.rawValue) detected=\(r.handednessDetected) score \(Int(r.summary.overallScore)) max hand \(String(format: "%.1f", r.summary.maxHandSpeed)) m/s")
    for s in r.strokes {
        print("  \(s.type.rawValue) conf \(String(format: "%.2f", s.typeConfidence)) contact \(String(format: "%.2f", s.contactTime)) hand \(String(format: "%.1f", s.peakHandSpeed)) ball \(s.ballSpeed.map { String(format: "%.1f", $0) } ?? "-") score \(Int(s.score))")
    }
    print("events: " + r.ballEvents.map { "\($0.kind.rawValue)@\(String(format: "%.2f", $0.time))" }.joined(separator: " "))
}
