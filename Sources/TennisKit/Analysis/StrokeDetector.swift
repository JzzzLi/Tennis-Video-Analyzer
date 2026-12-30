import Foundation

/// A detected swing with its phase boundaries (analysis frame indices).
public struct SwingWindow: Sendable, Hashable {
    public var side: Side
    /// Start of the preparation / backswing.
    public var start: Int
    /// End of the backswing (start of the forward swing).
    public var backswingEnd: Int
    /// Contact (≈ peak hand speed).
    public var contact: Int
    /// End of the follow-through.
    public var end: Int
    /// Peak swing speed of the hand relative to the hips, body heights per second.
    public var peakSpeed: Double
    /// The ball being hit, when its flight was seen (then `contact` is exact).
    public var launch: BallLaunch? = nil
    /// The turn of the trunk that told of this stroke, where neither the ball nor the hand did.
    var turn: BodySwing? = nil
}

/// Finds swings as prominent peaks of hand speed (relative to the hips, so running does not
/// trigger detections) and segments each one into preparation, forward swing and follow-through.
public enum StrokeDetector {
    /// Minimum peak hand speed for a swing (body heights / s; ≈ 2.8 m/s for a 1.75 m player,
    /// low enough for punch volleys).
    public static let minimumPeakSpeed = 1.6

    /// - Parameters:
    ///   - launches: racket contacts found from the ball's flight; each one is a stroke, even when
    ///     the hand itself was too blurred to track.
    ///   - possible: contacts the ball alone leaves in doubt. They count where the hand swings at that very moment.
    ///   - turns: strokes told from how the trunk turns (from the side and diagonally). They count where no ball was seen
    ///     leaving, and say more than the hands: those are a blur just then.
    ///   - ball: tracked ball position per frame. A hand movement while the ball is somewhere else, or
    ///     that leaves the ball lying around the player, is not a stroke.
    ///   - passing: moments when a ball arrived at the player or left them without being seen all the way. They
    ///     confirm a swing where the ball itself did not show a hit.
    ///   - sideness: how side-on the camera is (0 = behind / in front, 1 = square to the court's length).
    ///   - isAtNet: whether the player stands close to the net at that frame, as far as that is known.
    static func detect(kin: Kinematics, side: Side?, launches: [BallLaunch] = [], possible: [BallLaunch] = [], turns: [BodySwing] = [], ball: [Vec2?] = [],
                       passing: [Double] = [], sideness: Double = 0, isAtNet: (Int) -> Bool = { _ in false }) -> [SwingWindow] {
        let n = kin.frameCount
        let fs = kin.sampleRate
        guard n > 5 else { return [] }

        let sl = kin.wristSpeed(.left), sr = kin.wristSpeed(.right)
        var s = [Double](repeating: .nan, count: n)
        for i in 0..<n {
            switch side {
            case .left?: s[i] = sl[i]
            case .right?: s[i] = sr[i]
            case nil:
                let a = sl[i], b = sr[i]
                s[i] = a.isFinite ? (b.isFinite ? max(a, b) : a) : b
            }
        }

        let minDist = max(3, Int((0.6 * fs).rounded()))
        var peaks = Signal.findPeaks(s, minHeight: minimumPeakSpeed, minDistance: minDist)
        let values = peaks.map { s[$0] }
        if values.count >= 3, let ref = Stats.percentile(values, 75) {
            let thr = max(minimumPeakSpeed, 0.38 * ref)
            peaks = peaks.filter { s[$0] >= thr }
        }
        let promWindow = max(3, Int(1.0 * fs))
        peaks = peaks.filter { Signal.prominence(s, peak: $0, window: promWindow) >= 0.45 * s[$0] }
        // The take-back before a big swing can itself be fast: drop a peak that is followed within
        // a second by a much faster one (it is that stroke's preparation).
        let prepWindow = Int((1.0 * fs).rounded())
        peaks = peaks.enumerated().filter { k, p in
            let later = peaks[(k + 1)...].prefix { $0 - p <= prepWindow }
            return !later.contains { s[$0] >= 1.6 * s[p] }
        }.map(\.element)
        // Arms pumping while running are not swings: the hand must be clearly faster than the body.
        peaks = peaks.filter { p in
            let body = kin.rootSpeed.at(p)
            return !body.isFinite || s[p] >= 1.4 * body
        }

        // Getting the racket back in front after a stroke is quick too, but it is a short way: a stroke takes the hand from
        // one side of the body to the other (or from behind it to far in front).
        peaks = peaks.enumerated().filter { k, p in
            let way = travel(kin, side: side, around: p)
            return !peaks[..<k].contains { q in
                p - q < Int(1.6 * fs) && (s[p] < 0.6 * s[q] || way < 0.36 && way < 0.75 * travel(kin, side: side, around: q))
            }
        }.map(\.element)

        // And getting ready for the next ball is a far smaller movement than the strokes themselves. (Only volleys are small too.)
        let ways = peaks.map { travel(kin, side: side, around: $0) }
        if let usual = ways.count >= 3 ? Stats.median(ways) : ways.max() {
            peaks = peaks.indices.filter { ways[$0] >= min(0.4, 0.6 * usual) || isAtNet(peaks[$0]) }.map { peaks[$0] }
        }
        /// What happens around a stroke belongs to it: its take-back, its finish, getting ready again. (The next ball takes
        /// longer than this to come back.)
        func belongs(_ f: Int, to contact: Double) -> Bool { kin.times[f] - contact > -0.9 && kin.times[f] - contact < 1.25 }
        let launches = (launches + possible.filter { l in
            peaks.contains { abs(kin.times[$0] - l.time) < 0.1 } && !launches.contains { abs($0.time - l.time) < 0.9 }
                && !turns.contains { belongs(l.frame, to: kin.times[$0.frame]) && abs(kin.times[$0.frame] - l.time) > 0.3 }
        }).sorted { $0.time < $1.time }
        // Strokes that both the hand and the trunk show: then the hand tells the moment.
        var agreed = Set<Int>()
        let turns = turns.filter { t in
            guard !launches.contains(where: { belongs(t.frame, to: $0.time) }) else { return false }
            // A hand that is seen all the time tells more than the trunk does. Only when it was fastest long after it had come past
            // the body, that was the finish: the hit itself went by between two pictures. (Diagonally the trunk is not that clear.)
            guard BodySwings.handIsSeen(kin, side: side, around: t.frame) else { return true }
            let same = peaks.filter { p in abs(Double(p - t.frame)) < 0.25 * fs && (t.passing.map { Double(p) - $0 < 0.12 * fs } ?? true) }
            agreed.formUnion(same)
            return sideness >= 0.85 && same.isEmpty
        }

        // Ball evidence for / against each remaining hand movement.
        let ballSeen = ball.isEmpty ? 0 : Double(ball.compactMap { $0 }.count) / Double(ball.count)
        let ballIsFollowed = !launches.isEmpty && ballSeen > 0.2
        peaks = peaks.filter { p in
            // The movement belongs to a stroke whose contact is already known.
            let time = kin.times[p]
            if launches.contains(where: { belongs(p, to: $0.time) }) || turns.contains(where: { belongs(p, to: kin.times[$0.frame]) }) { return false }
            guard ballSeen > 0.05, !agreed.contains(p) else { return true }
            if ballContradicts(p, speed: s[p], kin: kin, ball: ball, ballSeen: ballSeen, sideness: sideness) { return false }
            // Where the ball can be followed, a stroke without a ball anywhere near is just a movement. Only a full swing at
            // a moment when the ball was out of sight still counts.
            if !ballIsFollowed || passing.contains(where: { time - $0 > -0.15 && time - $0 < 0.4 }) { return true }
            guard travel(kin, side: side, around: p) > 0.42 else { return false }
            if !(max(0, p - Int(0.3 * fs))...min(ball.count - 1, p + Int(0.15 * fs))).contains(where: { ball[$0] != nil }) { return true }
            // From straight in front or behind, the way there and back can look like one. A ball next to the racket hand in
            // the middle of a full swing was hit all the same.
            guard sideness < 0.5 else { return false }
            return (max(0, p - Int(0.08 * fs))...min(ball.count - 1, p + Int(0.03 * fs))).contains { f in
                guard let b = ball[f], kin.heightPx[f] > 1 else { return false }
                return (side.map { [$0] } ?? Side.allCases).contains { (kin.series.point(.wrist($0), f)?.distance(to: b) ?? .infinity) < 0.45 * kin.heightPx[f] }
            }
        }

        // Nobody hits twice within a second: the larger of two movements was the stroke, the other one belongs to it.
        func size(_ p: Int) -> Double {
            let confirmed = passing.contains { kin.times[p] - $0 > -0.15 && kin.times[p] - $0 < 0.4 }
            return s[p] * travel(kin, side: side, around: p) * (agreed.contains(p) ? 2 : 1) * (confirmed ? 1.5 : 1)
        }
        var kept: [Int] = []
        for p in peaks.sorted(by: { size($0) > size($1) }) where !kept.contains(where: { abs(kin.times[$0] - kin.times[p]) < 0.9 }) { kept.append(p) }
        peaks = kept

        var swings: [SwingWindow] = []
        let all: [(Int, BallLaunch?, BodySwing?)] = peaks.map { ($0, nil, nil) } + launches.map { ($0.frame, $0, nil) } + turns.map { ($0.frame, nil, $0) }
        for (p, launch, turn) in all.sorted(by: { $0.0 < $1.0 }) {
            let which: Side
            if let side { which = side } else if let launch, let near = nearestHand(to: launch, kin: kin) { which = near } else {
                let a = sl.at(p), b = sr.at(p)
                which = (a.isFinite && (!b.isFinite || a > b)) ? .left : .right
            }
            let w = kin.wristSpeed(which)
            var peak = w.at(p).isFinite ? w[p] : s[p]
            if launch != nil || turn != nil {
                let near = max(0, p - Int(0.2 * fs))...min(n - 1, p + Int(0.1 * fs))
                peak = Stats.max(near.map { w[$0] }.filter(\.isFinite)) ?? 0
            }

            let (start, forwardStart, end) = phases(around: p, speed: w, peak: peak, sampleRate: fs)

            // Sanity check: the hand must actually travel (relative to the hips).
            var path = 0.0
            var prev: Vec2? = nil
            for f in max(0, forwardStart - 2)...min(n - 1, end) {
                guard let wr = kin.series.point(.wrist(which), f), let rt = kin.series.point(.root, f),
                      kin.heightPx[f].isFinite, kin.heightPx[f] > 1 else { continue }
                let rel = (wr - rt) / kin.heightPx[f]
                if let prev { path += rel.distance(to: prev) }
                prev = rel
            }
            guard launch != nil || turn != nil || path >= 0.2 else { continue }

            swings.append(SwingWindow(side: which, start: start, backswingEnd: forwardStart, contact: p, end: end,
                                      peakSpeed: peak, launch: launch, turn: turn))
        }
        return swings
    }

    /// When the take-back and the forward swing of a stroke begin, and when it is over, from how fast the hand is.
    static func phases(around p: Int, speed w: [Double], peak: Double, sampleRate fs: Double) -> (start: Int, forward: Int, end: Int) {
        let n = w.count
        // Forward swing starts at the speed minimum (top of the backswing loop) before the peak.
        let lo = max(0, p - Int((0.7 * fs).rounded()))
        let hi = max(lo + 1, p - max(1, Int((0.04 * fs).rounded())))
        let forwardStart = Stats.argMin(w, in: lo..<hi) ?? max(0, p - Int(0.2 * fs))

        // Preparation start: walk back over (1) the slow turning point at the top of the
        // backswing, (2) the backswing motion itself, to (3) the last moment the hand was at rest.
        let restThreshold = max(0.4, 0.12 * peak)
        let earliest = max(0, p - Int((2.0 * fs).rounded()))
        func speed(_ k: Int) -> Double { let x = w.at(k); return x.isFinite ? x : 0 }
        var i = forwardStart
        var paused = 0
        let maxPause = max(2, Int((0.25 * fs).rounded()))
        while i > earliest && speed(i) < restThreshold && paused < maxPause { i -= 1; paused += 1 }
        var start: Int
        if paused >= maxPause {
            start = forwardStart          // hand was resting right before the forward swing
        } else {
            while i > earliest && speed(i) >= restThreshold { i -= 1 }
            start = i
        }
        start = min(start, forwardStart)

        // Follow-through ends when the hand slows down again.
        let endThreshold = max(0.6, 0.18 * peak)
        var end = min(n - 1, p + Int((0.7 * fs).rounded()))
        var j = p + 1
        while j < min(n, p + Int((0.9 * fs).rounded())) {
            if w.at(j).isFinite && w[j] < endThreshold { end = j; break }
            j += 1
        }
        return (start, forwardStart, end)
    }

    /// How far (body heights) the hand gets up or down around this moment.
    static func rise(_ kin: Kinematics, side: Side, around p: Int) -> Double {
        let heights = (max(0, p - Int(0.35 * kin.sampleRate))...min(kin.frameCount - 1, p + Int(0.35 * kin.sampleRate))).compactMap { kin.height(.wrist(side), $0) }
        return (heights.max() ?? 0) - (heights.min() ?? 0)
    }

    /// How far (body heights) the hand gets around this moment, relative to the trunk.
    static func travel(_ kin: Kinematics, side: Side?, around p: Int) -> Double {
        let range = max(0, p - Int(0.35 * kin.sampleRate))...min(kin.frameCount - 1, p + Int(0.35 * kin.sampleRate))
        return (side.map { [$0] } ?? Side.allCases).map { side in
            let way = range.compactMap { kin.fromTrunk(.wrist(side), $0) }
            guard let a = way.map(\.x).min(), let b = way.map(\.x).max(), let c = way.map(\.y).min(), let d = way.map(\.y).max() else { return 0 }
            return Vec2(b - a, d - c).length
        }.max() ?? 0
    }

    /// Seen from behind or in front, a forehand takes the hitting hand from its own side across the body, a backhand the
    /// other way round. The ball is hit just when the hand leaves its side; it is fastest only later, in the follow-through.
    /// - Returns: which of the two, the contact, and how far the hand came across (body heights); nil where that can't be seen.
    static func crossing(_ w: SwingWindow, kin: Kinematics, side d: Side, rear: Bool) -> (isForehand: Bool, contact: Int, width: Double)? {
        let fs = kin.sampleRate, p = w.contact
        let range = max(0, p - Int(0.45 * fs))...min(kin.frameCount - 1, p + Int(0.25 * fs))
        // Sideways from the middle of the trunk, towards the hitting side.
        let way = range.compactMap { f in kin.fromTrunk(.wrist(d), f).map { (frame: f, x: $0.x * d.sign * (rear ? 1 : -1)) } }
        guard let far = way.max(by: { $0.x < $1.x }), let near = way.min(by: { $0.x < $1.x }), far.x - near.x > 0.33 else { return nil }
        let isForehand = far.frame < near.frame
        guard isForehand ? far.x > 0.18 : near.x < -0.1 else { return nil }
        // Taken back early, the hand is far out as well and may stay there for a while: what counts is when it leaves.
        let width = far.x - near.x
        let left = isForehand ? way.last { $0.frame < near.frame && $0.x >= far.x - 0.16 * width } : way.last { $0.frame < far.frame && $0.x <= near.x + 0.16 * width }
        var contact = min(p + Int(0.05 * fs), left?.frame ?? p)
        // While the racket drops, the hands often drift back towards the middle already. Unless it is a slice, the ball is
        // hit on the way up from there.
        let heights = range.compactMap { f in kin.height(.wrist(d), f).map { (frame: f, y: $0) } }
        if let low = heights.filter({ $0.frame <= p + Int(0.05 * fs) }).min(by: { $0.y < $1.y }),
           let high = heights.filter({ $0.frame > low.frame }).max(by: { $0.y < $1.y }), high.y - low.y > 0.18,
           let up = heights.first(where: { $0.frame > low.frame && $0.y >= low.y + 0.35 * (high.y - low.y) }) {
            contact = max(contact, min(up.frame, p + Int(0.15 * fs)))
        }
        return (isForehand, contact, width)
    }

    /// A hand that is all but still hits nothing. If it is where the ball was hit going by the trunk, but swings shortly after or
    /// before, that was the hit: where it is fastest. Nil if it moves there already, or wasn't seen well enough.
    static func movingHand(near contact: Int, kin: Kinematics, side: Side) -> Int? {
        let fs = kin.sampleRate, range = max(0, contact - Int(0.1 * fs))...min(kin.frameCount - 1, contact + Int(0.3 * fs)), speed = kin.wristSpeed(side)
        guard range.contains(contact), kin.observed(.wrist(side), range) >= 0.6, speed[contact].isFinite,
              let fastest = range.filter({ speed[$0].isFinite }).max(by: { speed[$0] < speed[$1] }), speed[contact] < 0.3 * speed[fastest] else { return nil }
        return fastest
    }

    /// The arm that tossed the ball: for a while before the hit it points up, hand above the head, while the other one
    /// is still low.
    static func tossingArm(before contact: Int, kin: Kinematics) -> Side? {
        let fs = kin.sampleRate, range = max(0, contact - Int(1.2 * fs))...max(0, contact - Int(0.08 * fs))
        func isUp(_ side: Side, _ f: Int) -> Bool {
            guard kin.series.rawConfidence[Joint.wrist(side).rawValue][f] > 0.4, let hand = kin.height(.wrist(side), f),
                  let head = kin.height(.nose, f) ?? kin.height(.neck, f).map({ $0 + 0.11 }) else { return false }
            return hand > head + 0.02
        }
        let up = Side.allCases.map { side in Double(range.filter { isUp(side, $0) && !isUp(side.opposite, $0) }.count) / fs }
        guard let most = up.max(), most > 0.2, up.min()! < 0.3 * most else { return nil }
        return up[0] == most ? .left : .right
    }

    /// The hand on the ball's side at contact, when that is clear.
    static func nearestHand(to l: BallLaunch, kin: Kinematics) -> Side? {
        guard kin.heightPx[l.frame] > 1, let a = kin.series.point(.wrist(.left), l.frame),
              let b = kin.series.point(.wrist(.right), l.frame) else { return nil }
        let dl = a.distance(to: l.position) / kin.heightPx[l.frame], dr = b.distance(to: l.position) / kin.heightPx[l.frame]
        return abs(dl - dr) < 0.08 ? nil : (dl < dr ? .left : .right)
    }

    /// Does the tracked ball rule out that this hand movement was a hit?
    static func ballContradicts(_ p: Int, speed: Double, kin: Kinematics, ball: [Vec2?], ballSeen: Double, sideness: Double) -> Bool {
        let n = kin.frameCount, fs = kin.sampleRate
        func distances(_ range: ClosedRange<Int>, to joint: Joint) -> [Double] {
            range.compactMap { f in
                guard f >= 0, f < n, f < ball.count, let b = ball[f], kin.heightPx[f] > 1,
                      let q = kin.series.point(joint, f) else { return nil }
                return b.distance(to: q) / kin.heightPx[f]
            }
        }
        let atContact = distances((p - Int(0.06 * fs))...(p + Int(0.06 * fs)), to: .neck)
        // The ball is somewhere else entirely.
        if atContact.count >= 2, let nearest = atContact.min(), nearest > 1.3 { return true }
        // The ball stays with the player: bounced, held or tossed, not hit. (Only from the side: seen from
        // behind, a ball hit away from the camera also stays next to the player in the picture.)
        guard sideness >= 0.6 else { return false }
        let after = distances((p + Int(0.12 * fs))...(p + Int(0.25 * fs)), to: .neck)
        if after.count >= 2, let furthest = after.max(), furthest < 0.95 { return true }
        // Where the ball is usually visible, a small hand movement without a ball nearby is no volley.
        if speed < 3.0, ballSeen > 0.3 {
            let near = distances((p - Int(0.12 * fs))...(p + Int(0.12 * fs)), to: .neck).min() ?? .infinity
            if near > 0.95 { return true }
        }
        return false
    }

    /// Serves and smashes are struck at full stretch, so contact is where the hitting hand is
    /// highest. (Seen from behind, the hand can look fastest in the follow-through, after contact.)
    public static func refineOverheadContact(_ w: SwingWindow, kin: Kinematics, side: Side) -> SwingWindow {
        let fs = kin.sampleRate
        let lo = max(w.backswingEnd + 1, w.contact - Int(((w.turn == nil ? 0.3 : 0.1) * fs).rounded()))
        let hi = min(kin.frameCount - 1, w.contact + Int((0.1 * fs).rounded()))
        guard lo <= hi else { return w }
        // The turn of the trunk tells the moment quite well. A hand that is only seen before and after it says less.
        if w.turn != nil, kin.observed(.wrist(side), lo...hi) < 0.7 { return w }
        var best: (h: Double, f: Int)? = nil
        for f in lo...hi {
            guard let h = kin.height(.wrist(side), f) else { continue }
            if best == nil || h > best!.h { best = (h, f) }
        }
        guard let best else { return w }
        var out = w
        out.contact = best.f
        out.end = max(out.end, best.f + 1)
        return out
    }

    /// What speaks for one hand or the other as the hitting hand.
    public struct HandEvidence: Sendable, Equatable {
        public var side: Side
        /// 0–1: the share of the evidence that agrees.
        public var confidence: Double
        /// Whether that rests on more than which hand was faster: on tosses, and on balls hit next to one hand.
        public var isStrong: Bool
    }

    /// Infers the hitting hand.
    ///
    /// Best evidence first: the hand that tosses a serve is the other one; where the hands are apart, the one at the
    /// ball hits it; and the faster hand. With both hands on the racket neither place nor speed tells them apart: what
    /// does then is the side, because two-handed strokes are backhands. Nine in ten players are right-handed, so ties go right.
    /// - Parameters:
    ///   - rear: whether the camera is straight behind (true) or in front (false); nil: neither, or not known.
    ///   - facing: which way the player looks towards the net in the picture (+1 = right, −1 = left, 0 = not across it).
    public static func dominantSide(kin: Kinematics, swings: [SwingWindow], tosses: [BallToss] = [], rear: Bool? = nil, facing: Double = 0) -> HandEvidence? {
        var all = [Side.left: 0.0, .right: 0.2], strong = [Side.left: 0.0, .right: 0.0]
        func vote(_ side: Side, _ weight: Double, isStrong: Bool = true) {
            all[side]! += weight
            if isStrong { strong[side]! += weight }
        }
        for t in tosses { vote(t.hand.opposite, t.isComplete ? 3 : 2) }
        let fs = kin.sampleRate
        for s in swings {
            // The arm that tosses, and both hands at the hit: that was the serve, for which the toss has spoken.
            let time = kin.times[s.contact]
            if tosses.contains(where: { time > $0.releaseTime - 0.6 && time < $0.contactTime + 0.15 }) { continue }
            if tosses.isEmpty, let arm = tossingArm(before: s.contact, kin: kin) { vote(arm.opposite, 1.5); continue }
            if let turn = s.turn, facing != 0, let hand = BodySwings.hittingHand(turn, kin: kin, facing: facing) { vote(hand.side, hand.weight, isStrong: false); continue }
            if StrokeClassifier.isTwoHanded(s, kin: kin), s.launch != nil || StrokeClassifier.handsWereTogether(before: s.contact, kin: kin) {
                if let l = s.launch, let rear, let neck = kin.series.point(.neck, l.frame), kin.heightPx[l.frame] > 1 {
                    let x = (l.position.x - neck.x) / kin.heightPx[l.frame] * (rear ? 1 : -1)
                    if abs(x) > 0.2 { vote(x < 0 ? .right : .left, 1) }
                }
                continue
            }
            if let l = s.launch, let near = nearestHand(to: l, kin: kin), (kin.distance(.leftWrist, .rightWrist, l.frame) ?? 0) > 0.2,
               Side.allCases.allSatisfy({ kin.observed(.wrist($0), (l.frame - Int(0.05 * fs))...(l.frame + Int(0.05 * fs))) > 0.4 }) { vote(near, 1.5) }
            let half = max(1, Int(0.1 * fs)), range = max(0, s.contact - half)...min(kin.frameCount - 1, s.contact + half)
            let l = Stats.max(Array(kin.wristSpeed(.left)[range])) ?? 0
            let r = Stats.max(Array(kin.wristSpeed(.right)[range])) ?? 0
            guard max(l, r) > 1.15 * min(l, r) else { continue }
            let faster: Side = l > r ? .left : .right
            // Where a hand was hidden, its speed is only an idea. And without a ball it may have been no stroke at all: that
            // is the likelier the less far the hand went.
            let seen = Side.allCases.map { kin.observed(.wrist($0), range) }.min() ?? 0
            let size = s.launch != nil ? 1 : ((travel(kin, side: faster, around: s.contact) - 0.2) / 0.3).clamped(to: 0...1)
            vote(faster, (seen > 0.6 ? 1 : 0.3) * size, isStrong: false)
        }
        guard all[.left]! + all[.right]! > 0.3 else { return nil }
        let side: Side = all[.left]! > all[.right]! ? .left : .right
        return HandEvidence(side: side, confidence: all[side]! / (all[.left]! + all[.right]!), isStrong: strong[side]! >= 3 && strong[side]! > 4 * strong[side.opposite]!)
    }
}

/// Detects the small preparatory hop (split step) before a stroke: both feet leave the ground together and the hips go up with them.
/// (On tiptoe or in small steps the feet come up as well, but the hips hardly do.)
public enum SplitStepDetector {
    /// Whether there was one; `frame` is when the hips were highest, nil = there was none.
    struct Finding { var frame: Int? }

    /// How far feet and hips rise in a hop, body heights (professionals: feet 0.04–0.07, hips 0.07–0.11), and what is too little for one.
    private static let hop = (feet: 0.03, hips: 0.05), none = (feet: 0.02, hips: 0.025)

    public static func detect(kin: Kinematics, contact: Int) -> Bool? { find(kin: kin, contact: contact).map { $0.frame != nil } }

    /// Nil if the feet weren't seen well enough, or if it could be one or not.
    static func find(kin: Kinematics, contact: Int) -> Finding? {
        let fs = kin.sampleRate, n = kin.frameCount
        let a = contact - Int((1.9 * fs).rounded()), b = contact - Int((0.3 * fs).rounded())
        guard a >= 0, b > a + 3 else { return nil }
        let side = max(2, Int((0.25 * fs).rounded()))
        func y(_ j: Joint, _ f: Int) -> Double? { f >= 0 && f < n ? kin.series.point(j, f)?.y : nil }
        /// How far a foot is above where it stood shortly before and after (which cancels walking towards the camera or away from it).
        func lift(_ j: Joint, _ f: Int) -> Double? {
            guard let here = y(j, f), let before = (f - 2 * side...f - side / 2).compactMap({ y(j, $0) }).max(),
                  let after = (f + side / 2...f + 2 * side).compactMap({ y(j, $0) }).max() else { return nil }
            return (0.5 * (before + after) - here) / kin.heightPx[f]
        }
        var best: (frame: Int, hips: Double)?, valid = 0, isUnclear = false
        for f in a...b {
            guard kin.heightPx[f] > 1, let l = lift(.leftAnkle, f), let r = lift(.rightAnkle, f),
                  let here = y(.root, f), let before = y(.root, max(0, f - side)), let after = y(.root, min(n - 1, f + side)) else { continue }
            valid += 1
            let feet = min(l, r), hips = (0.5 * (before + after) - here) / kin.heightPx[f]
            if feet >= hop.feet, hips >= hop.hips { if hips > best?.hips ?? 0 { best = (f, hips) } }
            else if feet >= none.feet, hips >= none.hips { isUnclear = true }
        }
        if let best { return Finding(frame: best.frame) }
        return isUnclear || Double(valid) < 0.6 * Double(b - a) ? nil : Finding(frame: nil)
    }
}
