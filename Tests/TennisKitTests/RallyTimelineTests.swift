import Testing
import Foundation
@testable import TennisKit

@Suite("Review rallies") struct RallyTimelineTests {
    private func sample() -> RallyTimeline {
        RallyTimeline(detected: PlayCut(ranges: [3...6, 10...14, 20...24], smooth: true), duration: 30)
    }

    @Test func addTrimAndMergeInOriginalTime() throws {
        let original = sample()
        var edited = try #require(original.editing(0, start: 2.2, end: 6.75))
        edited.mergeWithNext(0)
        #expect(edited.cut(smooth: true).parts == [2.2...14, 20...24])
        edited = try #require(edited.editing(nil, start: 16, end: 18))
        edited = try #require(edited.editing(nil, start: 28, end: 30))
        edited = try #require(edited.editing(nil, start: 0, end: 1))
        #expect(edited.cut(smooth: true).parts == [0...1, 2.2...14, 16...18, 20...24, 28...30])
        #expect(edited.cut(smooth: false).overlap == 0)
        #expect(abs(edited.cut(smooth: true).duration - 19.6) < 0.0001)
        #expect(original.cut(smooth: true).parts == [3...6, 10...14, 20...24])
        edited.toggle(1)
        let reopened = try JSONDecoder().decode(RallyTimeline.self, from: JSONEncoder().encode(edited))
        #expect(reopened == edited)
        #expect(reopened.cut(smooth: true).parts == [0...1, 16...18, 20...24, 28...30])
    }

    @Test func coalescesOverlapsAndRejectsInvalidTimes() throws {
        var list = sample()
        let joined = try #require(list.editing(nil, start: 5, end: 20))
        #expect(joined.cut(smooth: true).parts == [3...24])
        #expect(joined.cut(smooth: true).overlap == 0)
        let moved = try #require(list.editing(2, start: 1, end: 2))
        #expect(moved.cut(smooth: true).parts == [1...2, 3...6, 10...14])
        list.toggle(1)
        let kept = list
        list.mergeWithNext(0)
        list.mergeWithNext(2)
        #expect(list == kept)
        #expect(list.editing(4, start: 1, end: 2) == nil)
        for (a,b) in [(-1.0,2.0), (1,31), (8,8), (7,5), (2,2.05), (.nan,5), (0,.infinity)] {
            #expect(list.editing(nil, start: a, end: b) == nil)
        }
    }

    @Test func manualWhenDetectorFoundNothing() throws {
        let empty = RallyTimeline(detected: PlayCut(ranges: [], smooth: true), duration: 45)
        #expect(empty.firstGap == 0...45)
        let manual = try #require(empty.editing(nil, start: 1.25, end: 8.75))
        #expect(manual.cut(smooth: true).duration == 7.5)
        #expect(manual.cut(smooth: true).overlap == 0)
        #expect(manual.editing(0, start: 0, end: 45)?.firstGap == nil)
    }

    @Test func clockInput() {
        #expect(RallyTimeline.seconds("4:46.250") == 286.25)
        #expect(RallyTimeline.seconds(" 286,25 ") == 286.25)
        #expect(RallyTimeline.seconds("1:02:03.125") == 3723.125)
        #expect(RallyTimeline.timestamp(59.9999) == "1:00.000")
        for bad in ["", ":", "1:", ":02", "1:60", "0:90:10", "-2", "2.1:00", "1.2.3", "nan", "inf", "3e5"] {
            #expect(RallyTimeline.seconds(bad) == nil)
        }
    }

    @Test(arguments: [true, false])
    func restoredFramesReachTheAnalysis(smooth: Bool) throws {
        let rallies = [3.0, 6, 9, 17, 24].map { SyntheticStroke(type: .forehand, contactTime: $0, quality: 0.8) }
        let scenario = SyntheticScenario(strokes: rallies, duration: 28, fps: 30, view: .side)
        var scan = SyntheticScan.make(player: SyntheticPlayer(scenario: scenario))
        scan.sounds = rallies.map { SoundPeak(time: $0.contactTime, strength: 3) }
        let detected = PlayCut(ranges: [1...4.5, 8...11, 15...19], smooth: true)
        var plan = RallyTimeline(detected: detected, duration: 28)
        plan.mergeWithNext(0)
        plan.toggle(1)
        plan = try #require(plan.editing(nil, start: 22, end: 26))
        let cut = plan.cut(smooth: smooth)
        var video = scan.video
        video.duration = cut.duration
        let (kept, settings) = try cut.analysisInput(scan: scan, settings: AnalysisSettings(), video: video)
        #expect(settings.playBreaks?.count == 1)
        #expect(kept.sounds?.map(\.time) == [2, 5, 8, 12 - cut.overlap])
        let report = try AnalysisPipeline.analyze(scan: kept, settings: settings)
        #expect(report.strokes.count == 4)
        for t in [2, 5, 8, 12 - cut.overlap] {
            #expect(report.strokes.contains { abs($0.contactTime - t) < 0.12 })
        }
    }
}
