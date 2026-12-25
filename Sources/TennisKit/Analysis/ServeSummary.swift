import Foundation

/// What the serves of a session have in common: averages, the best one, and how alike they are.
/// Worked out from the strokes whenever it is needed, so it is not part of the saved report.
public struct ServeSummary: Sendable {

    /// How alike the serves are in one respect.
    public struct Spread: Sendable, Identifiable {
        public struct Value: Sendable, Hashable, Identifiable {
            /// The stroke's id.
            public var id: Int
            public var value: Double
        }
        public var id: String { key.rawValue }
        public var key: MetricKey
        /// Each serve's value, in the order they were hit.
        public var values: [Value]
        public var average: Double
        /// Standard deviation.
        public var deviation: Double
        /// 100 = as alike as serves get, 0 = all over the place.
        public var steadiness: Double
        /// How far from the average a drawing of the values should reach, so that steady looks steady.
        public var reach: Double
    }

    public var serves: [StrokeResult]
    public var averageScore: Double
    public var best: StrokeResult
    public var averageSpeed: Double?
    public var topSpeed: Double?
    /// Serves whose bounce was seen on a calibrated court, and how many of them were in.
    public var landingsKnown: Int
    public var landingsIn: Int
    /// What should be the same on every serve, where at least three serves show it.
    public var spreads: [Spread]
    /// 0–100, the average of the spreads.
    public var steadiness: Double?

    /// Nil if there are no serves among the strokes.
    public init?(_ strokes: [StrokeResult]) {
        serves = strokes.filter { $0.type == .serve }
        guard let best = serves.max(by: { $0.score < $1.score }) else { return nil }
        self.best = best
        averageScore = serves.map(\.score).reduce(0, +) / Double(serves.count)
        let speeds = serves.compactMap(\.ballSpeed)
        averageSpeed = Stats.mean(speeds)
        topSpeed = speeds.max()
        let landings = serves.compactMap { $0.serve?.landedIn }
        landingsKnown = landings.count
        landingsIn = landings.filter { $0 }.count
        spreads = Self.limits.compactMap { [serves] key, tight, loose in Self.spread(key, serves, tight: tight, loose: loose) }
        // The hand's height stands in for the ball's where the ball was not seen.
        if spreads.contains(where: { $0.key == .ballContactHeight }) { spreads.removeAll { $0.key == .contactHeight } }
        steadiness = Stats.mean(spreads.map(\.steadiness))
    }

    /// What good servers repeat, with the spread (standard deviation) that counts as steady and the one that counts
    /// as all over the place: body heights, seconds, or for speeds a share of the average. These limits are this
    /// app's own judgement; what the camera adds in scatter is allowed for in the first one.
    private static let limits: [(MetricKey, tight: Double, loose: Double)] = [
        (.tossPeak, 0.030, 0.16), (.tossTime, 0.030, 0.18),
        (.tossInFront, 0.035, 0.18), (.tossSide, 0.035, 0.18),
        (.ballContactHeight, 0.020, 0.09), (.contactHeight, 0.020, 0.09),
        (.driveTime, 0.035, 0.18), (.ballSpeed, 0.05, 0.22),
    ]

    private static func spread(_ key: MetricKey, _ serves: [StrokeResult], tight: Double, loose: Double) -> Spread? {
        let values = serves.compactMap { s in s.metric(key).map { Spread.Value(id: s.id, value: $0.value) } }
        guard values.count >= 3, let mean = Stats.mean(values.map(\.value)), let sd = Stats.standardDeviation(values.map(\.value)) else { return nil }
        let size = key == .ballSpeed ? sd / max(1, mean) : sd
        let furthest = values.map { abs($0.value - mean) }.max() ?? 0
        return Spread(key: key, values: values, average: mean, deviation: sd,
                      steadiness: 100 * (1 - ((size - tight) / (loose - tight)).clamped(to: 0...1)),
                      reach: max(1.1 * furthest, 1.6 * loose * (key == .ballSpeed ? max(1, mean) : 1)))
    }

    /// In words, for a steadiness of 0–100.
    public static func word(for steadiness: Double) -> String {
        switch steadiness {
        case 75...: return "Steady"
        case 45..<75: return "Fairly steady"
        default: return "Varies a lot"
        }
    }

    // MARK: Rhythm

    /// When things happen in one serve, in real seconds before the hit.
    public struct Rhythm: Sendable, Hashable {
        /// The ball leaves the hand, and turns around at the top.
        public var release: Double?
        public var ballPeak: Double?
        /// Deepest knee bend.
        public var load: Double
        /// The racket hand at its lowest behind the back.
        public var drop: Double?
        public init(release: Double?, ballPeak: Double?, load: Double, drop: Double?) {
            self.release = release; self.ballPeak = ballPeak; self.load = load; self.drop = drop
        }
    }

    /// - Parameter slowMotion: how many times slower than real life the video plays.
    public static func rhythm(of stroke: StrokeResult, slowMotion: Double) -> Rhythm? {
        guard let serve = stroke.serve else { return nil }
        let factor = max(1, slowMotion)
        func before(_ t: Double?) -> Double? { t.map { max(0, (stroke.contactTime - $0) / factor) } }
        return Rhythm(release: before(serve.releaseTime), ballPeak: before(serve.ballPeakTime), load: before(serve.trophyTime) ?? 0, drop: before(serve.dropTime))
    }

    /// Professionals: the ball is let go 0.96–1.01 s before the hit and falls 62 cm (Reid, Whiteside & Elliott 2011),
    /// which takes 0.35 s; the legs start to push about 0.36 s before the hit.
    public static let professionalRhythm = Rhythm(release: 0.98, ballPeak: 0.35, load: 0.36, drop: nil)
    /// What professionals do, in body heights (they were 1.83 m tall): highest point of the toss, height of the hit,
    /// and on first serves how far in front of the front foot and to its hitting side (minus = tossing side) they hit.
    public static let professionalToss = (peak: 1.84, contact: 1.50, ahead: 0.33, side: -0.085)

    /// The average rhythm of several serves; nil if there are fewer than two.
    public static func averageRhythm(_ all: [Rhythm]) -> Rhythm? {
        guard all.count >= 2, let load = Stats.mean(all.map(\.load)) else { return nil }
        // An average of a few of them would not line up with the others.
        func mean(_ v: [Double]) -> Double? { v.count * 2 >= all.count ? Stats.mean(v) : nil }
        return Rhythm(release: mean(all.compactMap(\.release)), ballPeak: mean(all.compactMap(\.ballPeak)), load: load, drop: mean(all.compactMap(\.drop)))
    }
}
