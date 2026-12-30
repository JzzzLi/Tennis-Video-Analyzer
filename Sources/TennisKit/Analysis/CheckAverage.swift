import Foundation

/// One of the things that are checked in every stroke of a kind, averaged over several of them. Nothing is left out: what couldn't be
/// measured is there with the reason.
public struct CheckAverage: Sendable, Hashable, Identifiable {
    public var id: String { key.rawValue }
    public var key: MetricKey
    /// The average, scored like a single stroke. Nil = it couldn't be measured in any of them.
    public var metric: Metric?
    /// In how many strokes it could be measured, and out of how many.
    public var measured: Int
    public var strokes: Int
    /// For what is there or not, like a split step: in how many strokes it was.
    public var times: Int?
    /// Why it is missing in the others: the most frequent reason.
    public var reason: Unmeasured?

    /// Everything that is checked in a kind of stroke, in the order in which it happens.
    /// - Parameter strokes: of any kind; only those of this one count.
    public static func all(_ type: StrokeType, of strokes: [StrokeResult]) -> [CheckAverage] {
        let own = strokes.filter { $0.type == type }, order = KeyMoment.Kind.allCases
        guard !own.isEmpty else { return [] }
        return MetricKey.allCases.filter { ![.handSpeed, .ballSpeed].contains($0) }
            .enumerated().sorted { a, b in
                let x = order.firstIndex(of: a.element.moment(in: type)) ?? 0, y = order.firstIndex(of: b.element.moment(in: type)) ?? 0
                return x != y ? x < y : a.offset < b.offset
            }
            .compactMap { _, key in
                let seen = own.compactMap { $0.metric(key) }.filter { $0.value.isFinite }
                let missing = own.compactMap { $0.unmeasured?.first { $0.key == key } }
                guard !seen.isEmpty || !missing.isEmpty else { return nil }
                var out = CheckAverage(key: key, metric: ModelComparison.average(key, of: own, least: 0), measured: seen.count, strokes: own.count,
                                       reason: Dictionary(grouping: missing) { $0 }.max { ($0.value.count, $1.key.reason.rawValue) < ($1.value.count, $0.key.reason.rawValue) }?.key)
                if key.unit == .boolean {
                    let times = seen.filter { $0.value >= 0.5 }.count
                    out.times = times
                    // More than one in three without it is a habit to work on.
                    if let rubric = QualityScorer.rubric(key, for: type), let share = Stats.mean(seen.map { $0.value >= 0.5 ? 1 : 0 }) {
                        out.metric?.value = share
                        out.metric?.score = QualityScorer.score(share >= 2.0 / 3 ? 1 : share - 0.5, rubric)
                    }
                }
                return out
            }
    }
}
