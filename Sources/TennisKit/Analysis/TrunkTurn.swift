import Foundation

/// How far the shoulders (or hips) are turned away from facing the net, over the course of a stroke.
///
/// Seen from a known direction, the line from the left to the right shoulder looks as wide as the cosine of the angle
/// between it and the picture; on the way round it gets narrower, and wider again with left and right swapped. One picture
/// alone leaves two possible answers. The whole way from waiting for the ball to the follow-through does not: a body turns
/// smoothly, away from the net first and back to it for the hit. The turn that explains all pictures best that way is taken.
struct TrunkTurn {
    /// Turned towards the side the stroke is hit from, degrees: 0 = facing the net, 90 = side-on.
    let angles: [Double]
    /// How wide the shoulders look when seen square-on in this stroke, compared with the widest in the whole video. They look
    /// narrower with the arms reaching forward, and in a fast turn no picture may show the widest moment.
    let scale: Double
    /// For every moment, what it costs at least to be turned by each angle then, compared with the best answer: how badly the
    /// pictures as a whole fit that. (About the square of how many times the usual error it takes.)
    private let costs: [[Double]]
    private let first: Int, step: Double

    private static let least = -80.0, spacing = 4.0, count = 66           // −80 … 180 degrees
    private static let stepTime = 1.0 / 30
    private static let scales = [1.0, 0.94, 0.88, 0.82, 0.76]

    /// - Parameters:
    ///   - contact: the frame of the hit, inside `frames`.
    ///   - type: on a backhand the player is still more turned at the hit, and for a volley less before it.
    ///   - direction: +1 for turning to the player's right, −1 to the left.
    ///   - bearing: which way the camera looks at a place in the picture (see `ViewGeometry.bearing(x:)`).
    ///   - shoulders: for the hips, the turn of the shoulders, which they follow about half the way; nil measures the shoulders.
    init?(_ kin: Kinematics, frames: ClosedRange<Int>, contact: Int, type: StrokeType, direction: Double, bearing: (Double) -> Double?, following shoulders: TrunkTurn? = nil) {
        let left: Joint = shoulders == nil ? .leftShoulder : .leftHip, right: Joint = shoulders == nil ? .rightShoulder : .rightHip
        let full = (shoulders == nil ? kin.trueShoulderWidth : kin.trueHipWidth) * BodyModel.torsoRatio
        let step = max(1, kin.sampleRate * Self.stepTime)
        (first, self.step) = (frames.lowerBound, step)
        let steps = Int(Double(frames.count - 1) / step) + 1
        guard steps >= 6, full > 0 else { return nil }
        let frame = (0..<steps).map { min(frames.upperBound, frames.lowerBound + Int((Double($0) * step).rounded())) }

        // How wide the line looks, −1 … 1, and from where it is seen.
        let seen = frame.map { f -> (width: Double, bearing: Double, weight: Double)? in
            guard let a = kin.series.point(left, f), let b = kin.series.point(right, f), kin.heightPx[f] > 1, let from = bearing((a.x + b.x) / 2) else { return nil }
            let isSeen = kin.series.rawConfidence[left.rawValue][f] > 0 && kin.series.rawConfidence[right.rawValue][f] > 0
            return (((b.x - a.x) / kin.heightPx[f] / full).clamped(to: -1...1), Angle.radians(from * direction), isSeen ? 1 : 0.2)
        }
        guard seen.compactMap({ $0 }).count * 2 > steps else { return nil }

        // What an angle costs: not fitting the picture, and, much less, being unusual at that moment of a stroke.
        let backhand = type == .backhand || type == .backhandVolley
        let moments = frame.map { Double($0 - contact) / kin.sampleRate }
        let turned = (0..<Self.count).map { Self.least + Double($0) * Self.spacing }
        func unusual(_ k: Int, _ angle: Double) -> Double {
            func off(_ usual: Double, _ spread: Double) -> Double { let d = (angle - usual) / spread; return 0.3 * d * d }
            if let shoulders { return off(0.55 * shoulders.angle(at: frame[k]), 30) }
            switch moments[k] {
            case ..<(-0.5): return angle < -5 ? off(-5, 25) : angle > 110 ? off(110, 20) : 0
            case ..<(-0.15): return off(type.isVolley ? 45 : 75, 35)
            case ..<0.08: return off(backhand ? 45 : 20, 35)
            default: return off(backhand ? 20 : -15, 40)
            }
        }
        let usual = (0..<steps).map { k in turned.map { unusual(k, $0) } }
        func price(_ scale: Double) -> [[Double]] {
            (0..<steps).map { k in
                guard let s = seen[k] else { return usual[k] }
                return turned.indices.map { a in
                    let off = (s.width - scale * cos(Angle.radians(turned[a]) - s.bearing)) / 0.1
                    return usual[k][a] + s.weight * min(12, off * off)
                }
            }
        }

        let ways = Ways(jerks: moments.map { $0 > -0.35 && $0 < 0.1 ? 0.2 : 0.5 }, step: step / kin.sampleRate)      // the swing itself is fast
        let widest = min(1, kin.widestShoulders / kin.trueShoulderWidth)
        let tries = (shoulders.map { [$0.scale] } ?? Self.scales).compactMap { scale in
            ways.cheapest(price(scale)).map { (scale: scale, way: $0.way, total: $0.total + pow(max(0, widest - scale) / 0.08, 2)) }
        }
        guard let best = tries.min(by: { $0.total < $1.total }) else { return nil }
        scale = best.scale
        if shoulders == nil {
            let all = tries.map { t in ways.costs(price(t.scale)).map { $0.map { $0 + t.total - best.total } } }
            costs = (0..<steps).map { k in turned.indices.map { a in all.map { $0[k][a] }.min()! } }
        } else { costs = [] }
        let way = best.way.map { turned[$0] }
        // Within its two possible answers the picture is more exact than the grid.
        angles = way.indices.map { k in
            guard let s = seen[k], s.weight == 1 else { return way[k] }
            let off = Angle.degrees(acos((s.width / best.scale).clamped(to: -1...1))), middle = Angle.degrees(s.bearing)
            let near = [middle + off, middle - off, middle + off - 360, middle - off + 360].min { abs($0 - way[k]) < abs($1 - way[k]) }!
            return way[k] + (near - way[k]).clamped(to: -Self.spacing...Self.spacing)
        }
    }

    func angle(at frame: Int) -> Double { angles[index(frame)] }

    /// How badly it fits the pictures to have been turned at least this far at some moment of the range (0 = as well as the best answer).
    func cost(ofReaching angle: Double, in range: ClosedRange<Int>) -> Double {
        let from = max(0, Int(((angle - Self.least) / Self.spacing).rounded(.up)))
        guard from < Self.count, !costs.isEmpty else { return .infinity }
        return (index(range.lowerBound)...index(range.upperBound)).map { costs[$0][from...].min()! }.min()!
    }

    private func index(_ frame: Int) -> Int { Int((Double(frame - first) / step).rounded()).clamped(to: 0...(angles.count - 1)) }

    /// The ways through all angles and turning speeds, from the first moment to the last.
    private struct Ways {
        /// For every moment, how unlikely it is that the turning speed changes there.
        private let jerks: [Double]
        /// Spacings per step: the fastest turn (840 degrees a second) and the greatest change of it from one step to the next.
        private let fastest: Int, change: Int
        private let effort: Double
        private var speeds: Int { 2 * fastest + 1 }

        /// - Parameter step: the time from one moment to the next, s.
        init(jerks: [Double], step: Double) {
            // The same turn costs the same however many pictures a second there are.
            let longer = step / TrunkTurn.stepTime
            self.jerks = jerks.map { $0 / pow(longer, 3) }
            effort = 0.01 / longer
            fastest = max(3, Int((7 * longer).rounded()))
            change = max(2, Int((3 * longer * longer).rounded()))
        }

        /// One step on: what every state costs, coming from the cheapest state before it.
        private func onward(_ total: [Double], to k: Int, _ price: [Double]) -> (total: [Double], from: [Int32]) {
            let speeds = speeds, jerk = jerks[k]
            var next = [Double](repeating: .infinity, count: total.count), from = [Int32](repeating: -1, count: total.count)
            for a in 0..<TrunkTurn.count {
                for v in 0..<speeds {
                    let turning = v - fastest, before = a - turning
                    guard before >= 0, before < TrunkTurn.count else { continue }
                    let here = price[a] + effort * Double(turning * turning)
                    for u in max(0, v - change)...min(speeds - 1, v + change) {
                        let more = Double(v - u), c = total[before * speeds + u] + jerk * more * more + here
                        if c < next[a * speeds + v] { next[a * speeds + v] = c; from[a * speeds + v] = Int32(before * speeds + u) }
                    }
                }
            }
            return (next, from)
        }

        private func start(_ price: [Double]) -> [Double] {
            (0..<TrunkTurn.count * speeds).map { state in
                let angle = TrunkTurn.least + Double(state / speeds) * TrunkTurn.spacing
                return price[state / speeds] + pow((angle - 25) / 45, 2) + 10 * effort * pow(Double(state % speeds - fastest), 2)
            }
        }

        func cheapest(_ prices: [[Double]]) -> (total: Double, way: [Int])? {
            var total = start(prices[0]), from: [[Int32]] = []
            for k in 1..<prices.count { let next = onward(total, to: k, prices[k]); total = next.total; from.append(next.from) }
            guard var state = total.indices.min(by: { total[$0] < total[$1] }), total[state].isFinite else { return nil }
            let cost = total[state]
            var way = [Int](repeating: 0, count: prices.count)
            for k in stride(from: prices.count - 1, through: 0, by: -1) {
                way[k] = state / speeds
                if k > 0 { state = Int(from[k - 1][state]) }
            }
            return (cost, way)
        }

        /// For every moment and angle, how much more than the cheapest way the cheapest one through that angle costs.
        func costs(_ prices: [[Double]]) -> [[Double]] {
            let speeds = speeds, n = prices.count
            var before = [start(prices[0])]
            for k in 1..<n { before.append(onward(before[k - 1], to: k, prices[k]).total) }
            let best = before[n - 1].min()!
            var after = [Double](repeating: 0, count: before[0].count), result = [[Double]](repeating: [], count: n)
            for k in stride(from: n - 1, through: 0, by: -1) {
                result[k] = (0..<TrunkTurn.count).map { a in (0..<speeds).map { before[k][a * speeds + $0] + after[a * speeds + $0] }.min()! - best }
                guard k > 0 else { break }
                var back = [Double](repeating: .infinity, count: after.count)
                for a in 0..<TrunkTurn.count {
                    for u in 0..<speeds {
                        for v in max(0, u - change)...min(speeds - 1, u + change) {
                            let turning = v - fastest, to = a + turning
                            guard to >= 0, to < TrunkTurn.count else { continue }
                            let more = Double(v - u)
                            let c = after[to * speeds + v] + jerks[k] * more * more + effort * Double(turning * turning) + prices[k][to]
                            if c < back[a * speeds + u] { back[a * speeds + u] = c }
                        }
                    }
                }
                after = back
            }
            return result
        }
    }
}
