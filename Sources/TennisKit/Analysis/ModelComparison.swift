import Foundation

/// What can be learned from somebody who plays well: the player's strokes of one kind next to theirs, measurement by
/// measurement. Lengths are compared in body heights, so it makes no difference who is taller.
public struct ModelComparison: Sendable {
    public struct Row: Sendable, Identifiable, Hashable {
        public var id: String { key.rawValue }
        public var key: MetricKey
        /// Averages over the strokes in which it could be measured; nil = in none.
        public var mine: Metric?
        public var theirs: Metric?
        /// How far the player is from the role model, in widths of the target range: + = more than they do.
        public var gap: Double?
        /// What to change to get closer, where that is worth it.
        public var advice: String?
        /// How much there is to gain.
        var weight = 0.0
    }

    public let type: StrokeType
    /// In the order in which things happen during the stroke.
    public let rows: [Row]

    /// - Parameters:
    ///   - mine: the player's strokes (only those of this type count).
    ///   - theirs: those of the role model.
    public init(_ type: StrokeType, mine: [StrokeResult], theirs: [StrokeResult]) {
        self.type = type
        let own = mine.filter { $0.type == type }, others = theirs.filter { $0.type == type }
        let order = KeyMoment.Kind.allCases
        let keys = MetricKey.allCases.filter { ![.handSpeed, .ballSpeed].contains($0) }
            .sorted { order.firstIndex(of: $0.moment(in: type))! < order.firstIndex(of: $1.moment(in: type))! }
        rows = keys.compactMap { key in
            var row = Row(key: key, mine: Self.average(key, of: own), theirs: Self.average(key, of: others))
            guard row.mine != nil || row.theirs != nil else { return nil }
            guard let a = row.mine, let b = row.theirs, key.unit != .boolean, let rubric = QualityScorer.rubric(key, for: type) else { return row }
            let gap = (a.value - b.value) / Self.width(of: rubric), score = a.score ?? 100
            row.gap = gap
            row.weight = rubric.weight * min(a.reliability, b.reliability)
            // Who misses the target gets there by copying whoever meets it better. Who meets it doesn't have to copy every
            // detail: only a difference as wide as the target itself is worth a word.
            let isOff = score < 85
            guard isOff ? (b.score ?? 0) > score + 5 : abs(gap) >= 1, let advice = gap < 0 ? rubric.tipLow : rubric.tipHigh else { return row }
            row.advice = advice
            row.weight *= isOff ? 0.5 + (100 - score) / 50 : 0.3 * min(2, abs(gap))
            return row
        }
    }

    /// Where copying the role model helps the most.
    public func lessons(limit: Int) -> [Row] {
        var said = Set<String>()
        return rows.filter { $0.advice != nil }.sorted { ($0.weight, $1.id) > ($1.weight, $0.id) }.filter { said.insert($0.advice!).inserted }.prefix(limit).map { $0 }
    }

    /// Where the two differ most although nothing has to change: a matter of style, or of how the ball came.
    public func differences(limit: Int) -> [Row] {
        rows.filter { $0.advice == nil && abs($0.gap ?? 0) >= 0.3 && ($0.mine?.score ?? 0) >= 85 }
            .sorted { ($0.weight * abs($0.gap!), $1.id) > ($1.weight * abs($1.gap!), $0.id) }.prefix(limit).map { $0 }
    }

    /// A measurement averaged over strokes of the same kind, and scored like a single one. Nil if the camera hardly showed it.
    /// - Parameter least: how trustworthy it has to be; nil = as usual.
    public static func average(_ key: MetricKey, of strokes: [StrokeResult], least: Double? = nil) -> Metric? {
        // The angle between shoulders and hips is uncertain in a single stroke, but not that much on average.
        let least = least ?? (key == .hipShoulderSeparation ? 0.2 : 0.4)
        let all = strokes.compactMap { $0.metric(key) }.filter { $0.reliability >= least && $0.value.isFinite }
        guard let first = strokes.first, let best = all.max(by: { $0.reliability < $1.reliability }) else { return nil }
        let value = middle(all)
        var out = Metric(key: key, value: value, reliability: best.reliability, idealLow: best.idealLow, idealHigh: best.idealHigh)
        if let rubric = QualityScorer.rubric(key, for: first.type) {
            let score = QualityScorer.score(value, rubric)
            out.score = score
            if score < 70 { out.tip = value < rubric.ideal.lowerBound ? rubric.tipLow : rubric.tipHigh }
        }
        return out
    }

    /// The average as it is told everywhere: with three or more, a single wrong one doesn't count.
    static func middle(_ all: [Metric]) -> Double {
        let total = all.reduce(0) { $0 + $1.reliability }, mean = all.reduce(0) { $0 + $1.value * $1.reliability } / max(1e-9, total)
        return all.count >= 3 ? Stats.median(all.map(\.value)) ?? mean : mean
    }

    private static func width(of r: QualityScorer.Rubric) -> Double {
        let ideal = r.ideal.upperBound - r.ideal.lowerBound
        if ideal.isFinite, ideal > 1e-6 { return ideal }
        let below = r.ideal.lowerBound - r.zeroLow, above = r.zeroHigh - r.ideal.upperBound
        return [below, above].filter { $0.isFinite && $0 > 1e-6 }.min() ?? 1
    }

    /// How well a stroke serves as an example: much of it could be measured, and the player is large in the picture and seen
    /// from head to foot all the way.
    public static func clarity(of stroke: StrokeResult, in report: AnalysisReport) -> Double {
        let near = report.timeline.filter { abs($0.t - stroke.contactTime) < 0.4 }.compactMap(\.skeleton)
        let heights = near.compactMap { s -> Double? in
            let ys = s.points.indices.filter { s.confidences[$0] > 0.2 }.map { s.points[$0].y }
            guard let low = ys.min(), let high = ys.max() else { return nil }
            return high - low
        }
        let size = (Stats.median(heights) ?? 0) / max(1, report.video.displayHeight)
        let body: [Joint] = [.nose, .leftWrist, .rightWrist, .leftKnee, .rightKnee, .leftAnkle, .rightAnkle]
        let edge = 0.01 * report.video.displayHeight, last = stroke.moment(.finish)?.time ?? stroke.endTime
        let whole = report.timeline.filter { $0.t >= stroke.contactTime - 0.8 && $0.t <= last }.compactMap(\.skeleton).map { s in
            Double(body.filter { s.confidences[$0.rawValue] > 0.2 && s.points[$0.rawValue].y > edge && s.points[$0.rawValue].y < report.video.displayHeight - edge }.count) / Double(body.count)
        }
        let known = report.settings.knownStrokes?.min { abs($0.time - stroke.contactTime) < abs($1.time - stroke.contactTime) }
        return (stroke.measuredShare ?? 0.5) * min(1, size / 0.4) * stroke.typeConfidence * pow(Stats.mean(whole) ?? 0, 2) * (known?.isUnclear == true ? 0.1 : 1)
    }
}
