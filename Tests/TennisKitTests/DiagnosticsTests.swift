import Testing
import Foundation
@testable import TennisKit

/// Prints a per-stroke comparison between the synthetic ground truth and the analysis.
@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] == nil))
func diagnostics() throws {
    let which = ProcessInfo.processInfo.environment["TENNIS_SCENARIO"] ?? "rally"
    for view in [CameraView.back, .sideBack, .side] {
        let hand: Side = ProcessInfo.processInfo.environment["TENNIS_LEFTY"] != nil ? .left : .right
        let scenario: SyntheticScenario = which == "net" ? .netDrill(view: view, handedness: hand) : .demoRally(view: view, handedness: hand)
        let player = SyntheticPlayer(scenario: scenario)
        let scan = SyntheticScan.make(player: player)
        var settings = AnalysisSettings()
        settings.playerHeightCm = 180
        let report = try AnalysisPipeline.analyze(scan: scan, settings: settings)
        print("=== \(view) detected view \(report.cameraView) hand \(report.handedness) strokes \(report.strokes.count)")
        for s in player.scenario.strokes {
            let match = report.strokes.min { abs($0.contactTime - s.contactTime) < abs($1.contactTime - s.contactTime) }
            let m = match.map { abs($0.contactTime - s.contactTime) < 0.25 ? $0 : nil } ?? nil
            func f(_ k: MetricKey, _ fmt: String = "%.2f") -> NSString { (m?.metric(k).map { String(format: fmt, $0.value) } ?? "-") as NSString }
            print(String(format: "truth %-14@ t=%5.2f q=%.2f ballV=%4.1f  -> ", s.type.rawValue as NSString, s.contactTime, s.quality, s.ballSpeed)
                  + (m.map { String(format: "%-14@ t=%5.2f conf=%.2f score=%3.0f hand=%.1f ball=%@ turn=%@ inFront=%@ ext=%@ size=%@",
                                    $0.type.rawValue as NSString, $0.contactTime, $0.typeConfidence, $0.score, $0.peakHandSpeed,
                                    ($0.ballSpeed.map { String(format: "%.1f", $0) } ?? "-") as NSString,
                                    f(.shoulderTurn, "%.0f"), f(.contactInFront), f(.armExtension), f(.backswingSize)) } ?? "MISSED"))
        }
        let extra = report.strokes.filter { r in !player.scenario.strokes.contains { abs($0.contactTime - r.contactTime) < 0.25 } }
        for e in extra { print(String(format: "  EXTRA %@ at %.2f", e.type.rawValue as NSString, e.contactTime)) }
    }
}

@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] == nil))
func metricDump() throws {
    let views: [CameraView] = [.back, .sideBack, .side]
    let net = ProcessInfo.processInfo.environment["TENNIS_SCENARIO"] == "net"
    for view in views {
        let player = SyntheticPlayer(scenario: net ? .netDrill(view: view) : .demoRally(view: view))
        var settings = AnalysisSettings(); settings.playerHeightCm = 180
        let report = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player), settings: settings)
        print("=== \(view)")
        let keys = Array(Set(report.strokes.flatMap { $0.metrics.map(\.key) })).sorted { $0.rawValue < $1.rawValue }
        print("metric".padding(toLength: 22, withPad: " ", startingAt: 0) + report.strokes.map { String(format: "%@%.1f", $0.type.shortName as NSString, $0.contactTime).padding(toLength: 14, withPad: " ", startingAt: 0) }.joined())
        for k in keys {
            var line = k.rawValue.padding(toLength: 22, withPad: " ", startingAt: 0)
            for s in report.strokes {
                if let m = s.metric(k) {
                    line += String(format: "%6.2f/%@", m.value, (m.score.map { String(format: "%3.0f", $0) } ?? "  -") as NSString).padding(toLength: 14, withPad: " ", startingAt: 0)
                } else { line += "-".padding(toLength: 14, withPad: " ", startingAt: 0) }
            }
            print(line)
        }
        print("score".padding(toLength: 22, withPad: " ", startingAt: 0) + report.strokes.map { String(format: "%.0f", $0.score).padding(toLength: 14, withPad: " ", startingAt: 0) }.joined())
    }
}

@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] == nil))
func movementDump() throws {
    for view in [CameraView.back, .sideBack, .side] {
        let player = SyntheticPlayer(scenario: .demoRally(view: view))
        // Ground truth: distance and top speed of the root on the ground plane.
        var dist = 0.0, top = 0.0
        var prev: Vec3? = nil
        let dt = 1.0 / 120
        var speeds: [Double] = []
        for t in stride(from: 0.0, to: player.scenario.duration, by: dt) {
            let r = player.pose(at: t)[.root]
            let g = Vec3(r.x, 0, r.z)
            if let prev { let v = g.distance(to: prev) / dt; speeds.append(v); if v > 0.35 { dist += g.distance(to: prev) } }
            prev = g
        }
        top = Stats.percentile(speeds, 99) ?? 0
        var settings = AnalysisSettings(); settings.playerHeightCm = 180
        settings.lensFieldOfViewDegrees = player.camera.fieldOfViewDegrees
        let report = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player), settings: settings)
        let m = report.movement
        print(String(format: "%@: truth dist %.1f m top %.1f m/s | measured dist %.1f top %.1f avg %.1f method %@ split %@",
                     view.rawValue as NSString, dist, top, m.distanceMeters, m.maxSpeed, m.averageMovingSpeed,
                     m.method as NSString, (m.splitStepRate.map { String(format: "%.0f%%", $0 * 100) } ?? "-") as NSString))
    }
}
