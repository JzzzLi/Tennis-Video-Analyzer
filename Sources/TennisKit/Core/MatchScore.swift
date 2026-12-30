import Foundation

public enum MatchPlayer: String, Codable, Sendable, CaseIterable {
    case first, second
    public var opponent: Self { self == .first ? .second : .first }
}

/// Only user decisions are saved on the card. Automatic results are derived
/// from the current cut and can never overwrite an edit.
public struct MatchCard: Equatable, Codable, Sendable {
    public enum Format: Int, Codable, Sendable, CaseIterable {
        case oneSet = 1, bestOfThree = 3, bestOfFive = 5
    }

    public enum Scoring: String, Codable, Sendable { case advantage, noAd }

    public struct Options: Equatable, Codable, Sendable {
        public var scoring = Scoring.advantage
        public var automatic = true
        public var trackedPlayer = MatchPlayer.first
        public var switchEnds = false
    }

    public enum Service: String, Codable, Sendable, CaseIterable {
        case firstFault = "First fault"
        case doubleFault = "Double fault"
        case letServe = "Service let"
    }

    public struct Result: Equatable, Codable, Sendable {
        public let winner: MatchPlayer?
        /// Position in this rally when the point was marked during playback.
        /// A result entered from the list instead appears just before the cut.
        let position: Double?
        /// Old scorecards only recorded a player or No Point.
        public fileprivate(set) var service: Service?
    }

    public var firstName = ""
    public var secondName = ""
    public var firstServer = MatchPlayer.first
    public var format = Format.bestOfThree
    public var tenPointDecider = false
    public private(set) var results: [Int: Result] = [:]
    // Optional on disk so 1.7 scorecards keep all their existing manual results.
    private var savedOptions: Options?
    private var cleared: Set<Int>?
    public var options: Options {
        get { savedOptions ?? Options() }
        set { savedOptions = newValue }
    }

    public init() {}

    /// A new match starts with the analyzed player as Player 1. If the
    /// opening serve was received, put the service marker on Player 2.
    public static func starting(with calls: [Int: RallyCall]) -> MatchCard {
        var card = MatchCard()
        if calls[0]?.service?.opponent == true { card.firstServer = .second }
        return card
    }

    public func name(_ player: MatchPlayer) -> String {
        let name = (player == .first ? firstName : secondName).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? (player == .first ? "Player 1" : "Player 2") : name
    }

    public mutating func record(_ winner: MatchPlayer?, for rally: Int, position: Double? = nil) {
        let fraction = position.map { min(1, max(0, $0)) } ?? results[rally]?.position
        cleared?.remove(rally)
        results[rally] = Result(winner: winner, position: fraction)
    }

    /// Resolve the receiver at playback time. Correcting a previous game
    /// can change who was serving here.
    public mutating func recordService(_ service: Service, for rally: Int, position: Double? = nil) {
        record(nil, for: rally, position: position)
        results[rally]?.service = service
    }

    /// Leave a disputed point unresolved, including after reopening the video.
    public mutating func clear(_ rally: Int) {
        results[rally] = nil
        if cleared == nil { cleared = [] }
        cleared?.insert(rally)
    }

    public func isCleared(_ rally: Int) -> Bool { cleared?.contains(rally) == true }

    public mutating func useAutomatic(_ rally: Int) {
        results[rally] = nil
        cleared?.remove(rally)
    }

    /// Map by the source movie, never by the new clip number. A trim is safe to
    /// carry across. Merges, splits and newly added rallies need a fresh decision.
    public func recut(from old: [ClosedRange<Double>], to new: [ClosedRange<Double>]) -> Self {
        var card = self
        card.results = [:]
        card.cleared = nil
        var i = 0
        for (j, clip) in new.enumerated() {
            while i < old.count && old[i].upperBound <= clip.lowerBound { i += 1 }
            guard i < old.count, old[i].lowerBound < clip.upperBound,
                  i + 1 == old.count || old[i + 1].lowerBound >= clip.upperBound,
                  j == 0 || new[j - 1].upperBound <= old[i].lowerBound,
                  j + 1 == new.count || new[j + 1].lowerBound >= old[i].upperBound else { continue }
            if isCleared(i) { card.clear(j); continue }
            guard let result = results[i] else { continue }
            let position = result.position.flatMap { fraction -> Double? in
                let t = old[i].lowerBound + fraction * (old[i].upperBound - old[i].lowerBound)
                return clip.contains(t) ? (t - clip.lowerBound) / (clip.upperBound - clip.lowerBound) : nil
            }
            card.record(result.winner, for: j, position: position)
            card.results[j]?.service = result.service
        }
        return card
    }
}

/// A tiebreak counts as one game when changing servers, irrespective of who served its last point.
public struct MatchScore: Equatable, Sendable {
    public struct Tally: Equatable, Sendable {
        private var first = 0, second = 0
        public subscript(_ player: MatchPlayer) -> Int {
            get { player == .first ? first : second }
            set { if player == .first { first = newValue } else { second = newValue } }
        }
        var total: Int { first + second }
        func won(by player: MatchPlayer, target: Int) -> Bool {
            self[player] >= target && self[player] - self[player.opponent] >= 2
        }
    }

    public struct FinishedSet: Equatable, Sendable {
        public let games: Tally
        public let winner: MatchPlayer
        public let tiebreak: Tally?
    }

    private let setsNeeded: Int
    private let tenPointDecider: Bool
    private let scoring: MatchCard.Scoring
    private var changeovers = 0
    fileprivate var gameServer: MatchPlayer
    public private(set) var completed: [FinishedSet] = []
    public private(set) var games = Tally()
    public private(set) var points = Tally()
    public private(set) var winner: MatchPlayer?
    public private(set) var unscored = 0
    public fileprivate(set) var secondServe = false
    public private(set) var doubleFaults = Tally()

    public init(_ card: MatchCard) {
        setsNeeded = card.format.rawValue / 2 + 1
        tenPointDecider = card.tenPointDecider
        scoring = card.options.scoring
        gameServer = card.firstServer
    }

    public var tiebreakTarget: Int? {
        guard games[.first] == 6, games[.second] == 6 else { return nil }
        return tenPointDecider && completed.count == 2 * (setsNeeded - 1) ? 10 : 7
    }

    public var server: MatchPlayer? {
        if winner != nil { return nil }
        // First point on one serve, then two serves at a time.
        if tiebreakTarget != nil && ((points.total + 1) / 2) % 2 == 1 { return gameServer.opponent }
        return gameServer
    }

    /// For fixed cameras that follow whoever is currently at one end.
    public var endsSwapped: Bool {
        (changeovers + (tiebreakTarget == nil ? 0 : points.total / 6)) % 2 == 1
    }

    public var decidingPoint: Bool {
        scoring == .noAd && tiebreakTarget == nil && points[.first] == 3 && points[.second] == 3
    }

    public func pointText(_ player: MatchPlayer) -> String {
        if winner != nil { return "" }
        let score = points[player], other = points[player.opponent]
        if tiebreakTarget != nil { return String(score) }
        if score >= 3 && other >= 3 {
            if score == other { return "40" }
            return score > other ? "AD" : "–"
        }
        return ["0", "15", "30", "40"][min(3, score)]
    }

    public mutating func award(_ player: MatchPlayer) {
        guard winner == nil else { return }
        secondServe = false
        let suddenDeath = decidingPoint
        points[player] += 1
        let target = tiebreakTarget
        guard suddenDeath || points.won(by: player, target: target ?? 4) else { return }
        let tiebreak = target == nil ? nil : points
        if tiebreak != nil { changeovers += (points.total - 1) / 6 }
        points = Tally()
        games[player] += 1
        if !games.total.isMultiple(of: 2) { changeovers += 1 }
        gameServer = gameServer.opponent
        if tiebreak != nil || games.won(by: player, target: 6) {
            completed.append(FinishedSet(games: games, winner: player, tiebreak: tiebreak))
            games = Tally()
            if completed.filter({ $0.winner == player }).count == setsNeeded { winner = player }
        }
    }

    fileprivate mutating func apply(_ result: MatchCard.Result?) {
        guard winner == nil else { return }
        if result?.service == .letServe { return }
        secondServe = result?.service == .firstFault
        guard let result else { unscored += 1; return }
        if result.service == .doubleFault, let server { doubleFaults[server] += 1 }
        if let player = result.winner { award(player) }
    }

    /// A short caption for important points. Test the next point with the same
    /// rules used to award it, including advantage and deciding tiebreaks.
    public var caption: String? {
        if secondServe { return "2nd serve" }
        if unscored > 0 { return "\(unscored) unscored" }
        if winner != nil { return "Final" }
        if decidingPoint { return "Deciding point" }
        for player in MatchPlayer.allCases {
            var next = self
            next.award(player)
            if next.winner != nil { return "Match point" }
            if next.completed.count > completed.count { return "Set point" }
            if next.games != games && player != server { return "Break point" }
        }
        if let target = tiebreakTarget { return "Tiebreak · \(target)" }
        if points[.first] >= 3 && points[.first] == points[.second] { return "Deuce" }
        return nil
    }
}

/// Precompute the scores once per edit. Seeking, looping or playing backwards
/// only changes which score is visible. No playback event can award a point.
public struct MatchTimeline: Sendable {
    public struct Rally: Identifiable, Sendable {
        public let id: Int
        public let start: Double
        public let end: Double
        public let before: MatchScore
        public let after: MatchScore
        public let reveal: Double
        public let result: MatchCard.Result?
        public let automatic: RallyCall?
        public let reviewNote: String?

        /// Allow sub-millisecond rounding when converting a paused frame to a
        /// fractional position and back, and when seeking to it in AVPlayer.
        public func hasRevealed(at time: Double) -> Bool { time + 0.0005 >= reveal }
        public func score(at time: Double) -> MatchScore {
            if hasRevealed(at: time) { return after }
            var visible = before
            if let fault = automatic?.firstFaultTime, time >= fault { visible.secondServe = true }
            if let live = automatic?.inPlayTime, time >= live { visible.secondServe = false }
            return visible
        }
        public func position(at time: Double) -> Double { (time - start) / max(0.001, end - start) }
    }

    public let card: MatchCard
    public let rallies: [Rally]
    public let total: MatchScore

    /// Playback and sharing use the saved movie's clock. Only a new cut made
    /// directly from a full recording needs its own boundaries.
    public init(card: MatchCard, report: AnalysisReport, cut: PlayCut? = nil, calls: [Int: RallyCall]) {
        self.init(card: card, breaks: cut?.breaks ?? report.settings.playBreaks ?? [],
                  duration: cut?.duration ?? report.video.duration, calls: calls)
    }

    /// Breaks are in the edited movie's clock, at the midpoint of each dissolve.
    public init(card: MatchCard, breaks: [Double], duration: Double, calls: [Int: RallyCall] = [:]) {
        self.card = card
        let starts = Self.starts(breaks: breaks, duration: duration)
        let options = card.options
        var score = MatchScore(card)
        var pending: RallyCall.ServeAttempt?
        rallies = starts.enumerated().map { i, start in
            let end = i + 1 < starts.count ? starts[i + 1] : max(start, duration)
            var before = score
            var result = card.results[i], automatic: RallyCall?, reviewNote: String?
            let tracked = options.switchEnds && score.endsSwapped ? options.trackedPlayer.opponent : options.trackedPlayer
            if options.automatic, result == nil, !card.isCleared(i), score.winner == nil,
               var call = calls[i], call.time >= start, call.time < end {
                // After a missed point the game count can lag the footage.
                // With a fixed player mapping we can still identify the
                // actual server. Never infer missing games or a changeover.
                if let service = call.service, score.unscored > 0,
                   !options.switchEnds, !score.secondServe, score.tiebreakTarget == nil,
                   (service.fromRight != nil || call.reason == .out || call.reason == .net || call.reason == .returnOut),
                   call.applies(to: score) {
                    score.gameServer = service.opponent ? tracked.opponent : tracked
                    before = score
                }
                if let service = call.service, (service.opponent ? tracked.opponent : tracked) != score.server {
                    reviewNote = "Check server or changeover"
                } else if score.secondServe && call.service?.twoAttempts == true {
                    reviewNote = "Check serve sequence"
                } else if score.secondServe, let pending, let next = call.service, !next.follows(pending) {
                    reviewNote = "Check gap or serving side"
                } else if !call.applies(to: score) {
                    reviewNote = "Check service box"
                } else {
                    if call.reason == .firstFault && score.secondServe { call.reason = .doubleFault }
                    switch call.reason {
                    case .firstFault:
                        result = MatchCard.Result(winner: nil, position: nil, service: .firstFault)
                    case .doubleFault:
                        result = MatchCard.Result(winner: nil, position: nil, service: .doubleFault)
                    default:
                        result = MatchCard.Result(winner: call.trackedWon ? tracked : tracked.opponent, position: nil)
                    }
                    automatic = call
                }
            }
            if let decision = result, decision.service == .doubleFault {
                result = MatchCard.Result(winner: score.server?.opponent, position: decision.position, service: .doubleFault)
            }
            if result?.service != .letServe { pending = result?.service == .firstFault ? automatic?.service : nil }
            score.apply(result)
            let length = end - start
            let reveal = result?.position.map { start + $0 * length } ?? automatic?.time ?? (end - min(0.7, length * 0.15))
            return Rally(id: i, start: start, end: end, before: before, after: score, reveal: reveal,
                         result: result, automatic: automatic, reviewNote: reviewNote)
        }
        total = score
    }

    static func starts(breaks: [Double], duration: Double) -> [Double] {
        var starts = [0.0]
        for t in breaks where t > starts[starts.count - 1] && t < duration { starts.append(t) }
        return starts
    }

    public func rally(at time: Double) -> Rally {
        var lo = 0, hi = rallies.count
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if rallies[mid].start <= time { lo = mid } else { hi = mid }
        }
        return rallies[lo]
    }
}
