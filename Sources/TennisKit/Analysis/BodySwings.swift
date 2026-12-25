import Foundation

/// A stroke told from how the player's trunk turns.
struct BodySwing: Sendable, Hashable, Codable {
    /// The frame in which the ball is hit, as well as the body tells.
    var frame: Int
    /// +1: the player's right side comes from the left to the right of the picture, −1: the other way round.
    var direction: Double
    /// How far the trunk turned: 1 = from square-on to side-on, 2 = all the way round.
    var size: Double
    /// The other hand tossed the ball first.
    var isServe = false
    /// The frame in which the trunk had gone a quarter of the way.
    var start = 0
    /// When the hands came past the trunk (in frames), if that was seen.
    var passing: Double? = nil

    /// The frame in which the ball is hit. It is hit in front of the body, so just after the hands came past the trunk. The trunk
    /// itself unwinds into a forehand, follows the arms after a backhand, and turns before a serve while the racket still drops
    /// behind the back. (By how much was measured on match play, picture by picture.)
    static func contact(start: Int, passing: Double?, type: StrokeType, sampleRate fs: Double) -> Int {
        let behind = switch type {
        case .forehand, .forehandVolley: -0.02
        case .backhand, .backhandVolley: 0.125
        case .serve, .overhead: -0.13
        case .unknown: 0.05
        }
        let usual = Double(start) - behind * fs
        guard let passing, !type.isOverhead, case let hands = passing + 0.07 * fs, abs(hands - usual) < 0.2 * fs else { return Int(usual.rounded()) }
        return Int(((hands + usual) / 2).rounded())
    }
}

/// Finds strokes seen from the side or diagonally by the turn of the trunk.
///
/// While the racket is taken back, chest or back face the camera; after the hit the other one does: within a few pictures
/// shoulders and hips change places. The hands say the same, but at the very moment they are a blur, at few pictures a
/// second they are not seen at all, and in a hurry they are mixed up. The trunk is always there.
enum BodySwings {
    /// How shoulders and hips stand to the camera: +1 = the back is seen square-on, −1 = the chest, 0 = side-on.
    private static func shoulders(_ kin: Kinematics, at f: Int) -> Double? { width(kin, .leftShoulder, .rightShoulder, kin.trueShoulderWidth, at: f) }
    private static func hips(_ kin: Kinematics, at f: Int) -> Double? { width(kin, .leftHip, .rightHip, kin.trueHipWidth, at: f) }

    private static func width(_ kin: Kinematics, _ left: Joint, _ right: Joint, _ full: Double, at f: Int) -> Double? {
        guard let a = kin.series.point(left, f), let b = kin.series.point(right, f), kin.heightPx[f] > 1, full > 0 else { return nil }
        return ((b.x - a.x) / (kin.heightPx[f] * BodyModel.torsoRatio * full)).clamped(to: -1...1)
    }

    /// The same for the trunk as a whole. NaN where it wasn't seen.
    static func turn(_ kin: Kinematics, at f: Int) -> Double {
        switch (shoulders(kin, at: f), hips(kin, at: f)) {
        case let (s?, h?): return 0.6 * s + 0.4 * h
        case let (s?, nil): return s
        case let (nil, h?): return h
        default: return .nan
        }
    }

    static func turn(_ kin: Kinematics) -> [Double] { (0..<kin.frameCount).map { turn(kin, at: $0) } }

    /// How it stood while the racket was taken back.
    static func woundUp(_ kin: Kinematics, before contact: Int) -> Double? {
        let seen = (max(0, contact - Int(0.35 * kin.sampleRate))...max(0, contact)).map { turn(kin, at: $0) }.filter(\.isFinite)
        return seen.count >= 2 ? Stats.median(seen) : nil
    }

    /// How the trunk stood just before a moment and just after it.
    static func step(_ turn: [Double], at f: Int, sampleRate fs: Double, before: ClosedRange<Double> = 0...0.35, after: ClosedRange<Double> = 0.1...0.45) -> (before: Double, after: Double)? {
        func middle(_ a: Double, _ b: Double) -> Double? {
            let first = max(0, f + Int((a * fs).rounded())), last = min(turn.count - 1, f + Int((b * fs).rounded()))
            guard first <= last else { return nil }
            let seen = turn[first...last].filter(\.isFinite)
            return seen.count >= 2 ? Stats.median(seen) : nil
        }
        guard f >= 0, f < turn.count, let a = middle(-before.upperBound, -before.lowerBound), let b = middle(after.lowerBound, after.upperBound) else { return nil }
        return (a, b)
    }

    /// - Parameters:
    ///   - side: the hitting hand, if it is known: a turn while that hand rests is no stroke.
    ///   - resting: how the trunk looks while the player faces the net: 0 from the side, up to 1 from behind, −1 from in front.
    static func find(_ kin: Kinematics, side: Side?, resting: Double = 0) -> [BodySwing] {
        let n = kin.frameCount, fs = kin.sampleRate, turn = turn(kin)
        guard n > 8 else { return [] }
        var found = serves(kin, turn: turn, side: side)

        // Shoulders and hips are also looked at on their own. While the arms are a blur, left and right are sometimes mixed up in one
        // of them for a while, and then only the other one shows the turn. That one has to be larger to count.
        let looks: [(turn: [Double], least: Double)] = [(turn, 0.7), ((0..<n).map { shoulders(kin, at: $0) ?? .nan }, 0.95), ((0..<n).map { hips(kin, at: $0) ?? .nan }, 0.95)]
        /// What the clearest of them shows around a frame: how far it turned (from where, and which one).
        let steps = (0..<n).map { f -> (size: Double, before: Double, look: Int)? in
            looks.indices.compactMap { i -> (size: Double, before: Double, look: Int)? in
                guard let s = step(looks[i].turn, at: f, sampleRate: fs), case let size = s.after - s.before, abs(size) >= looks[i].least else { return nil }
                // A stroke starts from where the player has turned away from the net; taking the racket back starts from facing it.
                // (Diagonally, turning one way hardly shows: then it looks as square-on as before.)
                let sign: Double = size > 0 ? 1 : -1, room = 1 - max(0, -resting * sign)
                return (resting - s.before) * sign >= 0.5 * room ? (size * looks[0].least / looks[i].least, s.before, i) : nil
            }.max { abs($0.size) < abs($1.size) }
        }
        let sizes = steps.map { $0?.size ?? 0 }, window = max(1, Int(0.3 * fs))
        for f in 0..<n {
            guard let s = steps[f], case let size = s.size else { continue }
            let near = max(0, f - window)...min(n - 1, f + window)
            guard !near.contains(where: { sizes[$0] * size > 0 && (abs(sizes[$0]) > abs(size) || abs(sizes[$0]) == abs(size) && $0 < f) }) else { continue }
            let direction: Double = size > 0 ? 1 : -1, way = size * looks[s.look].least / looks[0].least
            guard let start = departure(looks[s.look].turn, around: f, from: s.before, by: way, sampleRate: fs) else { continue }
            // (What kind of stroke it was is found out later, and the moment then corrected.)
            let passing = passing(kin, start: start)
            let hit = BodySwing.contact(start: start, passing: passing, type: .unknown, sampleRate: fs).clamped(to: 0...(n - 1))
            guard handsSwing(kin, side: side, around: hit) else { continue }
            found.append(BodySwing(frame: hit, direction: direction, size: abs(size), start: start, passing: passing))
        }
        // Nobody hits twice within a second: turning back to wait for the next ball looks like a small stroke the other way round.
        var kept: [BodySwing] = []
        for s in found.sorted(by: { ($0.isServe ? 1 : 0, $0.size) > ($1.isServe ? 1 : 0, $1.size) })
        where !kept.contains(where: { abs($0.frame - s.frame) < Int(1.25 * fs) }) { kept.append(s) }
        return kept.sorted { $0.frame < $1.frame }
    }

    /// The frame in which the trunk has gone a quarter of the way.
    private static func departure(_ turn: [Double], around f: Int, from: Double, by size: Double, sampleRate fs: Double) -> Int? {
        let seen = (max(0, f - Int(0.25 * fs))...min(turn.count - 1, f + Int(0.4 * fs))).filter { turn[$0].isFinite }
        func isOnTheWay(_ i: Int) -> Bool { (turn[i] - from) / size >= 0.25 }
        return zip(seen, seen.dropFirst()).first { isOnTheWay($0) && isOnTheWay($1) }?.0
    }

    /// When the hands come past the trunk.
    private static func passing(_ kin: Kinematics, start: Int) -> Double? {
        let fs = kin.sampleRate, n = kin.frameCount
        // Which way the hands go is the way the player faces. Both ways are tried; the one that is seen more often counts.
        var best: (frame: Double, width: Double)? = nil
        for way in [1.0, -1.0] {
            func rear(_ f: Int) -> Double? {
                Side.allCases.compactMap { side in
                    kin.series.rawConfidence[Joint.wrist(side).rawValue][f] > 0.15 ? kin.fromTrunk(.wrist(side), f).map { $0.x * way } : nil
                }.min()
            }
            let range = max(0, start - Int(0.3 * fs))...max(0, min(n - 1, start + Int(0.12 * fs)))
            let seen = range.compactMap { f in rear(f).map { (frame: f, x: $0) } }
            guard let back = seen.last(where: { $0.x < -0.05 }), let front = seen.first(where: { $0.frame > back.frame && $0.x > 0.02 }),
                  Double(front.frame - back.frame) <= max(1, 0.15 * fs), let far = seen.map(\.x).min(), far < -0.1 else { continue }
            let at = Double(back.frame) + Double(front.frame - back.frame) * (0 - back.x) / (front.x - back.x)
            if best == nil || front.x - far > best!.width { best = (at, front.x - far) }
        }
        return best?.frame
    }

    /// Which hand holds the racket, as far as a groundstroke seen from the side tells, and how clearly (0–1). For a forehand
    /// the hitting hand goes back alone, the other one points at the ball. With both hands back it is a backhand, and the
    /// racket comes from the other side of the body.
    static func hittingHand(_ swing: BodySwing, kin: Kinematics, facing: Double) -> (side: Side, weight: Double)? {
        guard !swing.isServe, facing != 0 else { return nil }
        let from: Side = swing.direction * facing > 0 ? .right : .left
        let fs = kin.sampleRate, conf = kin.series.rawConfidence
        // (Only until just before the hit: into a one-handed backhand the hitting hand then goes first, alone.)
        let ahead = (max(0, swing.frame - Int(0.45 * fs))...max(0, swing.frame - Int(0.12 * fs))).compactMap { f -> Double? in
            guard Side.allCases.allSatisfy({ conf[Joint.wrist($0).rawValue][f] > 0.25 }), let hand = kin.fromTrunk(.wrist(from), f),
                  let other = kin.fromTrunk(.wrist(from.opposite), f) else { return nil }
            return (other.x - hand.x) * facing
        }
        guard ahead.count >= 2, let apart = Stats.median(ahead), apart > -0.15 else { return nil }
        let clear = min(1, abs(apart - 0.15) / 0.12) * min(1, Double(ahead.count) / max(3, 0.2 * fs))
        return (apart > 0.15 ? from : from.opposite, clear)
    }

    /// Was the hitting hand clearly seen all the time? Then it tells more than the trunk.
    static func handIsSeen(_ kin: Kinematics, side: Side?, around f: Int) -> Bool {
        let fs = kin.sampleRate, range = max(0, f - Int(0.25 * fs))...max(0, min(kin.frameCount - 1, f + Int(0.2 * fs)))
        return (side.map { [$0] } ?? Side.allCases).allSatisfy { side in
            Double(range.filter { kin.series.rawConfidence[Joint.wrist(side).rawValue][$0] > 0.3 }.count) >= 0.9 * Double(range.count)
        }
    }

    /// Does the hitting hand go anywhere? (Somebody who turns round to walk back turns the trunk just as far.) A hand that isn't
    /// seen in the middle of it is a blur, and that says yes.
    private static func handsSwing(_ kin: Kinematics, side: Side?, around f: Int) -> Bool {
        let range = (f - Int(0.3 * kin.sampleRate))...(f + Int(0.3 * kin.sampleRate))
        return (side.map { [$0] } ?? Side.allCases).contains { side in
            let clear = range.filter { $0 >= 0 && $0 < kin.frameCount && kin.series.rawConfidence[Joint.wrist(side).rawValue][$0] > 0.4 }
            return Double(clear.count) < 0.6 * Double(range.count) || stride(from: -0.12, through: 0.12, by: 0.04).contains {
                StrokeDetector.travel(kin, side: side, around: (f + Int(($0 * kin.sampleRate).rounded())).clamped(to: 0...(kin.frameCount - 1))) > 0.25
            }
        }
    }

    /// Serves and smashes: one arm points up, hand above the head; once it comes down, the trunk turns round.
    private static func serves(_ kin: Kinematics, turn: [Double], side: Side?) -> [BodySwing] {
        let fs = kin.sampleRate, n = kin.frameCount
        func isUp(_ arm: Side, _ f: Int) -> Bool {
            guard kin.series.rawConfidence[Joint.wrist(arm).rawValue][f] > 0.3, let hand = kin.height(.wrist(arm), f),
                  let head = kin.height(.nose, f) ?? kin.height(.neck, f).map({ $0 + 0.11 }) else { return false }
            return hand > head + 0.02 && !(kin.series.rawConfidence[Joint.wrist(arm.opposite).rawValue][f] > 0.3 && (kin.height(.wrist(arm.opposite), f) ?? 0) > head)
        }
        var found: [BodySwing] = []
        for arm in Side.allCases where side == nil || arm == side!.opposite {
            let up = (0..<n).map { isUp(arm, $0) }
            // Where an arm that was up for a while is seen up for the last time.
            for f in 0..<n where up[f] && !(f + 1..<min(n, f + Int(0.25 * fs) + 1)).contains(where: { up[$0] }) {
                let before = max(0, f - Int(0.8 * fs))...f
                guard Double(before.filter { up[$0] }.count) >= max(3, 0.2 * fs), let from = Stats.median(turn[max(0, f - Int(0.4 * fs))...f].filter(\.isFinite)), abs(from) >= 0.45 else { continue }
                let after = (f + 1..<min(n, f + Int(0.55 * fs))).filter { turn[$0].isFinite }
                let sign: Double = from > 0 ? -1 : 1
                guard let most = after.map({ (turn[$0] - from) * sign }).max(), most > 0.6, let start = after.first(where: { (turn[$0] - from) * sign > 0.3 * most }) else { continue }
                let hit = BodySwing.contact(start: start, passing: nil, type: .serve, sampleRate: fs)
                found.append(BodySwing(frame: min(n - 1, hit), direction: sign, size: most, isServe: true, start: start))
            }
        }
        return found
    }
}
