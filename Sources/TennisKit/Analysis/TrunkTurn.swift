import Foundation

/// How far shoulders and hips are turned away from facing the net before a groundstroke or volley is hit.
///
/// No single picture tells that for certain. So three things are weighed at every moment:
///  * how wide the line between the shoulders looks. From the side it looks the same at 40° as at 140°: that alone once made
///    backs that were turned right round pass for hardly turned ones;
///  * how the body lies in space, from close looks at some of the pictures (`BodyLook`). On a back that hides its arms they
///    show how far it is turned from the camera, but hardly to which side;
///  * where elbows and hands are. An arm is only so long, and reaches neither through the body nor far behind the back.
/// And a body turns smoothly: away from the net first, and back to it for the hit. All ways through the angles are compared by
/// how well they explain everything seen. That gives the answer, and also how far it can be trusted.
struct TrunkTurn {
    struct Answer {
        /// 0 = facing the net, 90 = side-on, beyond that the back starts to show to the net.
        var angle: Double
        /// By how much it may well be off, degrees.
        var error: Double
    }
    /// The furthest the shoulders are turned, for a moment at least.
    let shoulders: Answer
    /// The hips at that moment.
    let hips: Answer?
    /// The picture that shows it.
    let frame: Int
    /// The turn of the shoulders all along, for the frames it was looked at.
    let way: [(frame: Int, angle: Double)]

    private static let least = -60.0, spacing = 4.0, count = 61           // −60 … 180 degrees
    private static let stepTime = 1.0 / 15
    private static let angles = (0..<count).map { least + Double($0) * spacing }

    // How much each thing weighs. Tuned on real strokes whose turn was read from the pictures, and on simulated ones that turn
    // anything from 45 to 130 degrees.
    /// The turn players usually reach, how far others are from it, and how much that counts.
    private static let usual = 100.0, usualSpread = 50.0, usualWeight = 0.5
    /// By how much a line of the trunk looks wider or narrower than it is, as a share of its width, and how much that counts.
    private static let wider = 0.12, narrower = 0.75, widthWeight = 0.6
    private static let lookWeight = 1.6, armWeight = 0.15
    /// How far close looks are off, degrees, on a back and on a chest.
    private static let backSpread = 16.0, chestSpread = 15.0
    /// What it costs that a close look has the wrong side of the body nearer to the camera, and either side on a back that has
    /// turned past it.
    private static let wrongSide = 3.0, pastCamera = 0.04
    /// Nearer to square than this, degrees, the side is hard to tell: on a back and on a chest.
    private static let clearBack = 12.0, clearChest = 90.0

    /// - Parameters:
    ///   - contact: the frame of the hit, inside `frames`.
    ///   - frames: nothing outside belongs to the stroke.
    ///   - type: on a backhand the player is still more turned at the hit, and for a volley less before it.
    ///   - twoHanded: both hands stay on the racket until the hit, not only while it goes back.
    ///   - direction: +1 for turning to the player's right, −1 to the left.
    ///   - bearing: which way the camera looks at a place in the picture (see `ViewGeometry.bearing(x:)`).
    ///   - looks: what close looks at some of the pictures showed.
    init?(_ kin: Kinematics, contact: Int, frames: ClosedRange<Int>, type: StrokeType, twoHanded: Bool, direction: Double,
          bearing: (Double) -> Double?, looks: [BodyLook]) {
        let step = max(1, kin.sampleRate * Self.stepTime), fs = kin.sampleRate
        let before = Int(Double(contact - max(frames.lowerBound, contact - Int(1.4 * fs))) / step), after = Int(Double(min(frames.upperBound, contact + Int(0.3 * fs)) - contact) / step)
        guard before >= 6, after >= 0, kin.trueShoulderWidth > 0, kin.trueHipWidth > 0 else { return nil }
        let frame = (-before...after).map { (contact + Int((Double($0) * step).rounded())).clamped(to: frames) }
        let moments = frame.map { Double($0 - contact) / fs }

        // From where the player is seen, and how the shoulders would lie to the camera (0 = its back squarely) at every angle.
        let from = frame.map { f -> Double? in
            guard kin.heightPx[f] > 1, let x = (kin.series.point(.neck, f) ?? kin.series.point(.root, f))?.x else { return nil }
            return bearing(x)
        }
        guard from.compactMap({ $0 }).count * 2 > frame.count else { return nil }
        let facing = from.map { b in b.map { b in Self.angles.map { Self.wrapped(direction * $0 - b) } } }
        let near = frame.map { f in looks.filter { abs(Double($0.frame - f)) <= 0.75 * step } }

        // The shoulders.
        let backhand = type == .backhand || type == .backhandVolley
        let handsUntil = twoHanded ? -0.1 : -0.3
        var prices = [[Double]](repeating: [], count: frame.count)
        for k in frame.indices {
            var price = Self.angles.map { Self.usualWeight * Self.unusual($0, at: moments[k], backhand: backhand, volley: type.isVolley) }
            if let phi = facing[k] {
                Self.add(&price, Self.width(kin, frame[k], .leftShoulder, .rightShoulder, full: kin.trueShoulderWidth), phi)
                Self.add(&price, near[k].compactMap { l in l.shoulders.map { Seen(phi: $0) } }, phi)
                if moments[k] < -0.02 {
                    Self.add(&price, Arms(kin, frame[k], holdingTogether: backhand && moments[k] < handsUntil), phi)
                }
            }
            prices[k] = price
        }
        let ways = Ways(jerks: moments.map { $0 > -0.35 && $0 < 0.12 ? 0.05 : 0.12 }, step: step / fs, stepTime: Self.stepTime)      // the swing itself is fast
        guard let last = moments.lastIndex(where: { $0 < 0.05 }) else { return nil }
        // How well every possible largest turn can explain it all.
        let tops = stride(from: Self.index(of: -8), through: Self.index(of: 172), by: 2).map { $0 }
        let costs = tops.map { ways.cost(prices, reaching: $0, until: last) }
        guard let most = Self.weighed(costs, tops.map { Self.angles[$0] }) else { return nil }
        guard let best = ways.way(prices, reaching: Self.index(of: most.angle), until: last) else { return nil }
        let turn = best.map { Self.angles[$0] }
        shoulders = most
        way = zip(frame, turn).map { ($0, $1) }
        // It is held for a moment: the middle of it.
        let top = turn[...last].max()!, held = turn.indices.filter { $0 <= last && turn[$0] == top }
        let there = held.last { $0 - held[0] < held.count } ?? held[0], middle = (held[0] + there) / 2
        self.frame = frame[middle]

        // The hips follow the shoulders about three quarters of the way, and never go much further.
        var hipPrices = [[Double]](repeating: [], count: frame.count)
        for k in frame.indices {
            let s = turn[k]
            var price = Self.angles.map { a -> Double in
                let off = (a - 0.75 * s) / 30, beyond = max(0, a - s - 12) / 12
                return 0.3 * off * off + beyond * beyond
            }
            if let phi = facing[k], let b = from[k] {
                Self.add(&price, Self.width(kin, frame[k], .leftHip, .rightHip, full: kin.trueHipWidth), phi)
                // A look that has the shoulders the wrong way round has the hips the wrong way round as well. But the nearer the shoulders
                // are to square to the camera, the less is it known whether it has.
                let real = Self.wrapped(direction * s - b), known = ((min(abs(real), 180 - abs(real)) - 15) / 25).clamped(to: 0...1)
                let seen = near[k].compactMap { l -> Seen? in
                    guard let hips = l.hips else { return nil }
                    let isWrong = l.shoulders.map { abs(Self.wrapped(real - $0)) > abs(Self.wrapped(real + $0)) + 1 } ?? false
                    return Seen(phi: hips, weight: isWrong ? 1 - 0.7 * known : 1, side: (right: isWrong ? 1.5 * known : 0, wrong: isWrong ? 0 : 1.5 * known))
                }
                Self.add(&price, seen, phi)
            }
            hipPrices[k] = price
        }
        hips = Self.weighed(ways.costs(hipPrices, at: middle), Self.angles)
    }

    /// The turn of the shoulders at a frame.
    func angle(at frame: Int) -> Double { way.min { abs($0.frame - frame) < abs($1.frame - frame) }?.angle ?? .nan }

    // MARK: What an angle costs

    private static func index(of angle: Double) -> Int { Int(((angle - least) / spacing).rounded()).clamped(to: 0...(count - 1)) }
    private static func wrapped(_ a: Double) -> Double { let r = (a + 180).truncatingRemainder(dividingBy: 360); return (r < 0 ? r + 360 : r) - 180 }

    /// How far an angle is from what players do at that moment of a stroke.
    private static func unusual(_ a: Double, at t: Double, backhand: Bool, volley: Bool) -> Double {
        func off(_ usual: Double, _ spread: Double) -> Double { let d = (a - usual) / spread; return d * d }
        switch t {
        case ..<(-0.5): return a < -5 ? off(-5, 25) : a > 125 ? off(125, 20) : 0
        case ..<(-0.15): return volley ? off(60, 40) : off(usual, usualSpread)
        case ..<0.08: return off(backhand ? 50 : 30, 40)
        default: return off(backhand ? 20 : -10, 40)
        }
    }

    /// How wide a line of the trunk looks, as a share of its full width: 1 = squarely from behind, −1 from the front.
    private static func width(_ kin: Kinematics, _ f: Int, _ left: Joint, _ right: Joint, full: Double) -> (share: Double, weight: Double)? {
        guard let a = kin.series.point(left, f), let b = kin.series.point(right, f), kin.heightPx[f] > 1 else { return nil }
        let isSeen = kin.series.rawConfidence[left.rawValue][f] > 0 && kin.series.rawConfidence[right.rawValue][f] > 0
        return ((b.x - a.x) / kin.heightPx[f] / (full * BodyModel.torsoRatio), isSeen ? widthWeight : 0.4 * widthWeight)
    }

    private static func add(_ price: inout [Double], _ width: (share: Double, weight: Double)?, _ facing: [Double]) {
        guard let width else { return }
        let sign = abs(width.share) > 0.05 && width.share < 0 ? -1.0 : 1
        for a in price.indices {
            // Shoulders easily look narrower than they are, with the arms reaching forward or in a fast turn, but hardly wider.
            let more = (width.share - cos(Angle.radians(facing[a]))) * sign, off = more > 0 ? more / wider : more / narrower
            price[a] += width.weight * min(4, off * off)
        }
    }

    /// What it costs that a close look has the right side of the body nearer to the camera, and that it has the wrong one, when the
    /// shoulders really lie at `phi`. Hardly any look has it wrong, but for backs that have turned past the camera: with the arms
    /// behind them, in some videos every second one is wrong. So looks that don't agree tell that the back has come that far.
    /// - Parameter facingTheNet: how the shoulders lie to the camera before they turn at all.
    private static func sides(_ phi: Double, facingTheNet start: Double) -> (right: Double, wrong: Double) {
        // Where both are about as near it is chance.
        let clear = abs(phi) < 90 ? min(1, abs(phi) / clearBack) : min(1, (180 - abs(phi)) / clearChest)
        return abs(phi) < 90 && phi * start < 0 ? (pastCamera * clear, pastCamera * clear) : (0, wrongSide * clear)
    }

    /// A line across the trunk in a close look.
    private struct Seen {
        var phi: Double
        var weight = 1.0
        /// What it costs that it has the right side nearer, and the wrong one; nil = as usual (see above).
        var side: (right: Double, wrong: Double)?
    }

    private static func add(_ price: inout [Double], _ looks: [Seen], _ facing: [Double]) {
        let all = looks.reduce(0) { $0 + $1.weight }
        guard all > 0 else { return }
        let start = facing[index(of: 0)]
        for a in price.indices {
            let phi = facing[a], usual = sides(phi, facingTheNet: start), seen = BodyLook.seen(phi), spread = abs(phi) < 90 ? backSpread : chestSpread
            func off(_ d: Double) -> Double { let q = d / spread; return min(3, q * q) }
            let sum = looks.reduce(0) { sum, l in
                sum + l.weight * min(off(abs(wrapped(seen - l.phi))) + (l.side ?? usual).right, off(abs(wrapped(seen + l.phi))) + (l.side ?? usual).wrong)
            }
            price[a] += lookWeight * sum / all
        }
    }

    private static func add(_ price: inout [Double], _ arms: Arms, _ facing: [Double]) {
        let costs = facing.map(arms.cost), least = costs.min() ?? 0
        for a in price.indices { price[a] += armWeight * min(8, costs[a] - least) }
    }

    /// The answer all possible ones amount to, each counting by how well it explains what was seen.
    private static func weighed(_ costs: [Double], _ angles: [Double]) -> Answer? {
        guard let least = costs.min(), least.isFinite else { return nil }
        // In between, on a fine scale.
        let fine = 8
        var sum = 0.0, mean = 0.0, all: [(angle: Double, weight: Double)] = []
        for i in 0..<(costs.count - 1) where costs[i].isFinite && costs[i + 1].isFinite {
            for j in 0..<fine {
                let q = Double(j) / Double(fine), w = exp(-(costs[i] * (1 - q) + costs[i + 1] * q - least) / 2)
                let a = angles[i] * (1 - q) + angles[i + 1] * q
                all.append((a, w)); sum += w; mean += w * a
            }
        }
        guard sum > 0 else { return nil }
        // Two thirds of it lie within the error.
        func upTo(_ share: Double) -> Double {
            var s = 0.0
            for x in all { s += x.weight; if s >= share * sum { return x.angle } }
            return angles.last!
        }
        return Answer(angle: mean / sum, error: (upTo(0.84) - upTo(0.16)) / 2)
    }

    // MARK: The arms

    /// Where the arms are seen from the middle of the shoulders, in body heights, and whether shoulders that lie a certain way can have
    /// them there.
    private struct Arms {
        private struct Seen { var elbow: Vec2?; var hand: Vec2? }
        private static let half = 0.092, upper = BodyModel.upperArmRatio, fore = BodyModel.forearmRatio
        /// Degrees from straight ahead that an arm reaches across the chest, and outwards behind the back.
        private static let across = 50.0, behind = 130.0

        private var left = Seen(), right = Seen()
        private var isTogether = false

        /// - Parameter holdingTogether: both hands are on the racket: one that isn't seen is where the other one is.
        init(_ kin: Kinematics, _ f: Int, holdingTogether: Bool) {
            guard kin.heightPx[f] > 1, let neck = kin.series.point(.neck, f) else { return }
            func place(_ j: Joint, _ least: Float) -> Vec2? {
                guard kin.series.rawConfidence[j.rawValue][f] >= least, let p = kin.series.point(j, f) else { return nil }
                return (p - neck) / kin.heightPx[f]
            }
            left = Seen(elbow: place(.leftElbow, 0.4), hand: place(.leftWrist, 0.25))
            right = Seen(elbow: place(.rightElbow, 0.4), hand: place(.rightWrist, 0.25))
            if let a = left.hand, let b = right.hand, a.distance(to: b) < 0.12 { isTogether = true }
            guard holdingTogether, !isTogether else { return }
            let a = place(.leftWrist, 0.4), b = place(.rightWrist, 0.4)
            if let a, b == nil { right = Seen(elbow: nil, hand: a); isTogether = true }
            if let b, a == nil { left = Seen(elbow: nil, hand: b); isTogether = true }
        }

        /// How much it takes for shoulders seen at `phi` to have their arms there.
        func cost(_ phi: Double) -> Double {
            let l = options(left, side: -1, phi), r = options(right, side: 1, phi)
            if isTogether, !l.isEmpty, !r.isEmpty {
                var least = Double.infinity
                for a in l { for b in r { let d = (a.depth - b.depth) / 0.08; least = min(least, a.cost + b.cost + min(6, d * d)) } }
                return least
            }
            return (l.map(\.cost).min() ?? 0) + (r.map(\.cost).min() ?? 0)
        }

        /// The ways an arm can lie in space to be seen there: what each takes, and how far from the camera its hand is then.
        private func options(_ arm: Seen, side: Double, _ phi: Double) -> [(cost: Double, depth: Double)] {
            guard arm.elbow != nil || arm.hand != nil else { return [] }
            // x to the right in the picture, z away from the camera.
            let s = sin(Angle.radians(phi)), c = cos(Angle.radians(phi))
            let shoulder = (x: side * Self.half * c, z: -side * Self.half * s), inward = (x: -side * c, z: side * s)
            func twisted(_ x: Double, _ z: Double) -> Double {
                let r = (x * x + z * z).squareRoot()
                guard r > 0.05 else { return 0 }
                let angle = Angle.degrees(atan2(x * inward.x + z * inward.z, x * s + z * c))
                let off = max(0, angle - Self.across, -Self.behind - angle) / 15
                return min(6, off * off) * min(1, (r - 0.05) / 0.08)
            }
            func stretched(_ d: Double, _ length: Double) -> Double { let off = max(0, d - 1.08 * length) / 0.03; return min(6, off * off) }
            if let e = arm.elbow {
                let x = e.x - shoulder.x, d = (x * x + e.y * e.y).squareRoot(), z = max(0, Self.upper * Self.upper - d * d).squareRoot()
                return [z, -z].flatMap { z -> [(cost: Double, depth: Double)] in
                    let cost = stretched(d, Self.upper) + 0.5 * twisted(x, z)
                    guard let h = arm.hand else { return isTogether ? [] : [(cost, 0)] }
                    let f = h.distance(to: e), w = max(0, Self.fore * Self.fore - f * f).squareRoot()
                    return [w, -w].map { w in (cost + twisted(h.x - shoulder.x, z + w), shoulder.z + z + w) }
                }
            }
            guard let h = arm.hand else { return [] }
            let x = h.x - shoulder.x
            return stride(from: -0.34, through: 0.34, by: 0.04).map { z in
                (stretched((x * x + h.y * h.y + z * z).squareRoot(), Self.upper + Self.fore) + twisted(x, z), shoulder.z + z)
            }
        }
    }

    // MARK: Ways through the angles

    /// The ways through all angles and turning speeds, from the first moment to the last.
    private struct Ways {
        /// For every moment, how unlikely it is that the turning speed changes there.
        private let jerks: [Double]
        /// Spacings per step: the fastest turn (840 degrees a second) and the greatest change of it from one step to the next.
        private let fastest: Int, change: Int
        private let effort: Double
        private var speeds: Int { 2 * fastest + 1 }
        private let count = TrunkTurn.count

        /// - Parameter step: the time from one moment to the next, s.
        init(jerks: [Double], step: Double, stepTime: Double) {
            // The same turn costs the same however many pictures a second there are.
            let longer = step / stepTime
            self.jerks = jerks.map { $0 / pow(longer, 3) }
            effort = 0.004 / longer
            fastest = max(6, Int((14 * longer).rounded()))
            change = max(3, Int((6 * longer * longer).rounded()))
        }

        private func start(_ price: [Double], upTo limit: Int) -> [Double] {
            (0..<(limit + 1) * speeds).map { state in
                let angle = TrunkTurn.angles[state / speeds], off = (angle - 25) / 45, v = Double(state % speeds - fastest)
                return price[state / speeds] + 0.5 * off * off + 7.5 * effort * v * v
            }
        }

        /// One step on: what every state costs, coming from the cheapest one before it. Angles above `limit` are out of bounds.
        private func onward(_ total: [Double], to k: Int, _ price: [Double], upTo limit: Int, from: UnsafeMutablePointer<Int32>? = nil) -> [Double] {
            let speeds = speeds, fastest = fastest, change = change, jerk = jerks[k], effort = effort
            return [Double](unsafeUninitializedCapacity: total.count) { next, size in
                size = total.count
                total.withUnsafeBufferPointer { total in
                    for a in 0...limit {
                        for v in 0..<speeds {
                            let state = a * speeds + v, before = a - (v - fastest)
                            var least = Double.infinity, source = -1
                            if before >= 0, before <= limit {
                                let row = before * speeds
                                var u = max(0, v - change)
                                let end = min(speeds - 1, v + change)
                                while u <= end {
                                    let more = Double(v - u), c = total[row + u] + jerk * more * more
                                    if c < least { least = c; source = row + u }
                                    u += 1
                                }
                            }
                            let turning = Double(v - fastest)
                            next[state] = least + price[a] + effort * turning * turning
                            from?[state] = Int32(source)
                        }
                    }
                }
            }
        }

        /// What the cheapest way costs that gets as far as an angle, stays there for a moment, and goes no further up to step `last`.
        func cost(_ prices: [[Double]], reaching top: Int, until last: Int) -> Double {
            var still = start(prices[0], upTo: top), done = [Double](repeating: .infinity, count: still.count)
            let hold = top * speeds + fastest
            for k in 1..<(last + 1) {
                still = onward(still, to: k, prices[k], upTo: top)
                done = onward(done, to: k, prices[k], upTo: top)
                done[hold] = min(done[hold], still[hold])
            }
            return done.min() ?? .infinity
        }

        /// That way itself, and how it goes on.
        func way(_ prices: [[Double]], reaching top: Int, until last: Int) -> [Int]? {
            let speeds = speeds, hold = top * speeds + fastest, n = prices.count, all = count * speeds
            func wide(_ x: [Double]) -> [Double] { x + [Double](repeating: .infinity, count: all - x.count) }
            var still = wide(start(prices[0], upTo: top)), done = [Double](repeating: .infinity, count: all)
            // For every step: where each state came from; negative = from the ones that had not been there yet.
            var stillFrom: [[Int32]] = [], doneFrom: [[Int32]] = [], joined = [Bool](repeating: false, count: n)
            for k in 1..<n {
                let limit = k <= last ? top : count - 1
                var a = [Int32](repeating: -1, count: all), b = a
                func bounded(_ x: [Double]) -> [Double] { k <= last ? Array(x[..<((limit + 1) * speeds)]) : x }
                let nextStill = a.withUnsafeMutableBufferPointer { wide(onward(bounded(still), to: k, prices[k], upTo: limit, from: $0.baseAddress)) }
                var nextDone = b.withUnsafeMutableBufferPointer { wide(onward(bounded(done), to: k, prices[k], upTo: limit, from: $0.baseAddress)) }
                if k <= last, nextStill[hold] < nextDone[hold] { nextDone[hold] = nextStill[hold]; joined[k] = true }
                stillFrom.append(a); doneFrom.append(b)
                (still, done) = (nextStill, nextDone)
            }
            guard var state = done.indices.min(by: { done[$0] < done[$1] }), done[state].isFinite else { return nil }
            var way = [Int](repeating: 0, count: n), hasBeen = true
            for k in stride(from: n - 1, through: 0, by: -1) {
                way[k] = state / speeds
                guard k > 0 else { break }
                if hasBeen, joined[k], state == hold { hasBeen = false }
                let source = (hasBeen ? doneFrom : stillFrom)[k - 1][state]
                guard source >= 0 else { return nil }
                state = Int(source)
            }
            return way
        }

        /// What the cheapest way through every angle at step `at` costs.
        func costs(_ prices: [[Double]], at: Int) -> [Double] {
            let speeds = speeds, n = prices.count
            var before = start(prices[0], upTo: count - 1)
            for k in 1..<(at + 1) { before = onward(before, to: k, prices[k], upTo: count - 1) }
            var after = [Double](repeating: 0, count: before.count)
            for k in stride(from: n - 1, to: at, by: -1) {
                var back = [Double](repeating: .infinity, count: after.count)
                for a in 0..<count {
                    for u in 0..<speeds {
                        var least = Double.infinity
                        for v in max(0, u - change)...min(speeds - 1, u + change) {
                            let turning = v - fastest, to = a + turning
                            guard to >= 0, to < count else { continue }
                            let more = Double(v - u)
                            least = min(least, after[to * speeds + v] + jerks[k] * more * more + effort * Double(turning * turning) + prices[k][to])
                        }
                        back[a * speeds + u] = least
                    }
                }
                after = back
            }
            return (0..<count).map { a in (0..<speeds).map { before[a * speeds + $0] + after[a * speeds + $0] }.min()! }
        }
    }
}
