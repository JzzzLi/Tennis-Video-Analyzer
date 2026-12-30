import Foundation
import CoreGraphics

/// Follows every detected person across frames and picks out "the player" (you):
/// by default the largest, most persistently visible person, or the person at a point the user tapped.
///
/// People are not followed from picture to picture: one bad detection (half a body, or limbs of two people taken for one)
/// would be enough to lose somebody to whoever stands next to them. Instead the whole video is searched for the best way
/// through all detections: the one that collects most without leaps. Those that don't fit are left out.
public final class PlayerTracker {

    /// One person for as long as they were followed without a longer gap.
    fileprivate struct Track {
        let id: Int
        var frames: [Int: Skeleton]
        var firstFrame: Int
        var lastFrame: Int
        var score: Double           // Σ (box height × confidence)
    }

    /// A body in a picture: where its joints are, for comparing it quickly with others.
    private struct Body {
        let center: Vec2, height: Double
        let joints: [Vec2?]

        init?(_ s: Skeleton) {
            guard let d = PlayerTracker.describe(s) else { return nil }
            center = d.center; height = d.height
            joints = Joint.allCases.map { s[$0] }
        }
    }

    /// One detection of somebody in one frame.
    private struct Node {
        let frame: Int
        let skeleton: Skeleton
        let seen: Skeleton?         // in the picture itself, if the camera moved
        let height: Double
        let score: Double
        var edges: Range<Int>       // the ways that lead here
    }

    private var nodes: [Node] = []
    private var from: [Int] = [], cost: [Double] = []       // of every way: the node it comes from, and what it costs
    private var recent: [Range<Int>] = []                   // the nodes of the last frames, newest last,
    private var bodies: [(there: Body, here: Body?)] = []   // and what they are compared by (kept no longer than needed)
    private let maxGapFrames: Int
    private let frameRate: Double

    public init(frameRate: Double) {
        self.frameRate = frameRate
        maxGapFrames = max(3, Int((0.5 * frameRate).rounded()))
    }

    /// Frequent cuts or trips out of frame can exhaust the track search.
    /// Retry missing clips or long untracked stretches of an uncut match.
    /// Require a sustained, similarly sized player on the same half.
    static func recoverMissingClips(_ frames: inout [Skeleton?], candidates: [[Skeleton]], edits: [Int],
                                    frameRate: Double, camera: CourtCamera) {
        func nearHeight(_ s: Skeleton) -> Double? {
            guard let foot = s[.leftAnkle] ?? s[.rightAnkle], let p = camera.ground(at: foot),
                  (-4...CourtModel.netY - 1).contains(p.y), abs(p.x) < CourtModel.doublesHalfWidth + 2 else { return nil }
            return describe(s)?.height
        }
        var gaps: [Range<Int>] = []
        var start = 0
        if edits.isEmpty {
            // Avoid filling brief occlusions with a passer-by. Short clips
            // already get an exhaustive search in the initial tracking pass.
            guard Double(frames.count) >= 120 * frameRate else { return }
            for i in frames.indices where frames[i] != nil {
                if Double(i - start) >= 3 * frameRate { gaps.append(start..<i) }
                start = i + 1
            }
            if Double(frames.count - start) >= 3 * frameRate { gaps.append(start..<frames.count) }
        } else {
            for end in edits + [frames.count] {
                if end > start, !frames[start..<end].contains(where: { $0 != nil }) { gaps.append(start..<end) }
                start = end
            }
        }
        guard !gaps.isEmpty else { return }
        let known = frames.compactMap { $0 }
        let sizes = known.compactMap(nearHeight)
        guard sizes.count * 2 >= known.count, let usual = Stats.median(sizes), usual > 0 else { return }
        let minimum = max(6, Int(frameRate * (edits.isEmpty ? 1.5 : 0.4)))
        for gap in gaps {
            let clip = PlayerTracker(frameRate: frameRate)
            for i in gap { clip.add(frame: i, candidates: candidates[i]) }
            let track = clip.mainPlayer(hint: nil)
            let heights = track.values.compactMap(nearHeight)
            guard heights.count >= minimum, heights.count * 2 >= track.count,
                  let height = Stats.median(heights), (0.6...1.6).contains(height / usual) else { continue }
            for (i, person) in track { frames[i] = person }
        }
    }

    fileprivate static func describe(_ s: Skeleton) -> (center: Vec2, height: Double)? {
        guard let box = s.boundingBox else { return nil }
        // Use the torso centre when available: it is steadier than the box centre while swinging.
        let c = s.rootPoint.flatMap { r in s.neckPoint.map { Vec2.midpoint($0, r) } } ?? Vec2(box.center)
        return (c, max(Double(box.height), Double(box.width) * 0.8))
    }

    /// Where somebody is and how large, over several frames.
    fileprivate static func look(_ skeletons: [Skeleton]) -> (center: Vec2, height: Double)? {
        let all = skeletons.compactMap(describe)
        guard let x = Stats.median(all.map(\.center.x)), let y = Stats.median(all.map(\.center.y)), let h = Stats.median(all.map(\.height)) else { return nil }
        return (Vec2(x, y), h)
    }

    /// How far a body got from one picture to another, in body heights, and how much larger it became. That is what most of its
    /// joints say: in a blurred picture some are often found in quite a wrong place. Nil if it is much too far.
    private static func change(from a: Body, to b: Body) -> (way: Double, growth: Double)? {
        let size = max(a.height, b.height)
        guard a.center.distance(to: b.center) < 1.6 * size else { return nil }
        return withUnsafeTemporaryAllocation(of: Double.self, capacity: 4 * Joint.count) { all in
            var n = 0
            for i in 0..<Joint.count {
                guard let p = a.joints[i], let q = b.joints[i] else { continue }
                all[n] = p.x; all[Joint.count + n] = p.y; all[2 * Joint.count + n] = q.x; all[3 * Joint.count + n] = q.y
                n += 1
            }
            guard n >= 5 else { return (a.center.distance(to: b.center) / size, abs(log(b.height / a.height))) }
            return withUnsafeTemporaryAllocation(of: Double.self, capacity: n) { some in
                func median(_ value: (Int) -> Double) -> Double {
                    // (So few numbers are sorted fastest one by one.)
                    for i in 0..<n {
                        let v = value(i)
                        var k = i
                        while k > 0, some[k - 1] > v { some[k] = some[k - 1]; k -= 1 }
                        some[k] = v
                    }
                    return n % 2 == 1 ? some[n / 2] : (some[n / 2 - 1] + some[n / 2]) / 2
                }
                let x = 0, y = Joint.count, u = 2 * Joint.count, v = 3 * Joint.count
                let old = Vec2(median { all[x + $0] }, median { all[y + $0] }), new = Vec2(median { all[u + $0] }, median { all[v + $0] })
                let before = median { Vec2(all[x + $0], all[y + $0]).distance(to: old) }, after = median { Vec2(all[u + $0], all[v + $0]).distance(to: new) }
                guard before > 0, after > 0 else { return nil }
                return (Vec2(median { all[u + $0] - all[x + $0] }, median { all[v + $0] - all[y + $0] }).length / size, abs(log(after / before)))
            }
        }
    }

    /// What it costs to take two detections for the same person: as many seconds as it must be worth. Nil if they can't be.
    private func price(from a: (there: Body, here: Body?), to b: (there: Body, here: Body?), frames: Int) -> Double? {
        let time = Double(frames) / frameRate
        func price(_ c: (way: Double, growth: Double)?) -> Double? {
            // (Nobody runs faster than some five body heights a second.)
            guard let c, c.way < min(1.2, 0.3 + 6 * time), c.growth < 0.6 else { return nil }
            return 0.05 * c.way + 0.05 * time + 2 * max(0, c.way - 0.1 - 5 * time) + max(0, c.growth - 0.15 - time)
        }
        // A camera that whips round is not always followed exactly. Whoever it points at then still stays where they are in
        // the picture.
        let there = price(Self.change(from: a.there, to: b.there))
        guard there ?? 1 > 0.05, let p = a.here, let q = b.here, let here = price(Self.change(from: p, to: q)) else { return there }
        return min(there ?? .infinity, here)
    }

    /// How far two detections are apart, in body heights.
    private func step(from a: Int, to b: Int) -> Double? {
        func way(_ a: Skeleton?, _ b: Skeleton?) -> Double? {
            guard let p = a.flatMap(Body.init), let q = b.flatMap(Body.init) else { return nil }
            return Self.change(from: p, to: q)?.way
        }
        return [way(nodes[a].skeleton, nodes[b].skeleton), way(nodes[a].seen, nodes[b].seen)].compactMap { $0 }.min()
    }

    /// Feed all people detected in frame `f` (frames must be added in increasing order).
    /// - Parameter seen: the same people as they were in the picture itself, if the movement of the camera was taken out.
    public func add(frame f: Int, candidates: [Skeleton], seen: [Skeleton]? = nil) {
        let start = nodes.count
        for (k, s) in candidates.enumerated() {
            guard let there = Body(s) else { continue }
            let own = seen.flatMap { $0.count == candidates.count ? $0[k] : nil }, body = (there: there, here: own.flatMap(Body.init))
            let firstEdge = from.count, firstBody = nodes.count - bodies.count
            var good = 0
            for frame in recent.reversed() {
                guard let first = frame.first, f - nodes[first].frame <= maxGapFrames, good < 2 else { break }
                var isGood = false
                for i in frame {
                    guard let c = price(from: bodies[i - firstBody], to: body, frames: f - nodes[i].frame) else { continue }
                    from.append(i); cost.append(c)
                    if c < 0.05 { isGood = true }
                }
                if isGood { good += 1 }
            }
            nodes.append(Node(frame: f, skeleton: s, seen: own, height: there.height, score: there.height * s.meanConfidence, edges: firstEdge..<from.count))
            bodies.append(body)
        }
        if nodes.count > start { recent.append(start..<nodes.count) }
        if recent.count > 2 * maxGapFrames + 8 {
            recent.removeFirst(maxGapFrames)
            bodies.removeFirst(bodies.count - (nodes.count - recent[0].lowerBound))
        }
    }

    /// Everybody, one after the other: first the one who is seen most and nearest.
    private func followed() -> [Track] {
        var free = [Bool](repeating: true, count: nodes.count), tracks: [Track] = []
        var value = [Double](repeating: 0, count: nodes.count), before = [Int](repeating: -1, count: nodes.count)
        while tracks.count < 24 {
            var best = -1
            for i in nodes.indices where free[i] {
                let node = nodes[i]
                value[i] = 0; before[i] = -1
                for e in node.edges where free[from[e]] {
                    // What a second of this person is worth.
                    let v = value[from[e]] - cost[e] * frameRate * 0.5 * max(node.height, nodes[from[e]].height)
                    if v > value[i] { value[i] = v; before[i] = from[e] }
                }
                value[i] += node.score
                if best < 0 || value[i] > value[best] { best = i }
            }
            guard best >= 0, tracks.isEmpty || value[best] > 0.02 * tracks[0].score else { break }
            var t = Track(id: tracks.count, frames: [:], firstFrame: nodes[best].frame, lastFrame: nodes[best].frame, score: 0), i = best
            func take(_ i: Int) {
                t.frames[nodes[i].frame] = nodes[i].skeleton
                t.score += nodes[i].score
                free[i] = false
            }
            while i >= 0 {
                take(i)
                t.firstFrame = nodes[i].frame
                let earlier = before[i]
                // A leap is cheaper with some time for it, so the way leaves out the pictures around a cut in the video. But the person
                // is in them, at the old place or at the new one: that shows when exactly it was cut.
                if earlier >= 0, nodes[i].frame - nodes[earlier].frame > 1, step(from: earlier, to: i).map({ $0 > 0.25 }) ?? true {
                    var new = i, old = earlier
                    while let k = nodes[new].edges.lazy.filter({ self.cost[$0] < 0.03 }).map({ self.from[$0] }).first(where: { free[$0] && nodes[$0].frame > nodes[earlier].frame }) {
                        take(k); new = k
                    }
                    while let k = ((old + 1)..<new).first(where: { free[$0] && nodes[$0].frame > nodes[old].frame && nodes[$0].frame < nodes[new].frame && (step(from: old, to: $0) ?? 1) < 0.03 }) {
                        take(k); old = k
                    }
                }
                i = earlier
            }
            tracks.append(t)
        }
        return tracks
    }

    /// One person: all the tracks between which they were not detected for a moment.
    private final class Person {
        var frames: [Int: Skeleton]
        var firstFrame: Int
        var lastFrame: Int
        var score: Double

        init(_ t: Track) {
            frames = t.frames
            firstFrame = t.firstFrame; lastFrame = t.lastFrame
            score = t.score
        }

        func add(_ t: Track) {
            frames.merge(t.frames) { mine, _ in mine }
            firstFrame = min(firstFrame, t.firstFrame); lastFrame = max(lastFrame, t.lastFrame)
            score += t.score
        }

        /// In how many frames both are in the picture.
        func together(with other: Person) -> Int {
            let (small, large) = frames.count < other.frames.count ? (frames, other.frames) : (other.frames, frames)
            return small.keys.reduce(0) { $0 + (large[$1] == nil ? 0 : 1) }
        }

        /// Where in the picture and how large this person usually is.
        lazy var usual: (center: Vec2, height: Double)? = {
            let keys = frames.keys.sorted()
            return PlayerTracker.look(stride(from: 0, to: keys.count, by: max(1, keys.count / 200)).compactMap { frames[keys[$0]] })
        }()
    }

    /// For so many frames one person can be detected twice.
    private var brief: Int { max(2, maxGapFrames / 5) }

    /// Starts with a track and adds the ones that go on where it ends or begins, at the same place and of the same size.
    private func stitched(from seed: Track, _ all: [Track], used: inout Set<Int>) -> Person {
        let person = Person(seed)
        used.insert(seed.id)
        let maxStitchGap = maxGapFrames * 3, brief = brief, few = max(3, maxGapFrames / 2)
        while true {
            var best: (track: Track, distance: Double)? = nil
            for t in all where !used.contains(t.id) {
                /// One goes on at `later` where the other one ended at `earlier`. (For a moment both can be there.) Tracks end with
                /// detections gone wrong, so what counts is how they looked over a few pictures.
                func consider(_ first: [Int: Skeleton], endingAt earlier: Int, _ second: [Int: Skeleton], from later: Int) {
                    guard later - earlier <= maxStitchGap, later >= earlier - brief,
                          let a = Self.look((0..<few).compactMap { first[earlier - $0] }), let b = Self.look((0..<few).compactMap { second[later + $0] }) else { return }
                    let ratio = b.height / a.height, d = a.center.distance(to: b.center) / max(a.height, b.height)
                    if ratio > 0.6, ratio < 1.6, d < 1.0, best == nil || d < best!.distance { best = (t, d) }
                }
                consider(person.frames, endingAt: person.lastFrame, t.frames, from: t.firstFrame)
                consider(t.frames, endingAt: t.lastFrame, person.frames, from: person.firstFrame)
            }
            guard let t = best?.track else { return person }
            used.insert(t.id)
            person.add(t)
        }
    }

    /// Players walk out of the picture to pick up balls, and come back somewhere else. Whoever is about as large and
    /// never in the picture at the same time is taken for the player, unless they are more likely one of the others.
    private func returns(of player: Person, among others: [Person]) -> [Person] {
        guard let usual = player.usual else { return [] }
        func difference(_ a: (center: Vec2, height: Double), _ b: (center: Vec2, height: Double)) -> Double {
            2 * abs(log(a.height / b.height)) + 0.3 * a.center.distance(to: b.center) / max(a.height, b.height)
        }
        let strangers = others.filter { $0.together(with: player) > brief }.compactMap(\.usual)
        let possible = others.compactMap { p -> (person: Person, difference: Double)? in
            guard p.frames.count >= maxGapFrames, let place = p.usual, place.height > 0.6 * usual.height, place.height < 1.6 * usual.height else { return nil }
            let d = difference(place, usual)
            return strangers.contains { difference(place, $0) < d } ? nil : (p, d)
        }
        var found: [Person] = []
        for (p, _) in possible.sorted(by: { $0.difference < $1.difference }) where ([player] + found).allSatisfy({ $0.together(with: p) <= brief }) { found.append(p) }
        return found
    }

    /// Frames of the main player. `hint` = (frame index, display point) the user tapped, if any.
    public func mainPlayer(hint: (frame: Int, point: Vec2)? = nil) -> [Int: Skeleton] {
        let all = followed()
        guard !all.isEmpty else { return [:] }

        // Tracks end when somebody is hidden or not detected for a moment: put them together again. Whoever was
        // pointed at comes first, then those seen most and nearest to the camera.
        var used = Set<Int>(), people: [Person] = []
        if let hint {
            // The track whose skeleton at (or nearest to) the hinted frame is closest to the tapped point.
            func distance(_ t: Track) -> Double {
                let nearest = t.frames.keys.min { abs($0 - hint.frame) < abs($1 - hint.frame) }
                guard let k = nearest, abs(k - hint.frame) <= maxGapFrames * 4,
                      let sk = t.frames[k], let box = sk.boundingBox else { return .infinity }
                if box.insetBy(dx: -box.width * 0.15, dy: -box.height * 0.1).contains(hint.point.cgPoint) { return 0 }
                return Vec2(box.center).distance(to: hint.point) / Double(box.height)
            }
            let distances = all.map { ($0, distance($0)) }
            if let (chosen, d) = distances.min(by: { $0.1 < $1.1 }), d.isFinite { people.append(stitched(from: chosen, all, used: &used)) }
        }
        let isPointedAt = !people.isEmpty
        for t in all.sorted(by: { $0.score > $1.score }) where !used.contains(t.id) && (people.isEmpty || t.frames.count >= maxGapFrames / 2) {
            people.append(stitched(from: t, all, used: &used))
        }

        // The player is the one who is seen most and nearest, counting everything until the end of the video.
        func everything(of p: Person) -> [Person] { [p] + returns(of: p, among: people.filter { $0 !== p }) }
        func total(_ parts: [Person]) -> Double { parts.reduce(0) { $0 + $1.score } }
        let largest = people.sorted { $0.score > $1.score }, lasting = largest.filter { $0.frames.count >= maxGapFrames }
        let parts = isPointedAt ? everything(of: people[0])
            : (lasting.isEmpty ? largest.prefix(1) : lasting.prefix(8)).map(everything).max { total($0) < total($1) } ?? []
        // Where one person was detected twice, the longer part counts.
        return parts.sorted { $0.score > $1.score }.reduce(into: [:]) { $0.merge($1.frames) { first, _ in first } }
    }
}

/// Repairs momentary left/right label flips (a common failure of 2D pose models, especially
/// when the player is seen from behind) by checking which labelling is more consistent with
/// the previous frame. Arms, legs and head are checked independently.
public enum LeftRightRepair {
    /// Fixes frames where the pose detector swapped left and right (common when the player is
    /// seen from behind or side-on). For each body part (arms, legs, head) it chooses, over the
    /// whole sequence at once, the labelling that makes the motion smoothest: a two-state dynamic
    /// programme (kept / swapped) whose transition cost is how far the joints jump between frames.
    /// A small cost per swapped frame keeps the detector's own labels unless the evidence is clear.
    /// Deciding globally means one missed glitch cannot flip everything after it.
    /// Arms and legs are handled by `LimbTracker`, which also deals with duplicated and misplaced joints.
    public static let head: [(Joint, Double)] = [(.leftEye, 1), (.rightEye, 1), (.leftEar, 1), (.rightEar, 1)]

    public static func repair(_ frames: inout [Skeleton?], maxGapFrames: Int = 6, groups: [[(Joint, Double)]] = [head]) {
        let n = frames.count
        guard n > 1 else { return }
        for group in groups {
            // cost[i][0] = kept, cost[i][1] = swapped; back[i][s] = best previous state.
            var cost = [[Double]](repeating: [0, 0], count: n)
            var back = [[Int]](repeating: [0, 1], count: n)
            var prevIndex: Int? = nil
            for i in 0..<n {
                guard let cur = frames[i] else {
                    cost[i] = i > 0 ? cost[i - 1] : [0, 0]
                    back[i] = [0, 1]
                    continue
                }
                let scale = max(20, cur.boundingBox.map { Double($0.height) } ?? 100)
                let swapPenalty = 0.05
                var same = 0.0, flip = 0.0, wsum = 0.0
                if let pi = prevIndex, i - pi <= maxGapFrames, let prev = frames[pi] {
                    for (j, w) in group {
                        guard let a = cur[j], let aSwapped = cur[j.mirrored], let b = prev[j] else { continue }
                        same += w * a.distance(to: b) / scale
                        flip += w * aSwapped.distance(to: b) / scale
                        wsum += w
                    }
                }
                let base = prevIndex.map { cost[$0] } ?? [0, 0]
                if wsum >= 2 {
                    same /= wsum; flip /= wsum
                    for st in 0..<2 {
                        let fromSame = base[st] + same          // previous frame in the same state
                        let fromOther = base[1 - st] + flip     // previous frame in the other state
                        cost[i][st] = min(fromSame, fromOther) + (st == 1 ? swapPenalty : 0)
                        back[i][st] = fromSame <= fromOther ? st : 1 - st
                    }
                } else {
                    // No link to the previous frame: start fresh, preferring the detector's labels.
                    let m = min(base[0], base[1])
                    cost[i] = [m, m + swapPenalty]
                    back[i] = [base[0] <= base[1] ? 0 : 1, base[0] <= base[1] ? 0 : 1]
                }
                prevIndex = i
            }
            // Backtrack over the frames that have a skeleton.
            let present = frames.indices.filter { frames[$0] != nil }
            guard let last = present.last else { continue }
            var state = cost[last][0] <= cost[last][1] ? 0 : 1
            for k in stride(from: present.count - 1, through: 0, by: -1) {
                let i = present[k]
                if state == 1, var sk = frames[i] {
                    sk.swapLeftRight(group.map { $0.0 })
                    frames[i] = sk
                }
                state = back[i][state]
            }
        }
    }
}
