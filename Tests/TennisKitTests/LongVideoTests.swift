import Foundation
import Testing
@testable import TennisKit

/// Practice videos can be long: eight times the play may take about eight times as long to evaluate, not 64 times.
@Suite struct LongVideoTests {
    static func scan(minutes: Int) -> ScanResult {
        let strokes = (0..<12).map { i in SyntheticStroke(type: [.forehand, .backhand, .forehand, .serve][i % 4], contactTime: 3 + Double(i) * 4.8, quality: 0.6, ballSpeed: 26) }
        let minute = SyntheticScan.make(player: SyntheticPlayer(scenario: SyntheticScenario(strokes: strokes, duration: 60, fps: 60, view: .back)))
        var scan = minute
        for m in 1..<max(2, minutes) where minutes > 1 {
            scan.times += minute.times.map { $0 + 60 * Double(m) }
            scan.people += minute.people
            scan.ballCandidates += minute.ballCandidates
        }
        scan.video.duration = 60 * Double(minutes)
        return scan
    }

    @Test func timeGrowsWithLength() throws {
        func analyze(_ minutes: Int) throws -> (seconds: Double, strokes: Int) {
            let scan = Self.scan(minutes: minutes), start = Date()
            let strokes = try AnalysisPipeline.analyze(scan: scan, settings: AnalysisSettings()).strokes.count
            return (Date().timeIntervalSince(start), strokes)
        }
        _ = try analyze(1)      // warm-up
        let short = try analyze(1), long = try analyze(8)
        #expect(short.strokes == 12 && long.strokes == 96)
        #expect(long.seconds < 20 * max(0.05, short.seconds), "1 minute: \(short.seconds) s, 8 minutes: \(long.seconds) s")
    }
}
