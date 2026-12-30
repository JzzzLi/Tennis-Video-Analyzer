import Testing
@testable import TennisKit

@Suite("Stroke review") struct StrokeReviewTests {
    func best() -> StrokeResult {
        let values: [MetricKey: Double] = [.shoulderTurn: 105, .hipTurn: 75, .legLoad: 0.2, .kneeFlexion: 117, .contactHeight: 0.6,
            .headStability: 0.01, .swingLowToHigh: 0.6, .finishHeight: 0.25, .followThroughAcross: 0.3, .trunkTilt: 9, .stanceWidth: 0.4, .splitStep: 1]
        let a = QualityScorer.assess(type: .forehand, values: values, view: .back)
        let shot = ShotDetail(speedError: 0.5, contact: .zero, contactHeight: 1.2, landing: Vec2(1,21),
                              landingError: 0.2, bounceSeen: true, flightTime: 0.9, netClearance: 0.5, netError: 0.1)
        return StrokeResult(id: 1, type: .forehand, typeConfidence: 0.95, startTime: 0, backswingEndTime: 0.4,
                            contactTime: 1, endTime: 1.4, contactFrame: 60, peakHandSpeed: 10, metrics: a.metrics, score: a.score,
                            categoryScores: a.categories, tips: a.tips, measuredShare: a.measuredShare, shot: shot)
    }

    @Test func checksOutcomeWithoutCallingUncertainLandingsOut() {
        var clean = best(), missed = clean, unclear = clean, unseen = clean
        missed.shot?.landing = Vec2(1, 25)
        unclear.shot?.landing = Vec2(1, CourtModel.length + 0.05)
        unseen.shot = nil
        QualityScorer.review(&clean)
        QualityScorer.review(&missed)
        QualityScorer.review(&unclear)
        QualityScorer.review(&unseen)
        #expect(clean.score > 95)
        #expect(missed.score < 55 && missed.scoreNote != nil)
        #expect(unclear.score > missed.score && unclear.score < 90)
        #expect(unseen.score == unclear.score)
    }

    @Test func sparseChecksCannotEarnFullMarks() {
        var s = best()
        s.measuredShare = 0.44
        QualityScorer.review(&s)
        #expect(s.score < 65 && s.scoreNote != nil)
        var hidden = best()
        hidden.metrics.removeAll { $0.key == .contactHeight }
        QualityScorer.review(&hidden)
        #expect(hidden.score < 70)
    }

    @Test func oneMajorFaultMatters() {
        var values = Dictionary(uniqueKeysWithValues: best().metrics.map { ($0.key, $0.value) })
        values[.headStability] = 0.13
        let result = QualityScorer.assess(type: .forehand, values: values, view: .back)
        #expect(result.score < 75)
        #expect(result.categories.first { $0.category == .contact }!.score < 55)
        #expect(!result.tips.isEmpty)
    }
}

extension StrokeReviewTests {
    @Test func aReturnContradictsAFaultUnlessTheMovieWasCut() {
        var first = best(), next = first
        first.shot?.landing = Vec2(0, 26)
        next.contactTime = first.contactTime + 3
        next.ballSpeed = 20
        var continuous = [first, next], cut = continuous
        var settings = AnalysisSettings()
        QualityScorer.reviewAll(&continuous, settings: settings)
        settings.playBreaks = [2.5]
        QualityScorer.reviewAll(&cut, settings: settings)
        #expect(continuous[0].score == 89)
        #expect(cut[0].score == 54)
    }
}

extension StrokeReviewTests {
    private func stroke(_ values: [MetricKey: Double]) -> StrokeResult {
        let a = QualityScorer.assess(type: .forehand, values: values, view: .back)
        var s = best()
        s.metrics = a.metrics
        s.measuredShare = a.measuredShare
        s.categoryScores = a.categories
        s.score = a.score
        QualityScorer.review(&s)
        return s
    }

    @Test func partialViewIsNotAFault() throws {
        let s = stroke([.shoulderTurn: 110, .hipTurn: 80, .headStability: 0.02,
                        .followThroughAcross: 0.15, .trunkTilt: 3, .splitStep: 1])
        let detail = QualityScorer.breakdown(s, view: .back, playContinued: false)
        #expect(s.score.rounded() == 64 && detail.technique == 100)
        #expect(detail.limit?.cause == .visibility && detail.limitedPoints == 36)
        #expect(detail.priority == nil && detail.strength != nil)
        #expect(detail.phases.allSatisfy { $0.pointsLost == 0 })
        let contact = try #require(detail.phases.first { $0.category == .contact })
        #expect(contact.checks.map(\.key) == [.headStability])
        #expect(contact.missing == [.contactHeight])
    }

    @Test func preparationExplainsTheRating() throws {
        var values = Dictionary(uniqueKeysWithValues: best().metrics.map { ($0.key, $0.value) })
        values[.legLoad] = 0.341
        values[.kneeFlexion] = 98
        values[.headStability] = 0.039
        let s = stroke(values)
        let detail = QualityScorer.breakdown(s, view: .back, playContinued: false)
        #expect(detail.rating.rounded() == 79)
        #expect(detail.limit == nil && detail.limitedPoints == 0)
        #expect(detail.priority?.key == .legLoad && detail.priority?.tip != nil)
        #expect(detail.strength?.score == 100)
        let prep = try #require(detail.phases.first { $0.category == .preparation })
        #expect(prep.pointsLost >= 18 && prep.example?.key == .legLoad)
        #expect(detail.phases.map(\.pointsLost).reduce(0, +) == 21)
        #expect(detail.phases.first { $0.category == .finish }?.pointsLost == 0)
    }

    @Test func pointTotalsAndClassifications() {
        for i in 0...100 {
            let s = stroke([.shoulderTurn: Double(i), .legLoad: Double(i) / 400, .contactHeight: 0.6,
                            .headStability: Double(i) / 1000, .stanceWidth: 0.41, .splitStep: 0])
            let detail = QualityScorer.breakdown(s, view: .back, playContinued: false)
            #expect(detail.phases.map(\.pointsLost).reduce(0,+) + detail.limitedPoints + Int(s.score.rounded()) == 100)
            #expect(detail.phases.first { $0.category == .finish }?.score == nil)
        }
        var s = best()
        s.typeConfidence = 0.5
        QualityScorer.review(&s)
        #expect(QualityScorer.breakdown(s, view: .back, playContinued: false).limit?.cause == .classification)
    }

    @Test func outcomeAndTrackingAreSeparate() {
        var s = best()
        s.shot?.landing = Vec2(0, 26)
        QualityScorer.review(&s)
        let miss = QualityScorer.breakdown(s, view: .back, playContinued: false)
        #expect(miss.limit?.cause == .likelyMiss && miss.priority == nil)
        var other = best()
        other.shot = nil
        QualityScorer.review(&other)
        #expect(QualityScorer.breakdown(other, view: .back, playContinued: false).limit?.cause == .unknownLanding)
        let none = QualityScorer.breakdown(stroke([:]), view: .back, playContinued: false)
        #expect(none.technique == nil && none.priority == nil && none.strength == nil)
    }

    @Test func displayedRangeReflectsPenalizedUpperEnd() {
        let s = stroke([.shoulderTurn: 152])
        #expect(s.metric(.shoulderTurn)?.idealHigh == 130)
        #expect(s.metric(.shoulderTurn)?.isOnTarget(height: 1.8) == false)
    }
}

extension StrokeReviewTests {
    @Test func sessionSeparatesTechniqueFromEvidenceAndMisses() throws {
        let player = SyntheticPlayer(scenario: VideoTests.shortScenario(view: .side))
        var report = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player), settings: AnalysisSettings())
        var clear = best(), partial = best(), miss = best()
        partial.id = 2
        partial.contactTime = 6
        partial.measuredShare = 0.44
        miss.id = 3
        miss.contactTime = 12
        miss.shot?.landing = Vec2(0, 26)
        clear.metrics[0].idealHigh = nil
        report.strokes = [clear, partial, miss]
        QualityScorer.reviewAll(&report.strokes, settings: report.settings)
        report.summary = QualityScorer.summarize(report.strokes)
        let reopened = try ReportFormatter.decodeReport(ReportFormatter.jsonData(report))
        #expect(reopened.scoreSummary.evidenceCount == 1)
        #expect(reopened.scoreSummary.missCount == 1)
        #expect(reopened.scoreSummary.technique == 100)
        #expect(reopened.summary.overallScore.rounded() == 73)
        #expect(reopened.strokes[0].metric(.shoulderTurn)?.idealHigh == 130)
        #expect(reopened.scoreBreakdown(for: reopened.strokes[1]).limit?.rule != nil)
        #expect(ReportFormatter.text(reopened).contains("Measured technique 100/100"))
        let csv = ReportFormatter.csv(reopened)
        #expect(csv.contains("technique_score,rating_limit,visible_share"))
        #expect(csv.contains("100.00,visibility,0.44"))
    }
}
