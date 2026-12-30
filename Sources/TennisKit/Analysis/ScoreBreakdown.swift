import Foundation

/// An explanation of the recorded rating, in points out of 100. A camera limitation
/// never becomes a technique fault, even when it determines the final rating.
public struct ScoreBreakdown: Sendable {
    public enum Cause: String, Sendable {
        case visibility, classification, unknownLanding, likelyMiss

        public var title: String {
            switch self {
            case .visibility: return "Limited view"
            case .classification: return "Uncertain stroke type"
            case .unknownLanding: return "Unconfirmed landing"
            case .likelyMiss: return "Likely miss"
            }
        }
    }

    public struct Limit: Sendable {
        public let cause: Cause
        public let explanation: String
        public let value: Double
        public let rule: String?
    }

    public struct Phase: Identifiable, Sendable {
        public var id: ScoreCategory { category }
        public let category: ScoreCategory
        public let score: Double?
        /// This phase's share of the total technique shortfall, rounded for display.
        public let pointsLost: Int
        public let checks: [Metric]
        public let missing: [MetricKey]

        /// The costliest measured issue, or a clear success if the phase met its targets.
        public var example: Metric? { checks.first }
    }

    public let technique: Double?
    public let rating: Double
    public let phases: [Phase]
    public let limit: Limit?

    public var limitedPoints: Int {
        guard let technique else { return 0 }
        return max(0, Int(technique.rounded()) - Int(rating.rounded()))
    }

    /// A positive example must have actually met the target. A relative best might still be poor.
    public var strength: Metric? {
        phases.sorted { ($0.score ?? 0) > ($1.score ?? 0) }
            .flatMap(\.checks).first { $0.score == 100 && !$0.isRough && $0.reliability >= 0.5 }
    }

    public var priority: Metric? {
        phases.sorted { $0.pointsLost > $1.pointsLost }.filter { $0.pointsLost > 0 }
            .flatMap(\.checks).first { ($0.score ?? 100) < 97 && !$0.isRough && $0.reliability >= 0.5 }
    }
}

extension QualityScorer {
    /// The scorer and the explanation share the same camera weights and phase calculation.
    struct Technique {
        struct Loss {
            var weight = 0.0
            var squared = 0.0
            var shortfall: Double { weight > 0 ? sqrt(squared / weight) : 0 }
            mutating func add(_ metric: Metric, _ rubric: Rubric) {
                guard let score = metric.score else { return }
                let w = rubric.weight * metric.reliability
                weight += w
                squared += (100 - score) * (100 - score) * w
            }
        }

        var all = Loss()
        var phases: [ScoreCategory: Loss] = [:]
        var categories: [CategoryScore] {
            ScoreCategory.allCases.compactMap { key in
                guard let loss = phases[key] else { return nil }
                return CategoryScore(category: key, score: 100 - loss.shortfall)
            }
        }
        var score: Double {
            guard all.weight > 0 else { return 0 }
            let weakest = phases.values.map(\.shortfall).max() ?? 0
            return max(0, 0.75 * (100 - all.shortfall) + 0.25 * (100 - weakest))
        }

        init(_ metrics: [Metric], type: StrokeType) {
            for m in metrics where m.score != nil && m.reliability >= 0.3 {
                guard let r = rubric(m.key, for: type) else { continue }
                all.add(m, r)
                phases[r.category, default: Loss()].add(m, r)
            }
        }

        /// Allocate the RMS shortfall in proportion to each phase's squared error,
        /// then split the weakest-phase component across any ties. Largest remainders
        /// keep the displayed whole points consistent with the displayed technique score.
        var deductions: [ScoreCategory: Int] {
            guard all.squared > 0, let worst = phases.values.map(\.shortfall).max() else { return [:] }
            let ties = Double(phases.values.filter { $0.shortfall == worst }.count)
            let exact = phases.mapValues { loss in
                0.75 * all.shortfall * loss.squared / all.squared + (loss.shortfall == worst ? 0.25 * worst / ties : 0)
            }
            var result = exact.mapValues { Int($0) }
            let remaining = 100 - Int(score.rounded()) - result.values.reduce(0, +)
            let ranked = ScoreCategory.allCases.filter { exact[$0] != nil }.sorted {
                (exact[$0] ?? 0).truncatingRemainder(dividingBy: 1) > (exact[$1] ?? 0).truncatingRemainder(dividingBy: 1)
            }
            for key in ranked.prefix(max(0, remaining)) { result[key, default: 0] += 1 }
            return result
        }
    }

    /// Some targets used to hide an upper bound even though the score fell above it.
    /// Show the same ends of the range that the scoring function actually uses.
    static func setTarget(_ metric: inout Metric, rubric: Rubric) {
        metric.idealLow = rubric.zeroLow.isFinite ? rubric.ideal.lowerBound : nil
        metric.idealHigh = rubric.zeroHigh.isFinite && metric.key.unit != .boolean ? rubric.ideal.upperBound : nil
    }

    static func breakdown(_ stroke: StrokeResult, view: CameraView, playContinued: Bool) -> ScoreBreakdown {
        let t = Technique(stroke.metrics, type: stroke.type)
        let costs = t.deductions
        let scored = stroke.metrics.filter { $0.reliability >= 0.3 && $0.score != nil }
        let present = Set(scored.map(\.key))
        var missing: [ScoreCategory: [MetricKey]] = [:]
        for key in MetricKey.allCases where !present.contains(key) {
            guard let rubric = rubric(key, for: stroke.type), reliability(key, view: view, type: stroke.type) >= 0.3 else { continue }
            if stroke.type == .serve && (key == .contactHeight || (key == .ballContactHeight && present.contains(.contactHeight))) { continue }
            missing[rubric.category, default: []].append(key)
        }
        let groups = Dictionary(grouping: scored) { rubric($0.key, for: stroke.type)?.category }
        let phases = ScoreCategory.allCases.compactMap { key -> ScoreBreakdown.Phase? in
            let checks = groups[key] ?? [], absent = missing[key] ?? []
            guard !checks.isEmpty || !absent.isEmpty else { return nil }
            func importance(_ m: Metric) -> (Double, Double) {
                let weight = (rubric(m.key, for: stroke.type)?.weight ?? 0) * m.reliability
                return (weight * pow(100 - (m.score ?? 100), 2), weight)
            }
            let ordered = checks.sorted { importance($0) > importance($1) }
            return .init(category: key, score: t.phases[key].map { 100 - $0.shortfall },
                         pointsLost: costs[key] ?? 0, checks: ordered, missing: absent)
        }
        let limit = ratingLimit(stroke, playContinued: playContinued)
        let applied = limit.flatMap { $0.value.rounded() == stroke.score.rounded() && t.score.rounded() > stroke.score.rounded() ? $0 : nil }
        return ScoreBreakdown(technique: t.all.weight > 0 ? t.score : nil, rating: stroke.score, phases: phases, limit: applied)
    }
}

extension AnalysisReport {
    public func scoreBreakdown(for stroke: StrokeResult) -> ScoreBreakdown {
        let i = strokes.firstIndex { $0.id == stroke.id }
        let continued = i.map { QualityScorer.playContinued(after: $0, in: strokes, settings: settings) } ?? false
        return QualityScorer.breakdown(stroke, view: cameraView, playContinued: continued)
    }

    public struct ScoreSummary: Sendable {
        public var technique: Double?
        public var evidenceCount = 0
        public var missCount = 0
        public var unmeasuredCount = 0
    }

    public var scoreSummary: ScoreSummary {
        var result = ScoreSummary()
        var sum = 0.0
        for (i, stroke) in strokes.enumerated() {
            let t = QualityScorer.Technique(stroke.metrics, type: stroke.type)
            guard t.all.weight > 0 else { result.unmeasuredCount += 1; continue }
            sum += t.score
            guard t.score.rounded() > stroke.score.rounded() else { continue }
            let continued = QualityScorer.playContinued(after: i, in: strokes, settings: settings)
            guard let limit = QualityScorer.ratingLimit(stroke, playContinued: continued),
                  limit.value.rounded() == stroke.score.rounded() else { continue }
            if limit.cause == .likelyMiss { result.missCount += 1 } else { result.evidenceCount += 1 }
        }
        let n = strokes.count - result.unmeasuredCount
        result.technique = n == 0 ? nil : sum / Double(n)
        return result
    }
}
