import Foundation
import Testing
@testable import TennisKit

@Suite("Game scoreboard")
struct MatchScoreTests {
    private func games(_ count: Int, to player: MatchPlayer, in score: inout MatchScore) {
        for _ in 0..<(4 * count) { score.award(player) }
    }

    private func sixAll(_ score: inout MatchScore) {
        for _ in 0..<6 {
            games(1, to: .first, in: &score)
            games(1, to: .second, in: &score)
        }
    }

    @Test func deuceAdvantagesAndBreak() {
        var score = MatchScore(MatchCard())
        #expect(score.server == .first)
        for text in ["0", "15", "30"] {
            #expect(score.pointText(.second) == text)
            score.award(.second)
        }
        #expect(score.caption == "Break point")
        for _ in 0..<3 { score.award(.first) }
        for _ in 0..<3 {
            #expect(score.caption == "Deuce")
            #expect(score.pointText(.second) == "40")
            score.award(.first)
            #expect(score.pointText(.first) == "AD")
            #expect(score.pointText(.second) == "–")
            #expect(score.caption == nil)
            score.award(.second)
        }
        score.award(.second)
        #expect(score.caption == "Break point")
        score.award(.second)
        #expect(score.games[.second] == 1)
        #expect(score.pointText(.second) == "0")
        #expect(score.server == .second)
    }

    @Test func sevenFiveAndFinal() {
        var score = MatchScore(MatchCard())
        games(5, to: .first, in: &score)
        games(5, to: .second, in: &score)
        games(1, to: .first, in: &score)
        #expect(score.completed.isEmpty)
        for _ in 0..<3 { score.award(.first) }
        #expect(score.caption == "Set point")
        score.award(.first)
        #expect(score.completed.first?.games[.first] == 7)
        #expect(score.completed.first?.games[.second] == 5)
        #expect(score.completed.first?.tiebreak == nil)
        #expect(score.server == .first)
        for _ in 0..<23 { score.award(.first) }
        #expect(score.caption == "Match point")
        score.award(.first)
        #expect(score.winner == .first)
        #expect(score.server == nil)
        #expect(score.caption == "Final")
        let final = score
        games(6, to: .second, in: &score)
        #expect(final == score)
    }

    @Test func tiebreakServiceAndExtendedTiebreak() {
        var card = MatchCard()
        card.firstServer = .second
        card.tenPointDecider = true
        var score = MatchScore(card)
        sixAll(&score)
        #expect(score.tiebreakTarget == 7)
        let servers: [MatchPlayer] = [.second, .first, .first, .second, .second, .first, .first, .second]
        for i in 0..<14 {
            #expect(score.server == servers[i % 8])
            score.award(i.isMultiple(of: 2) ? .second : .first)
        }
        #expect(score.pointText(.first) == "7")
        score.award(.first)
        #expect(score.caption == "Set point")
        score.award(.first)
        #expect(score.completed.first?.tiebreak?[.second] == 7)
        #expect(score.completed.first?.tiebreak?[.first] == 9)
        #expect(score.completed.first?.games[.first] == 7)
        #expect(score.server == .first)
        #expect(score.pointText(.first) == "0")
    }

    @Test func decidingSetInEachFormat() {
        for format in MatchCard.Format.allCases {
            var card = MatchCard()
            card.format = format
            card.tenPointDecider = true
            var score = MatchScore(card)
            for _ in 0..<(format.rawValue / 2) {
                games(6, to: .second, in: &score)
                games(6, to: .first, in: &score)
            }
            sixAll(&score)
            #expect(score.tiebreakTarget == 10)
            for _ in 0..<9 { score.award(.second) }
            #expect(score.caption == "Match point")
            score.award(.second)
            #expect(score.winner == .second)
            #expect(score.completed.count == format.rawValue)
        }
    }

    @Test func replaySeekingAndCorrections() throws {
        var card = MatchCard()
        card.firstName = "   "
        card.secondName = "Eli"
        card.record(.first, for: 0, position: 0.8)
        card.record(nil, for: 1)
        card.record(.second, for: 2)
        card.record(.second, for: 4)
        let saved = try JSONDecoder().decode(MatchCard.self, from: JSONEncoder().encode(card))
        #expect(saved == card)
        #expect(saved.name(.first) == "Player 1")
        #expect(saved.name(.second) == "Eli")
        func make(_ card: MatchCard) -> MatchTimeline {
            MatchTimeline(card: card, breaks: [5, 8, 13.85, 19], duration: 25)
        }
        let timeline = make(saved)
        func at(_ t: Double) -> MatchScore { timeline.rally(at: t).score(at: t) }
        #expect(at(3.9).pointText(.first) == "0")
        #expect(at(4).pointText(.first) == "15")
        #expect(at(5) == at(8))
        #expect(at(8).unscored == 0)
        #expect(timeline.rally(at: 13.85).id == 3)
        #expect(at(25).pointText(.second) == "30")
        #expect(at(25).unscored == 1)
        #expect(at(0).pointText(.second) == "0")
        #expect(at(25).pointText(.second) == "30")
        card.record(.second, for: 0)
        #expect(make(card).rally(at: 25).after.pointText(.second) == "40")
        card.clear(0)
        #expect(make(card).rally(at: 25).after.unscored == 2)
    }

    @Test func pointsAppearOnThePausedFrameThatRecordedThem() {
        let time = 72590.0 / 60000
        var card = MatchCard()
        func current() -> MatchTimeline.Rally {
            MatchTimeline(card: card, breaks: [2.2], duration: 8).rally(at: time)
        }
        card.record(.second, for: 0, position: current().position(at: time))
        #expect(current().score(at: time).pointText(.second) == "15")
        #expect(current().score(at: time - 1.0 / 120).pointText(.second) == "0")
    }

    @Test func recutRetainsOnlyUnambiguousRallies() {
        var card = MatchCard()
        let old: [ClosedRange<Double>] = [1...3, 5...10, 13...16, 19...21]
        for i in old.indices { card.record(.second, for: i) }
        let trimmed = card.recut(from: old, to: [4...11, 12...12.5, 13...21])
        #expect(trimmed.results.count == 1)
        #expect(trimmed.results[0]?.winner == .second)
        let split = card.recut(from: old, to: [5...6, 7...10])
        #expect(split.results.isEmpty)
        #expect(card.recut(from: old, to: old) == card)
    }
}

extension MatchScoreTests {
    @Test func sameAutomaticRalliesCanUseEitherRule() {
        var card = MatchCard()
        let calls = Dictionary(uniqueKeysWithValues: (0..<7).map { i in
            (i, RallyCall(reason: i.isMultiple(of: 2) ? .unreturned : .out, time: Double(i) + 0.9))
        })
        func match() -> MatchTimeline {
            MatchTimeline(card: card, breaks: [1, 2, 3, 4, 5, 6], duration: 7, calls: calls)
        }
        #expect(match().rallies[6].before.caption == "Deuce")
        #expect(match().total.pointText(.first) == "AD")
        #expect(match().total.server == .first)
        card.options.scoring = .noAd
        #expect(match().rallies[6].before.caption == "Deciding point")
        #expect(match().total.games[.first] == 1)
        #expect(match().total.pointText(.first) == "0")
        #expect(match().total.server == .second)
        card.record(.second, for: 6)
        #expect(match().total.games[.second] == 1)
        card.record(nil, for: 6)
        #expect(match().total.decidingPoint)
        #expect(match().total.unscored == 0)
        card.options.scoring = .advantage
        #expect(match().total.caption == "Deuce")
    }

    @Test func noAdStillRequiresTwoPointsInATiebreak() {
        var card = MatchCard()
        card.options.scoring = .noAd
        var score = MatchScore(card)
        sixAll(&score)
        for _ in 0..<6 { score.award(.first); score.award(.second) }
        #expect(score.tiebreakTarget == 7)
        score.award(.second)
        #expect(score.pointText(.second) == "7")
        #expect(score.completed.isEmpty)
        score.award(.second)
        #expect(score.completed.first?.tiebreak?[.second] == 8)
    }

    @Test func manualChoicesSurviveReloadAndReanalysis() throws {
        let old = Data(#"{"firstName":"A","secondName":"B","firstServer":"second","format":3,"tenPointDecider":false,"results":{"0":{"winner":"second"},"1":{}}}"#.utf8)
        var card = try JSONDecoder().decode(MatchCard.self, from: old)
        #expect(card.options.scoring == .advantage)
        #expect(card.options.automatic)
        let calls = [0: RallyCall(reason: .unreturned, time: 2), 1: RallyCall(reason: .net, time: 4)]
        func timeline() -> MatchTimeline { MatchTimeline(card: card, breaks: [3], duration: 5, calls: calls) }
        #expect(timeline().total.points[.second] == 1)
        #expect(timeline().total.points[.first] == 0)
        #expect(timeline().total.unscored == 0)
        card.useAutomatic(0)
        #expect(timeline().total.points[.first] == 1)
        card.clear(0)
        card.options.scoring = .noAd
        card.options.trackedPlayer = .second
        card = try JSONDecoder().decode(MatchCard.self, from: JSONEncoder().encode(card))
        #expect(card.options.scoring == .noAd)
        #expect(timeline().total.unscored == 1)
        #expect(card.recut(from: [1...4, 6...7], to: [0...0.5, 1...3]).isCleared(1))
        card.useAutomatic(0)
        #expect(timeline().total.points[.second] == 1)
        #expect(timeline().rallies[0].score(at: 1.9).points[.second] == 0)
        #expect(timeline().rallies[0].score(at: 2).points[.second] == 1)
        card.options.automatic = false
        #expect(timeline().total.unscored == 1)
        #expect(timeline().total.points[.second] == 0)
    }

    @Test func changeoversFollowTheCorrectedScore() {
        var card = MatchCard()
        card.options.switchEnds = true
        let calls = Dictionary(uniqueKeysWithValues: (0..<5).map { ($0, RallyCall(reason: .unreturned, time: Double($0) + 0.5)) })
        func match() -> MatchTimeline {
            MatchTimeline(card: card, breaks: [1, 2, 3, 4], duration: 5, calls: calls)
        }
        #expect(match().rallies[4].result?.winner == .second)
        card.record(.second, for: 0)
        #expect(match().rallies[4].result?.winner == .first)
        var score = MatchScore(card)
        sixAll(&score)
        let start = score.endsSwapped
        for _ in 0..<3 { score.award(.first); score.award(.second) }
        #expect(score.endsSwapped != start)
    }
}

extension MatchScoreTests {
    @Test func serviceLetAndManualCorrectionSurviveRecutAndReload() throws {
        var card = MatchCard()
        card.recordService(.firstFault, for: 0)
        card.recordService(.letServe, for: 1)
        card.recordService(.doubleFault, for: 2)
        let old: [ClosedRange<Double>] = [1...4, 8...10, 12...15]
        card = card.recut(from: old, to: [1...3.5, 8...10, 12...14])
        card = try JSONDecoder().decode(MatchCard.self, from: JSONEncoder().encode(card))
        func match() -> MatchTimeline { MatchTimeline(card: card, breaks: [3, 6], duration: 10) }
        #expect(match().rallies[1].after.secondServe)
        #expect(match().total.doubleFaults[.first] == 1)
        #expect(match().rallies[2].result?.winner == .second)
        card.firstServer = .second
        #expect(match().total.points[.first] == 1)
        #expect(match().total.doubleFaults[.second] == 1)
        card.record(.second, for: 2)
        #expect(match().total.points[.second] == 1)
        #expect(match().total.doubleFaults[.second] == 0)
        card.record(nil, for: 1)
        #expect(!match().rallies[1].after.secondServe)
    }

    @Test func firstFaultCannotDecideDeuceAndOverridesRecomputeEverything() {
        var card = MatchCard()
        for i in 0..<6 { card.record(i.isMultiple(of: 2) ? .first : .second, for: i) }
        let calls = [6: RallyCall(reason: .firstFault, time: 6.8), 7: RallyCall(reason: .firstFault, time: 7.8)]
        func match() -> MatchTimeline {
            MatchTimeline(card: card, breaks: (1...7).map(Double.init), duration: 8, calls: calls)
        }
        #expect(match().rallies[6].after.points[.second] == 3)
        #expect(match().total.pointText(.second) == "AD")
        card.options.scoring = .noAd
        #expect(match().total.games[.second] == 1)
        #expect(match().total.server == .second)
        #expect(match().total.doubleFaults[.first] == 1)
        card.clear(6)
        #expect(match().total.doubleFaults[.first] == 0)
        #expect(match().total.unscored == 1)
        card.record(nil, for: 6)
        #expect(match().total.decidingPoint)
        card.useAutomatic(6)
        #expect(match().total.games[.second] == 1)
        card.options.automatic = false
        #expect(match().total.unscored == 2)
        #expect(match().total.doubleFaults[.first] == 0)
    }
}
