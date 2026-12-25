import Foundation

/// Turns noisy per-frame arm and leg detections into two physically possible limbs.
///
/// Pose models make three typical mistakes on small or blurred players: they swap left and right,
/// they put both labels on the same hand (the other one "disappears"), and they place a joint
/// somewhere else entirely for a frame or two. Taken literally, each of these is a hand that
/// teleports, which looks like an impossibly fast swing.
///
/// For every frame this tracker considers all the ways the detected left / right points could belong
/// to the two real limbs (as labelled, swapped, only one of them real, none real) and picks the
/// sequence of explanations that costs least overall: joints should move smoothly, stay attached to
/// the body (bone lengths), and keep the detector's labels unless there is a good reason not to.
/// Solved with a beam search, which is a dynamic programme that remembers the best few histories.
public enum LimbTracker {

    /// One limb pair from the body outwards, e.g. shoulders → elbows → wrists.
    struct Chain {
        var root: (Joint, Joint)            // left, right
        var mid: (Joint, Joint)
        var tip: (Joint, Joint)
        /// Longest plausible root–mid and mid–tip distance (body heights).
        var maxUpper: Double
        var maxLower: Double
        /// Fastest plausible speed of the middle and tip joints (body heights / s).
        var maxMidSpeed: Double
        var maxTipSpeed: Double
    }

    static let arms = Chain(root: (.leftShoulder, .rightShoulder), mid: (.leftElbow, .rightElbow), tip: (.leftWrist, .rightWrist),
                            maxUpper: 0.25, maxLower: 0.22, maxMidSpeed: 9, maxTipSpeed: 14)
    static let legs = Chain(root: (.leftHip, .rightHip), mid: (.leftKnee, .rightKnee), tip: (.leftAnkle, .rightAnkle),
                            maxUpper: 0.33, maxLower: 0.33, maxMidSpeed: 8, maxTipSpeed: 11)

    public struct Summary: Sendable, Equatable {
        public var swapped = 0
        public var rejected = 0
    }

    /// - Parameters:
    ///   - times: real time of each frame (s).
    ///   - bodyHeight: the player's height in pixels at each frame (NaN where unknown).
    @discardableResult
    public static func clean(_ frames: inout [Skeleton?], times: [Double], bodyHeight: [Double]) -> Summary {
        // Arms and legs have nothing to do with each other: both at the same time, then put together.
        var solved = [(frames: frames, summary: Summary()), (frames: frames, summary: Summary())]
        solved.withUnsafeMutableBufferPointer { solved in
            nonisolated(unsafe) let solved = solved
            DispatchQueue.concurrentPerform(iterations: 2) { i in
                solved[i].summary = solve(&solved[i].frames, times: times, bodyHeight: bodyHeight, chain: i == 0 ? arms : legs)
            }
        }
        frames = solved[0].frames
        let legJoints = [legs.root, legs.mid, legs.tip].flatMap { [$0.0, $0.1] }
        for i in frames.indices {
            guard let withLegs = solved[1].frames[i] else { continue }
            for j in legJoints { frames[i]?.set(j, withLegs.points[j.rawValue], confidence: withLegs.confidence(j)) }
        }
        return Summary(swapped: solved[0].summary.swapped + solved[1].summary.swapped,
                       rejected: solved[0].summary.rejected + solved[1].summary.rejected)
    }

    // MARK: Costs (roughly negative log-likelihoods)

    private static let noise = 0.015            // detection jitter, body heights
    private static let usualSpeed = 2.0         // body heights / s
    /// Ignoring a detection. A hand or foot the detector is sure of is almost always where it says; one it is unsure of is
    /// often a guess (the other hand, the hip in front of a hidden hand), and better left out than believed.
    private static func rejectCost(_ confidence: Double) -> Double { 0.15 + 2.3 * pow(max(0, confidence), 1.5) }
    private static let duplicateRejectCost = 0.3 // ignoring one of two detections at the same spot
    private static let duplicateDistance = 0.06
    private static let swapFrameCost = 0.12     // disagreeing with the detector's label, per frame
    private static let swapChangeCost = 0.8     // starting or ending a swap
    private static let impossible = 60.0

    /// Where a joint was last seen in one history.
    private struct Memory {
        var point: Vec2? = nil
        var velocity: Vec2 = .zero               // px / s
        var time = 0.0
        var source: Int32 = -1                   // identifies the detection (for merging equal histories)
    }

    /// One history: where it last saw each joint, and which pairs it currently takes for swapped.
    private struct Hypothesis {
        var cost: Double
        var memory: [Memory]                     // rootL, rootR, midL, midR, tipL, tipR
        var swapped: [Bool]                      // root, mid, tip
    }

    /// A history continued with one option for each pair. Kept small: there are thousands per frame.
    private struct Candidate {
        var cost: Double
        var order: Int32                         // among equals, the first one made wins
        var step: Step
        static func < (a: Candidate, b: Candidate) -> Bool { a.cost == b.cost ? a.order < b.order : a.cost < b.cost }
    }

    /// Option index for root, mid and tip, and the history this one continues.
    private struct Step {
        var root: Int8, mid: Int8, tip: Int8, parent: Int8
        subscript(pair: Int) -> Int { Int(pair == 0 ? root : pair == 1 ? mid : tip) }
    }

    /// The cheapest candidate is always on top: of the thousands only the first few are needed, in order.
    private struct Heap {
        private var items: [Candidate] = []
        var count: Int { items.count }
        mutating func removeAll() { items.removeAll(keepingCapacity: true) }
        /// Adds without sorting in; call `build` before the first `pop`.
        mutating func add(_ c: Candidate) { items.append(c) }
        mutating func build() { for i in stride(from: items.count / 2 - 1, through: 0, by: -1) { sink(i) } }
        mutating func pop() -> Candidate? {
            guard let top = items.first, let end = items.popLast() else { return nil }
            if !items.isEmpty { items[0] = end; sink(0) }
            return top
        }
        private mutating func sink(_ start: Int) {
            items.withUnsafeMutableBufferPointer { a in
                let moving = a[start]
                var i = start
                while true {
                    var child = 2 * i + 1
                    guard child < a.count else { break }
                    if child + 1 < a.count, a[child + 1] < a[child] { child += 1 }
                    guard a[child] < moving else { break }
                    a[i] = a[child]
                    i = child
                }
                a[i] = moving
            }
        }
    }

    /// (left ← detection, right ← detection), -1 = none; detection 0 = labelled left, 1 = labelled right.
    private static let options: [(left: Int, right: Int)] = [(0, 1), (1, 0), (0, -1), (-1, 1), (1, -1), (-1, 0), (-1, -1)]
    private static func isSwap(_ o: (left: Int, right: Int)) -> Bool { o.left == 1 || o.right == 0 }
    private static let nothing = 6               // the last option

    private static func motionCost(_ m: Memory, to p: Vec2, time t: Double, height h: Double, maxSpeed: Double) -> Double {
        guard let last = m.point else { return 0 }
        let dt = max(1e-3, t - m.time)
        let direct = p.distance(to: last) / h
        guard direct <= 0.05 + maxSpeed * dt else { return impossible }
        // Constant-velocity prediction, trusted only briefly.
        let predicted = last + m.velocity * min(dt, 0.05)
        let d = min(direct, p.distance(to: predicted) / h)
        let scale = noise + usualSpeed * min(dt, 0.1)
        return log(1 + (d / scale) * (d / scale))
    }

    private static func boneCost(_ a: Vec2?, _ b: Vec2?, max limit: Double, height h: Double) -> Double {
        guard let a, let b else { return 0 }
        let excess = a.distance(to: b) / h - limit
        return excess > 0 ? min(6, 40 * excess) : 0
    }

    private static func solve(_ frames: inout [Skeleton?], times: [Double], bodyHeight: [Double], chain: Chain) -> Summary {
        var summary = Summary()
        let beamWidth = 32
        let present = frames.indices.filter { frames[$0] != nil && bodyHeight[$0].isFinite && bodyHeight[$0] > 1 }
        guard !present.isEmpty else { return summary }
        let pairs = [chain.root, chain.mid, chain.tip]
        let maxSpeed = [6.0, chain.maxMidSpeed, chain.maxTipSpeed]
        let options = Self.options, n = options.count

        var beam = [Hypothesis(cost: 0, memory: Array(repeating: Memory(), count: 6), swapped: [false, false, false])]
        var history: [[Step]] = []
        history.reserveCapacity(present.count)
        var lastTime = times[present[0]]

        // Used again for every frame.
        var own: [[(option: Int, cost: Double)]] = [[], [], []]
        var upper = [Double](repeating: 0, count: n * n), lower = [Double](repeating: 0, count: n * n * n)
        var heap = Heap(), seen = Set<SIMD8<Int32>>()

        for f in present {
            let sk = frames[f]!, h = bodyHeight[f], t = times[f]
            // After a long gap nothing links the two sides any more: start fresh.
            if t - lastTime > 0.7 {
                for i in beam.indices { beam[i].memory = Array(repeating: Memory(), count: 6) }
            }
            lastTime = t

            // Detections of each pair (nil when below the confidence threshold), at 2 × pair + side.
            let z = pairs.flatMap { [sk[$0.0], sk[$0.1]] }
            let conf = pairs.flatMap { [Double(sk.confidence($0.0)), Double(sk.confidence($0.1))] }
            let duplicate = (0..<3).map { k -> Bool in
                guard let a = z[2 * k], let b = z[2 * k + 1] else { return false }
                return a.distance(to: b) / h < duplicateDistance
            }

            // How well the limbs hold together with each combination of options: the same for all histories.
            func point(_ k: Int, _ det: Int) -> Vec2? { det < 0 ? nil : z[2 * k + det] }
            for a in 0..<n {
                let rootL = point(0, options[a].left), rootR = point(0, options[a].right)
                for b in 0..<n {
                    let midL = point(1, options[b].left), midR = point(1, options[b].right)
                    upper[a * n + b] = boneCost(rootL, midL, max: chain.maxUpper, height: h) + boneCost(rootR, midR, max: chain.maxUpper, height: h)
                    for c in 0..<n {
                        let tipL = point(2, options[c].left), tipR = point(2, options[c].right)
                        let left = midL != nil ? boneCost(midL, tipL, max: chain.maxLower, height: h)
                            : boneCost(rootL, tipL, max: chain.maxUpper + chain.maxLower, height: h)
                        let right = midR != nil ? boneCost(midR, tipR, max: chain.maxLower, height: h)
                            : boneCost(rootR, tipR, max: chain.maxUpper + chain.maxLower, height: h)
                        lower[(a * n + b) * n + c] = left + right
                    }
                }
            }

            heap.removeAll()
            for (bi, hyp) in beam.enumerated() {
                // Cost of every option for each pair on its own.
                for k in 0..<3 {
                    own[k].removeAll(keepingCapacity: true)
                    let both = z[2 * k] != nil && z[2 * k + 1] != nil
                    for (oi, o) in options.enumerated() {
                        // Hips and shoulders are detected reliably: only decide which is which.
                        if k == 0 && oi > 1 && both { continue }
                        var c = 0.0
                        if o.left >= 0 {
                            guard let p = z[2 * k + o.left] else { continue }
                            c += motionCost(hyp.memory[2 * k], to: p, time: t, height: h, maxSpeed: maxSpeed[k])
                        }
                        if o.right >= 0 {
                            guard let p = z[2 * k + o.right] else { continue }
                            c += motionCost(hyp.memory[2 * k + 1], to: p, time: t, height: h, maxSpeed: maxSpeed[k])
                        }
                        guard c < impossible else { continue }
                        for det in 0..<2 where z[2 * k + det] != nil && o.left != det && o.right != det {
                            c += duplicate[k] ? min(duplicateRejectCost, rejectCost(conf[2 * k + det])) : rejectCost(conf[2 * k + det])
                        }
                        if oi != nothing {
                            if isSwap(o) { c += swapFrameCost }
                            if isSwap(o) != hyp.swapped[k] { c += swapChangeCost }
                        }
                        own[k].append((oi, c))
                    }
                    if own[k].isEmpty { own[k].append((nothing, 4.2)) }
                }
                for a in own[0] {
                    for b in own[1] {
                        let cost = hyp.cost + a.cost + b.cost, connected = upper[a.option * n + b.option]
                        for c in own[2] {
                            heap.add(Candidate(cost: cost + c.cost + connected + lower[(a.option * n + b.option) * n + c.option], order: Int32(heap.count),
                                               step: Step(root: Int8(a.option), mid: Int8(b.option), tip: Int8(c.option), parent: Int8(bi))))
                        }
                    }
                }
            }

            // Keep the best few, merging histories that would behave identically from here on.
            heap.build()
            seen.removeAll(keepingCapacity: true)
            var kept: [Hypothesis] = [], steps: [Step] = []
            kept.reserveCapacity(beamWidth); steps.reserveCapacity(beamWidth)
            while kept.count < beamWidth, let cand = heap.pop() {
                let from = beam[Int(cand.step.parent)]
                var key = SIMD8<Int32>()
                for k in 0..<3 {
                    let oi = cand.step[k], o = options[oi]
                    key[2 * k] = o.left >= 0 ? Int32(f * 2 + o.left) : from.memory[2 * k].source
                    key[2 * k + 1] = o.right >= 0 ? Int32(f * 2 + o.right) : from.memory[2 * k + 1].source
                    if oi == nothing ? from.swapped[k] : isSwap(o) { key[6] |= Int32(1 << k) }
                }
                guard seen.insert(key).inserted else { continue }
                var new = from
                new.cost = cand.cost
                for k in 0..<3 {
                    let oi = cand.step[k], o = options[oi]
                    for (slot, det) in [(2 * k, o.left), (2 * k + 1, o.right)] where det >= 0 {
                        guard let p = z[2 * k + det] else { continue }
                        var m = from.memory[slot]
                        if let last = m.point {
                            let dt = max(1e-3, t - m.time)
                            let v = (p - last) / dt
                            m.velocity = dt < 0.12 ? m.velocity * 0.4 + v * 0.6 : v * 0.3
                        }
                        m.point = p; m.time = t; m.source = key[slot]
                        new.memory[slot] = m
                    }
                    if oi != nothing { new.swapped[k] = isSwap(o) }
                }
                kept.append(new)
                steps.append(cand.step)
            }
            // Avoid unbounded growth of the running cost.
            let base = kept[0].cost
            for i in kept.indices { kept[i].cost -= base }
            history.append(steps)
            beam = kept
        }

        // Follow the best history back and rewrite the skeletons.
        var state = 0
        for (i, f) in present.enumerated().reversed() {
            let step = history[i][state]
            var sk = frames[f]!
            for (k, pair) in pairs.enumerated() {
                let o = options[step[k]]
                let left = sk.points[pair.0.rawValue], right = sk.points[pair.1.rawValue]
                let cl = sk.confidence(pair.0), cr = sk.confidence(pair.1)
                for (det, joint) in [pair.0, pair.1].enumerated() where sk[joint] != nil && o.left != det && o.right != det { summary.rejected += 1 }
                if isSwap(o) { summary.swapped += 1 }
                func write(_ j: Joint, _ det: Int) {
                    if det >= 0 { sk.set(j, det == 0 ? left : right, confidence: det == 0 ? cl : cr) } else { sk.remove(j) }
                }
                write(pair.0, o.left); write(pair.1, o.right)
            }
            frames[f] = sk
            state = Int(step.parent)
        }
        return summary
    }
}
