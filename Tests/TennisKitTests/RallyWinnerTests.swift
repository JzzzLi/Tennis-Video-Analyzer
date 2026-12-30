import Foundation
import Testing
@testable import TennisKit

@Suite("Automatic rally winners") struct RallyWinnerTests {
    private var rear: CourtCamera {
        CourtCamera(position: Vec3(0, 2, -6), yaw: 0, pitch: 0.13, roll: 0, focal: 700, width: 960, height: 540)
    }

    @Test func fallingBallInMeshRequiresAContinuousTrackWithinTheClip() throws {
        let r = try sample()
        let times = (0..<8).map { Double($0) * 0.025 }
        let timeline = times.map { TimelineFrame(t: $0) }
        let faint = try times.map { t in
            [BallCandidate(position: try #require(rear.project(Vec3(1, 0.79 - 4.1 * t, CourtModel.netY))),
                           radius: 2, score: 0.05)]
        }
        var scan = ScanResult(video: r.video, slowMotionFactor: 1, times: times,
                              people: Array(repeating: [], count: times.count),
                              ballCandidates: Array(repeating: [], count: times.count), ballTracked: true, faintBalls: faint)
        func drops(_ edits: [Int]) -> [NetDrop] {
            NetDrop.detect(scan: scan, camera: rear, timeline: timeline, factor: 1, edits: edits)
        }
        #expect(drops([]).count == 1)
        #expect(drops([4]).isEmpty)
        scan.faintBalls = Array(faint.reversed())
        #expect(drops([]).isEmpty)
    }

    @Test func aNetReturnCanBeIdentifiedWithoutAStrokeLabel() throws {
        var r = try sample()
        r.strokes = []
        r.court = rear
        r.video.duration = 2.2
        r.timeline = (0...8).map { i in
            let d = Double(i) / 8
            return TimelineFrame(t: 1 + 0.4 * d, ball: rear.project(Vec3(3 - 3 * d, 0.6 + d * 0.4, CourtModel.netY)))
        }
        r.netDrops = [NetDrop(start: 1.48, end: 1.7, x: 0.1)]
        #expect(RallyCall.detect(in: r)[0]?.reason == .net)
        let saved = try ReportFormatter.decodeReport(ReportFormatter.jsonData(r))
        #expect(RallyCall.detect(in: saved) == RallyCall.detect(in: r))
        r.settings.playBreaks = [1.6]
        #expect(RallyCall.detect(in: r).isEmpty)
        r.settings.playBreaks = nil
        r.timeline.append(TimelineFrame(t: 1.9, ball: rear.project(Vec3(2, 0, 3))))
        #expect(RallyCall.detect(in: r).isEmpty)
        r.timeline.removeLast()
        r.netDrops = nil
        #expect(RallyCall.detect(in: r).isEmpty)
    }

    @Test func consecutiveFarLaunchesConfirmAFaultOnlyOnTheSameDiagonal() throws {
        var r = try sample()
        r.court = rear
        r.strokes = []
        r.video.duration = 6
        r.receiverServes = [1, 4]
        r.settings.playBreaks = [2.7]
        func flight(_ start: Double, _ direction: Double) -> [TimelineFrame] {
            (0...10).map { i in
                let d = Double(i) / 10
                let p = Vec3(direction * (2 * d - 1), 2.2 - 1.2 * d, CourtModel.netY)
                return TimelineFrame(t: start + 0.5 * d, ball: rear.project(p))
            }
        }
        r.timeline = flight(1, 1) + flight(4, 1)
        #expect(RallyCall.detect(in: r)[0]?.reason == .firstFault)
        #expect(RallyCall.detect(in: r)[1] == nil)
        let stale = PlayCut(ranges: [0...2.7, 80...83.3], smooth: false)
        #expect(RallyCall.detect(in: r, savedCut: stale).isEmpty)
        r.timeline = flight(1, 1) + flight(4, -1)
        #expect(RallyCall.detect(in: r).isEmpty)

        let example = try sample()
        var tap = try #require(example.strokes.first)
        tap.contactTime = 2
        tap.shot = ShotDetail(speedError: 0.4, contact: Vec2(1, 0), contactHeight: 0.8,
                              landing: Vec2(1, 1.2), landingError: 0.1, bounceSeen: true,
                              flightTime: 0.15)
        r.strokes = [tap]
        #expect(RallyCall.detect(in: r)[0] == nil)
        r.timeline = flight(1, 1) + flight(4, 1)
        #expect(RallyCall.detect(in: r)[0]?.reason == .firstFault)
        #expect(RallyCall.detect(in: r, savedCut: stale).isEmpty)
    }

    @Test func lateLongBounceNeedsTheIncomingLobBeforeIt() throws {
        var r = try sample()
        r.strokes[0].shot?.bounceSeen = false
        r.court = rear
        let p = try #require(rear.project(Vec3(0, BallPhysics.radius, -1.25)))
        r.ballEvents = [BallEvent(kind: .bounce, time: 4.3, position: p, courtPosition: Vec2(0, -1.25))]
        #expect(RallyCall.detect(in: r).isEmpty)
        r.timeline = (0...10).map { i in
            TimelineFrame(t: 3 + Double(i) / 30, ball: rear.project(Vec3(0, 4, CourtModel.netY)))
        }
        #expect(RallyCall.detect(in: r)[0]?.reason == .returnOut)
        for i in r.timeline.indices { r.timeline[i].t += 1.2 }
        #expect(RallyCall.detect(in: r).isEmpty)
    }

    @Test func serverRecoveryRequiresMissingPointsAndStableIdentity() {
        let call = RallyCall(reason: .out, time: 4, service: .init(opponent: true, time: 3, fromRight: true))
        var card = MatchCard()
        func match() -> MatchTimeline {
            MatchTimeline(card: card, breaks: [2], duration: 6, calls: [1: call])
        }
        #expect(match().rallies[1].before.server == .second)
        #expect(match().total.points[.second] == 1)
        #expect(match().total.unscored == 1)
        card.options.switchEnds = true
        #expect(match().rallies[1].reviewNote != nil)
        card.options.switchEnds = false
        card.record(.first, for: 0)
        #expect(match().rallies[1].reviewNote != nil)
        card.record(.first, for: 1)
        #expect(match().total.points[.first] == 2)
    }

    @Test func missingClipsOnlyRecoverTheVisibleNearPlayer() throws {
        func body(at z: Double) throws -> Skeleton {
            var s = Skeleton()
            for (joint, h) in [(Joint.leftAnkle, 0.08), (.root, 1.0), (.neck, 1.5), (.nose, 1.72)] {
                s.set(joint, try #require(rear.project(Vec3(0, h, z))), confidence: 1)
            }
            return s
        }
        let near = try body(at: 1), far = try body(at: 22)
        var frames = (0..<90).map { $0 < 30 ? near : nil }
        let people = (0..<90).map { [$0 < 60 ? near : far] }
        PlayerTracker.recoverMissingClips(&frames, candidates: people, edits: [30, 60], frameRate: 30, camera: rear)
        #expect(frames[5] == near)
        #expect(frames[45] == near)
        #expect(frames[75] == nil)

        // A full match can lose whole points when the receiver repeatedly
        // runs out of frame. Keep short occlusions and the far opponent out.
        let short = 100..<110, lost = 200..<300, opponent = 1150..<1200
        var match = (0..<1200).map { short.contains($0) || lost.contains($0) || opponent.contains($0) ? nil : near }
        let candidates = match.indices.map { [opponent.contains($0) ? far : near] }
        PlayerTracker.recoverMissingClips(&match, candidates: candidates, edits: [], frameRate: 10, camera: rear)
        #expect(match[105] == nil)
        #expect(match[250] == near)
        #expect(match[1160] == nil)
    }

    @Test func noReceiverAndNoContactDoNotMakeAnAutomaticFault() throws {
        var r = try sample()
        r.strokes = []
        r.court = rear
        r.receiverServes = [1]
        r.timeline = (0...90).map { TimelineFrame(t: Double($0) / 30) }
        let p = try #require(rear.project(Vec3(0, BallPhysics.radius, 1)))
        r.ballEvents = [BallEvent(kind: .bounce, time: 1.8, position: p, courtPosition: Vec2(0, 1))]
        #expect(RallyCall.detect(in: r).isEmpty)
    }

    @Test func distantCornerNeedsVisibleSeparationFromBaseline() throws {
        var r = try sample()
        r.court = rear
        r.strokes[0].shot?.landing = Vec2(3.7, CourtModel.length - 0.65)
        #expect(RallyCall.detect(in: r).isEmpty)
        r.strokes[0].shot?.landing = Vec2(3.7, CourtModel.length - 4)
        #expect(RallyCall.detect(in: r)[0]?.reason == .unreturned)
    }

    private func sample() throws -> AnalysisReport {
        var r = try SyntheticAnalysisTests.analyze(VideoTests.shortScenario(view: .side)).1
        var stroke = try #require(r.strokes.first)
        stroke.type = .forehand
        stroke.contactTime = 1
        stroke.shot = ShotDetail(speedError: 0.4, contact: Vec2(0, 0), contactHeight: 1.2,
                                 landing: Vec2(1, 20), landingError: 0.12, bounceSeen: true,
                                 flightTime: 0.8, netClearance: 0.25, netError: 0.05)
        r.strokes = [stroke]
        r.ballEvents = []
        r.timeline = []
        r.receiverServes = []
        r.court = nil
        r.video.duration = 5
        return r
    }

    private func bounce(_ time: Double, _ x: Double, _ y: Double) -> BallEvent {
        BallEvent(kind: .bounce, time: time, position: .zero, courtPosition: Vec2(x, y))
    }

    @Test func quickExportScoresOnlyRetainedPlayOnTheJoinedClock() throws {
        var r = try sample()
        var second = r.strokes[0]
        second.contactTime = 11
        second.shot?.landing = Vec2(5, 16)
        r.strokes.append(second)
        r.video.duration = 16
        // A stray hit in the removed interval must not change either call.
        r.ballEvents = [BallEvent(kind: .hit, time: 6, position: .zero)]
        let cut = PlayCut(ranges: [0...4, 10...15], smooth: true)
        let calls = RallyCall.detect(in: r, cut: cut)
        #expect(calls[0]?.reason == .unreturned)
        #expect(calls[1]?.reason == .out)
        let match = MatchTimeline(card: MatchCard(), report: r, cut: cut, calls: calls)
        try #require(match.rallies.count == 2)
        #expect(abs(match.rallies[1].start - 3.85) < 0.001)
        #expect(abs(match.rallies[1].reveal - (4 - 0.3 + 1.8 + 0.18)) < 0.001)
        #expect(match.rallies[1].score(at: 5.5).pointText(.second) == "0")
        #expect(match.rallies[1].score(at: 5.8).pointText(.second) == "15")
        #expect(match.total.pointText(.first) == "15")
    }

    @Test func distinguishesBothEndsAndIgnoresStrokeRatings() throws {
        var r = try sample()
        r.strokes[0].score = 0
        #expect(RallyCall.detect(in: r)[0]?.reason == .unreturned)
        r.ballEvents = [bounce(2.8, 0, 3)]
        #expect(RallyCall.detect(in: r)[0]?.reason == .returnIn)
        #expect(RallyCall.detect(in: r)[0]?.trackedWon == false)
        r.ballEvents = [bounce(2.8, 5.1, 4)]
        #expect(RallyCall.detect(in: r)[0]?.reason == .returnOut)
        r.ballEvents = [bounce(2.8, 0.8, -1)]
        #expect(RallyCall.detect(in: r)[0]?.trackedWon == true)
        r.ballEvents = [bounce(2.8, 0.8, 0.12)]
        #expect(RallyCall.detect(in: r).isEmpty)
        r.ballEvents = []
        r.strokes[0].score = 100
        r.strokes[0].shot?.landing = Vec2(0, 26)
        #expect(RallyCall.detect(in: r)[0]?.reason == .out)
        r.strokes[0].shot?.landing = Vec2(4.9, 19)
        #expect(RallyCall.detect(in: r)[0]?.trackedWon == false)
        r.strokes[0].shot?.bounceSeen = false
        #expect(RallyCall.detect(in: r).isEmpty)
        r.strokes[0].shot?.netClearance = -0.35
        #expect(RallyCall.detect(in: r)[0]?.reason == .net)
    }

    @Test func doubtfulOrMissingEvidenceStaysUnscored() throws {
        var r = try sample()
        r.video.duration = 2.1
        #expect(RallyCall.detect(in: r).isEmpty)
        r.video.duration = 6
        r.strokes[0].shot?.landing = Vec2(4.13, 18)
        #expect(RallyCall.detect(in: r).isEmpty)
        r.strokes[0].shot?.landingError = 1.8
        r.strokes[0].shot?.landing = Vec2(1, 20)
        #expect(RallyCall.detect(in: r).isEmpty)
        r.strokes[0].shot = nil
        #expect(RallyCall.detect(in: r).isEmpty)
        r.ballEvents = [bounce(1.8, 0, 20)]
        #expect(RallyCall.detect(in: r)[0]?.reason == .unreturned)
        r.settings.trackBall = false
        #expect(RallyCall.detect(in: r).isEmpty)
    }

    @Test func aVisibleReplyWithNoLandingBlocksAnAutomaticWinner() throws {
        var r = try sample()
        let camera = CourtCamera(position: Vec3(0, 2, -6), yaw: 0, pitch: 0.13, roll: 0, focal: 700, width: 960, height: 540)
        r.court = camera
        r.timeline = (0..<8).map { i in
            let p = camera.project(Vec3(0.8, 0.15, 9 - Double(i)))
            return TimelineFrame(t: 2.2 + Double(i) * 0.04, skeleton: nil, ball: p)
        }
        #expect(RallyCall.detect(in: r).isEmpty)
        r.timeline = (0..<10).map { i in
            let p = camera.project(Vec3(0.8, 3.2 + 0.1 * Double(i), CourtModel.netY))
            return TimelineFrame(t: 2.6 + Double(i) * 0.035, skeleton: nil, ball: p)
        }
        #expect(RallyCall.detect(in: r).isEmpty)
    }

    @Test func editsAndSlowMotionDelimitTheRallies() throws {
        var r = try sample()
        r.settings.slowMotionFactor = 4
        r.strokes[0].contactTime = 4
        r.video.duration = 25
        r.settings.playBreaks = [12]
        r.ballEvents = [bounce(14, 1, 5)]
        let calls = RallyCall.detect(in: r)
        #expect(calls.count == 1)
        let decision = try #require(calls[0])
        #expect(decision.reason == .unreturned)
        #expect(abs(decision.time - 10) < 0.001)
        r.settings.playBreaks = [6]
        #expect(RallyCall.detect(in: r).isEmpty)
        r.settings.playBreaks = []
        #expect(RallyCall.detect(in: r)[0]?.reason == .returnIn)
    }

    @Test func opponentServeRequiresAServiceBoxBounce() throws {
        var r = try sample()
        r.receiverServes = [1.2]
        r.strokes = []
        r.ballEvents = [bounce(1.75, 2, 7)]
        #expect(RallyCall.detect(in: r)[0]?.reason == .opponentServe)
        var card = MatchCard()
        let serve = try #require(RallyCall.detect(in: r)[0])
        #expect(serve.applies(to: MatchScore(card)))
        var score = MatchScore(card)
        score.award(.first)
        #expect(!serve.applies(to: score))
        card.options.scoring = .noAd
        score = MatchScore(card)
        for _ in 0..<3 { score.award(.first); score.award(.second) }
        #expect(!serve.applies(to: score))
        r.ballEvents = [bounce(1.75, -2, 7)]
        let calls = RallyCall.detect(in: r)
        #expect(MatchTimeline(card: card, breaks: [], duration: 5, calls: calls).total.unscored == 1)
        r.ballEvents = [bounce(1.75, 2, 3)]
        let fault = RallyCall.detect(in: r)
        #expect(fault[0]?.reason == .firstFault)
        let waiting = MatchTimeline(card: .starting(with: fault), report: r, calls: fault)
        #expect(waiting.total.secondServe && waiting.total.points[.first] == 0)
        r.receiverServes = []
        r.ballEvents = [bounce(1.75, 2, 7)]
        #expect(RallyCall.detect(in: r).isEmpty)
    }

    @Test func calibratedServeSequenceFromTheAnalysisPipeline() throws {
        let player = SyntheticPlayer(scenario: .servePractice(view: .back))
        var settings = AnalysisSettings()
        settings.playBreaks = [5.8, 10.8, 15.8, 20.8]
        let scan = SyntheticScan.make(player: player, court: true)
        var report = try AnalysisPipeline.analyze(scan: scan, settings: settings)
        let calls = RallyCall.detect(in: report)
        // The long serve is a first fault until a second miss is confirmed.
        #expect(calls[2]?.reason == .firstFault)
        #expect(calls.values.filter { $0.reason == .serviceWinner }.count >= 3)
        let match = MatchTimeline(card: MatchCard(), report: report, calls: calls)
        #expect(match.rallies[2].after.secondServe)
        #expect(match.rallies[2].before.points == match.rallies[2].after.points)
        #expect(match.total.doubleFaults[.first] == 0)
        let missed = try #require(report.strokes.first { abs($0.contactTime - 13.2) < 0.2 })
        var first = missed
        first.contactTime = 9
        report.strokes = [first, missed]
        report.settings.playBreaks = nil
        report.ballEvents = []
        #expect(RallyCall.detect(in: report)[0]?.reason == .doubleFault)
    }
}

extension RallyWinnerTests {
    private func twoServes() throws -> AnalysisReport {
        var r = try sample()
        var serve = r.strokes[0]
        serve.type = .serve
        serve.shot?.contact.x = 1.1
        serve.shot?.landing = Vec2(-1, 20)    // long
        var second = serve
        second.contactTime = 6
        second.shot?.landing = Vec2(-5, 16)   // wide
        r.video.duration = 10
        r.strokes = [serve, second]
        return r
    }

    @Test func bothFaultsInOneRallyOrSeparateClips() throws {
        var report = try twoServes()
        func match() -> MatchTimeline {
            MatchTimeline(card: MatchCard(), report: report, calls: RallyCall.detect(in: report))
        }
        let combined = match()
        #expect(combined.rallies.first?.automatic?.reason == .doubleFault)
        #expect(!combined.rally(at: 1).score(at: 1).secondServe)
        #expect(combined.rally(at: 3).score(at: 3).secondServe)
        #expect(combined.total.doubleFaults[.first] == 1)
        #expect(combined.total.points[.second] == 1)
        report.settings.playBreaks = [4]
        let split = match()
        #expect(split.rallies[0].automatic?.reason == .firstFault)
        #expect(split.rallies[0].result?.winner == nil)
        #expect(split.rallies[0].after.caption == "2nd serve")
        #expect(split.rallies[1].automatic?.reason == .doubleFault)
        #expect(split.rallies[1].result?.winner == .second)
        #expect(split.total == combined.total)
        #expect(!split.total.secondServe && split.total.unscored == 0)
        report.strokes[1].shot?.bounceSeen = false
        report.strokes[1].shot?.netClearance = -0.5
        #expect(match().total == combined.total)
        report.strokes[1].shot?.netClearance = -0.02
        #expect(match().total.doubleFaults[.first] == 0)
        #expect(match().total.unscored == 1)
        report.ballEvents = [bounce(6.8, 2, 16)] // wrong diagonal box, observed bounce
        report.strokes[1].shot = report.strokes[0].shot
        report.strokes[1].shot?.bounceSeen = false
        #expect(match().total == combined.total)
    }

    @Test func omittedPointDoesNotCreateADoubleFault() throws {
        let report = try twoServes()
        let all = PlayCut(ranges: [0...2.5, 3...4, 5...9], smooth: true)
        var review = RallyTimeline(detected: all, duration: report.video.duration)
        review.toggle(1)
        let cut = review.cut(smooth: true)
        let calls = RallyCall.detect(in: report, cut: cut)
        let match = MatchTimeline(card: MatchCard(), report: report, cut: cut, calls: calls)
        #expect(calls.count == 2)
        #expect(match.total.doubleFaults[.first] == 0)
        #expect(match.rallies[1].reviewNote != nil)
    }

    @Test func visibleServingSideChecksDiagonalEvenAtNoAd() throws {
        var r = try sample()
        let camera = CourtCamera(position: Vec3(0, 2, -6), yaw: 0, pitch: 0.13, roll: 0, focal: 700, width: 960, height: 540)
        r.court = camera
        r.strokes = []
        r.receiverServes = [1]
        r.timeline = (0..<6).map { i in
            let ball = camera.project(Vec3(-1.8 + Double(i) * 0.06, 2.8 - Double(i) * 0.09, CourtModel.length))
            return TimelineFrame(t: 1 + Double(i) * 0.02, skeleton: nil, ball: ball)
        }
        func serve(_ x: Double) throws -> RallyCall {
            let p = try #require(camera.project(Vec3(x, BallPhysics.radius, 8)))
            r.ballEvents = [BallEvent(kind: .bounce, time: 1.6, position: p, courtPosition: Vec2(x, 8))]
            return try #require(RallyCall.detect(in: r)[0])
        }
        var card = MatchCard()
        card.options.scoring = .noAd
        var score = MatchScore(card)
        for _ in 0..<3 { score.award(.first); score.award(.second) }
        let valid = try serve(2)
        #expect(valid.reason == .opponentServe)
        #expect(valid.applies(to: score))
        let fault = try serve(-2)
        #expect(fault.reason == .firstFault)
    }

    @Test func receiverWinsOnTwoOpponentFaultsAndReturnsSecondServe() throws {
        var r = try sample()
        r.video.duration = 10
        r.strokes = []
        r.receiverServes = [1, 6]
        r.ballEvents = [bounce(1.75, 2, 3), bounce(6.65, -5.4, 7)]
        func match() -> MatchTimeline {
            let calls = RallyCall.detect(in: r)
            return MatchTimeline(card: .starting(with: calls), report: r, calls: calls)
        }
        let together = match()
        #expect(together.total.doubleFaults[.second] == 1)
        #expect(together.total.points[.first] == 1)
        #expect(together.rallies[0].automatic?.trackedWon == true)
        r.settings.playBreaks = [4.5]
        #expect(match().total == together.total)
        r.ballEvents[1] = bounce(6.65, 2, 8)
        #expect(match().total.doubleFaults[.second] == 0)
        #expect(match().total.points[.second] == 1)
        #expect(match().rallies[1].score(at: 6.4).secondServe)
        #expect(!match().rallies[1].score(at: 6.8).secondServe)
        var reply = try sample().strokes[0]
        reply.contactTime = 7.2
        r.strokes = [reply]
        #expect(match().total.points[.first] == 1)
        #expect(match().total.unscored == 0)
        r.settings.playBreaks = nil
        #expect(match().total.points[.first] == 1)
    }

    @Test func sourceTimeAndSidePreventPairingUnrelatedFaults() throws {
        var r = try twoServes()
        r.settings.playBreaks = [4]
        let saved = PlayCut(ranges: [0...4, 70...76], smooth: false)
        let match = MatchTimeline(card: MatchCard(), report: r, calls: RallyCall.detect(in: r, savedCut: saved))
        #expect(match.total.doubleFaults[.first] == 0)
        #expect(match.rallies[1].reviewNote != nil)
        r.strokes[1].shot?.contact.x = -1.1
        let changedSide = MatchTimeline(card: MatchCard(), report: r, calls: RallyCall.detect(in: r))
        #expect(changedSide.total.doubleFaults[.first] == 0)
        r.strokes[1].shot?.contact.x = 1.1
        r.settings.playBreaks = nil
        r.video.duration = 76
        r.strokes[1].contactTime = 72
        let quick = MatchTimeline(card: MatchCard(), report: r, cut: saved, calls: RallyCall.detect(in: r, cut: saved))
        #expect(quick.total == match.total)
        r.settings.slowMotionFactor = 4
        r.strokes[1].contactTime = 16
        r.strokes[0].contactTime = 4
        let slow = PlayCut(ranges: [0...10, 12...24], smooth: true)
        let calls = RallyCall.detect(in: r, cut: slow)
        let joined = MatchTimeline(card: MatchCard(), report: r, cut: slow, calls: calls)
        #expect(joined.total.doubleFaults[.first] == 1)
        #expect(abs(joined.rallies[1].reveal - (16 + 4 * 0.98 - 2 - 0.3)) < 0.001)
    }

    @Test func secondBounceEndsAClippedRallyEvenOutsideTheLines() throws {
        var r = try sample()
        r.video.duration = 2.35
        #expect(RallyCall.detect(in: r).isEmpty)
        r.ballEvents = [bounce(2.25, 2, 25)]
        #expect(RallyCall.detect(in: r)[0]?.reason == .twoBounces)
        r.ballEvents = [bounce(2.25, 1.01, 20.02)]
        #expect(RallyCall.detect(in: r).isEmpty)
        r.video.duration = 3.42
        r.ballEvents = [bounce(2.8, 1, 3), bounce(3.35, 2, -1)]
        #expect(RallyCall.detect(in: r)[0]?.reason == .returnTwice)
        var miss = r.strokes[0]
        miss.contactTime = 3.1
        miss.shot = nil
        miss.ballSpeed = nil
        r.strokes.append(miss)
        #expect(RallyCall.detect(in: r)[0]?.reason == .returnTwice)
        r.ballEvents.append(BallEvent(kind: .hit, time: 3.1, position: .zero))
        #expect(RallyCall.detect(in: r).isEmpty)
        r.strokes.removeLast()
        r.ballEvents = []
        r.strokes[0].shot?.netClearance = nil
        r.strokes[0].shot?.landing = Vec2(0, 9)
        #expect(RallyCall.detect(in: r)[0]?.reason == .short)
    }
}
