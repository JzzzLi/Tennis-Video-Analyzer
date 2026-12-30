import Foundation

/// Rule-based stroke-type classification from 2D pose, combining several independent cues
/// whose reliability depends on the camera position.
public enum StrokeClassifier {

    public struct Result: Sendable {
        public var type: StrokeType
        public var confidence: Double
        /// The individual cue votes (+1 = forehand), for diagnostics.
        public var cues: [String: Double] = [:]
    }

    /// Is the ball hit above the head (a serve or smash)?
    static func isOverhead(_ w: SwingWindow, kin: Kinematics, side d: Side) -> Bool {
        // The ball's own height at contact settles it when it was seen (serves are hit at ~1.45 body heights).
        if let h = w.launch?.height, h.isFinite { return h > 1.15 }
        if let turn = w.turn { return turn.isServe }
        // The window reaches back a little because on serves the hand can look fastest just after contact.
        let fs = kin.sampleRate, c = w.contact
        let near = max(0, c - Int(0.3 * fs))...min(kin.frameCount - 1, c + Int(0.06 * fs))
        let wristTop = near.compactMap { kin.height(.wrist(d), $0) }.max() ?? 0
        let headH = kin.height(.nose, c) ?? kin.height(.neck, c).map { $0 + 0.11 } ?? 0.92
        if wristTop > headH + 0.07 { return true }
        // Up there the hand is a blur and often not found. After a toss the elbow says enough.
        guard StrokeDetector.tossingArm(before: c, kin: kin) == d.opposite else { return false }
        let elbowTop = near.compactMap { kin.height(.elbow(d), $0) }.max() ?? 0
        return max(wristTop, elbowTop + 0.05) > headH - 0.05
    }

    /// - Parameter place: where on the court the player stands (metres; y = 0 at their baseline), if that is known.
    public static func classify(_ w: SwingWindow, kin: Kinematics, geometry g: ViewGeometry, dominant d: Side,
                                previousContact: Int?, medianPeakSpeed: Double?, toss: BallToss? = nil, place: Vec2? = nil) -> Result {
        let view = g.view
        let fs = kin.sampleRate
        let nd = d.opposite
        let c = w.contact

        var cues: [String: Double] = [:]

        // ---- Overhead family: hitting hand clearly above the head at contact.
        cues["ballHeight"] = w.launch?.height ?? .nan
        if isOverhead(w, kin: kin, side: d) {
            // Serve or smash? Evidence for a serve: a ball toss (non-hitting hand well above the
            // head), standing still beforehand, the racket arm dropping low before the trophy
            // position, and no other shot in the previous seconds.
            var evidence = 0.0
            let tossRange = max(0, c - Int(2.5 * fs))...max(0, c - Int(0.3 * fs))
            let tossed = tossRange.contains { f in
                guard let hw = kin.height(.wrist(nd), f),
                      let hh = kin.height(.nose, f) ?? kin.height(.neck, f).map({ $0 + 0.11 }) else { return false }
                return hw > hh + 0.05
            }
            if toss != nil { evidence += 2 } else if tossed { evidence += 1 }
            let still = max(0, c - Int(2.0 * fs))..<max(0, c - Int(0.5 * fs))
            if still.count >= max(5, Int(0.6 * fs)) {
                let moving = Stats.mean(Array(kin.rootSpeed[still]).filter(\.isFinite)) ?? 0
                // Walking towards or away from the camera shows up as a change of apparent size.
                let sizes = Array(kin.heightPx[still]).filter { $0.isFinite && $0 > 1 }
                var scaleChange = 0.0
                if let lo = Stats.percentile(sizes, 10), let hi = Stats.percentile(sizes, 90), lo > 0 { scaleChange = hi / lo - 1 }
                evidence += (moving < 0.3 && scaleChange < 0.08) ? 1 : -1
            }
            let dropRange = max(0, c - Int(1.7 * fs))...max(0, c - Int(0.8 * fs))
            if let low = dropRange.compactMap({ kin.height(.wrist(d), $0) }).min(), low < 0.58 { evidence += 0.5 }
            if let previousContact {
                if Double(c - previousContact) / fs < 3.5 { evidence -= 1.5 }
            } else if Double(c) / fs < 2 {
                evidence += 1           // a clip cut close around one stroke: far more often a serve
            }
            // Serves are hit from the baseline, smashes mostly from well inside the court.
            if let place { evidence += place.y > 3 ? -1.5 : place.y < 1 ? 0.5 : 0 }
            cues["serveEvidence"] = evidence
            if evidence >= 1 { return Result(type: .serve, confidence: min(0.95, 0.5 + 0.18 * evidence), cues: cues) }
            return Result(type: .overhead, confidence: min(0.9, 0.55 + 0.15 * (1 - evidence)), cues: cues)
        }

        // ---- Volley or groundstroke: volleys are punched — a compact take-back and almost no
        // follow-through (groundstrokes swing through and up, ≥ 0.2 body heights past contact).
        let size = backswingSize(w, kin: kin, side: d)
        let follow = followSize(w, kin: kin, side: d)
        cues["size"] = size ?? .nan
        cues["follow"] = follow ?? .nan
        var isVolley = false
        if let follow, follow < 0.16, (size ?? 0) < 0.32 { isVolley = true }
        // Far from the net a short swing is a blocked or half-seen groundstroke.
        if let place, place.y < 4 { isVolley = false }
        // Nor does anybody turn that far round for a volley.
        if let turn = w.turn, turn.size > 0.7 { isVolley = false }

        // ---- Forehand vs backhand: weighted vote of independent cues (+1 = forehand).
        var votes: [(value: Double, weight: Double)] = []

        // Cue A: which side of the hips the hand is on during the backswing, measured along the
        // hip line's horizontal image direction. Behind / in front the hip line is square-on; from
        // the side it shows up as the hips turn (there it assumes the hand goes back behind the
        // body, so not for volleys). Not used on diagonal views, where depth mixes in.
        if view.isEndOn || (view == .side && !isVolley) {
            var aSum = 0.0, aW = 0.0
            let mid = (w.start + w.backswingEnd) / 2
            for f in mid...max(mid, w.backswingEnd) {
                guard let hd = kin.series.point(.hip(d), f), let hn = kin.series.point(.hip(nd), f),
                      let wr = kin.series.point(.wrist(d), f), let rt = kin.series.point(.root, f),
                      kin.heightPx[f] > 1 else { continue }
                let axisX = (hd.x - hn.x) / kin.heightPx[f]
                let expected = kin.trueHipWidth * BodyModel.torsoRatio
                let rel = (abs(axisX) / (0.45 * expected)).clamped(to: 0...1)
                let lateral = (wr.x - rt.x) / kin.heightPx[f] * (axisX >= 0 ? 1 : -1)
                aSum += (lateral / 0.10).clamped(to: -1...1) * rel
                aW += 1
            }
            if aW > 0 { votes.append((aSum / aW, view == .side ? 0.6 : 1.0)); cues["A"] = aSum / aW }
        }

        // Cue F (from the side and diagonally): which way the player is turned just before the hit. With the camera on their
        // right, a right-hander shows it the chest before a forehand and the back before a backhand.
        if !view.isEndOn, g.facing != 0, let turned = BodySwings.woundUp(kin, before: c) {
            let value = (-turned * g.facing * d.sign / 0.5).clamped(to: -1...1)
            votes.append((value, 3 * g.sideness * g.sideness)); cues["F"] = value
        }

        // Cue E: where the hand meets the ball — on the hitting-hand side of the body for forehands.
        // On diagonal views the contact point's forward offset also shifts it sideways in the image
        // (towards the side the player faces), which is removed first.
        if g.squareness >= 0.4, let wc = kin.series.point(.wrist(d), c), let rc = kin.series.point(.root, c), kin.heightPx[c] > 1 {
            let xr = (wc.x - rc.x) / kin.heightPx[c]
            let ahead = isVolley ? 0.25 : 0.12        // typical contact point ahead of the hips
            let lateral = (xr - g.facing * g.sideness * ahead) / max(0.35, g.squareness) * (g.isRear ? 1 : -1)
            let value = (d.sign * lateral / 0.10).clamped(to: -1...1)
            votes.append((value, view.isDiagonal ? 0.9 : 1.0)); cues["E"] = value
        }

        // Cue G: where the ball was hit. A forehand is struck an arm and a racket out on the hitting-hand side, a backhand
        // on the other one. Unlike the hands, which are a blur at that moment and cross over in the follow-through, the
        // ball is seen clearly: where it shows the side, it decides.
        if let l = w.launch, g.squareness >= 0.4, kin.heightPx[l.frame] > 1,
           let trunk = kin.series.point(.neck, l.frame) ?? kin.series.point(.root, l.frame) {
            let hips = kin.series.point(.root, l.frame) ?? trunk
            let x = (l.position.x - (trunk.x + hips.x) / 2) / kin.heightPx[l.frame]
            let lateral = (x - g.facing * g.sideness * 0.25) / g.squareness * (g.isRear ? 1 : -1)
            let value = (d.sign * lateral / 0.15).clamped(to: -1...1)
            let late = Double(l.frame - c) / fs          // by then the ball has flown some way already
            votes.append((value, (l.hasIncoming ? 4 : 2) * (view.isEndOn ? 1 : g.squareness) * (1 - late / 0.15).clamped(to: 0...1)))
            cues["G"] = value
        }

        // Cue S (behind / in front): the hand's way across the body. (Where the ball was out of sight at the hit, the moment
        // worked out for it can be late, and the ball already on the other side of the player.)
        var crossed = false
        if view.isEndOn, let s = StrokeDetector.crossing(w, kin: kin, side: d, rear: g.isRear) {
            votes.append((s.isForehand ? 1 : -1, 3)); cues["S"] = s.isForehand ? 1 : -1
            crossed = true
        }

        // Cue B (behind / in front): horizontal direction of the swing through contact.
        if view.isEndOn, !crossed {
            if let a = kin.series.point(.wrist(d), w.backswingEnd), let b = kin.series.point(.wrist(d), w.end),
               kin.heightPx[c] > 1 {
                let dx = (b.x - a.x) / kin.heightPx[c]
                // Seen from behind, a right-hander's forehand travels right-to-left in the image.
                let viewSign = view == .front ? 1.0 : -1.0
                let value = (viewSign * d.sign * dx / 0.25).clamped(to: -1...1)
                votes.append((value, 0.8)); cues["B"] = value
            }
        }

        // Cue C: both hands together in the forward swing → two-handed backhand.
        var dists: [Double] = []
        for f in w.backswingEnd...max(w.backswingEnd, c) {
            if let x = kin.distance(.leftWrist, .rightWrist, f) { dists.append(x) }
        }
        if let m = Stats.mean(dists) { cues["Cdist"] = m; if m < 0.10 { votes.append((-1, 0.9)) } }

        // Cue D: hands together at the end of the backswing (non-hitting hand on the throat).
        if let d0 = kin.distance(.leftWrist, .rightWrist, w.backswingEnd) {
            cues["Ddist"] = d0
            if d0 < 0.12 { votes.append((-0.6, 0.5)) } else if d0 > 0.30 { votes.append((0.6, 0.5)) }
        }

        let wsum = votes.map(\.weight).reduce(0, +)
        let score = wsum > 0 ? votes.map { $0.value * $0.weight }.reduce(0, +) / wsum : 0
        let isForehand = score >= 0
        var confidence = min(0.95, 0.5 + 0.5 * abs(score))

        if isVolley {
            confidence *= 0.85
            return Result(type: isForehand ? .forehandVolley : .backhandVolley, confidence: confidence, cues: cues)
        }
        if abs(score) < 0.08 { return Result(type: .unknown, confidence: 0.3, cues: cues) }
        return Result(type: isForehand ? .forehand : .backhand, confidence: confidence, cues: cues)
    }

    /// Are both hands on the racket when the ball is hit? They then stay together through the finish. (During the
    /// take-back they are together on one-handed strokes as well: the other hand holds the racket's throat.)
    static func isTwoHanded(_ w: SwingWindow, kin: Kinematics) -> Bool {
        let fs = kin.sampleRate, n = kin.frameCount
        func apart(_ range: ClosedRange<Int>) -> Double? {
            let seen = range.filter { f in
                f >= 0 && f < n && kin.series.rawConfidence[Joint.leftWrist.rawValue][f] > 0.3 && kin.series.rawConfidence[Joint.rightWrist.rawValue][f] > 0.3
            }
            return seen.count >= 2 ? Stats.median(seen.compactMap { kin.distance(.leftWrist, .rightWrist, $0) }) : nil
        }
        guard let after = apart((w.contact - Int(0.1 * fs))...(w.contact + Int(0.3 * fs))) else { return false }
        return after < 0.15
    }

    /// On a two-handed stroke the hands are together before the ball is hit too; on others they often meet only afterwards.
    static func handsWereTogether(before contact: Int, kin: Kinematics) -> Bool {
        let fs = kin.sampleRate
        let gaps = (max(0, contact - Int(0.35 * fs))...max(0, contact - Int(0.05 * fs))).compactMap { kin.distance(.leftWrist, .rightWrist, $0) }
        return Stats.median(gaps).map { $0 < 0.17 } ?? true
    }

    /// Largest distance (body heights) the hand travels away from the contact point (relative to
    /// the hips) during the follow-through.
    static func followSize(_ w: SwingWindow, kin: Kinematics, side: Side) -> Double? {
        guard let wc = kin.series.point(.wrist(side), w.contact), let rc = kin.series.point(.root, w.contact),
              kin.heightPx[w.contact] > 1 else { return nil }
        let atContact = (wc - rc) / kin.heightPx[w.contact]
        var best: Double? = nil
        let last = min(kin.frameCount - 1, w.end + Int(0.15 * kin.sampleRate))
        for f in w.contact...max(w.contact, last) {
            guard let wr = kin.series.point(.wrist(side), f), let rt = kin.series.point(.root, f), kin.heightPx[f] > 1 else { continue }
            best = max(best ?? 0, ((wr - rt) / kin.heightPx[f]).distance(to: atContact))
        }
        return best
    }

    /// Largest distance (body heights) between the hand's position (relative to the hips)
    /// during the preparation and at contact.
    static func backswingSize(_ w: SwingWindow, kin: Kinematics, side: Side) -> Double? { backswing(w, kin: kin, side: side)?.size }

    /// The same, and the frame in which the hand is that far away.
    static func backswing(_ w: SwingWindow, kin: Kinematics, side: Side) -> (size: Double, frame: Int)? {
        guard let wc = kin.series.point(.wrist(side), w.contact), let rc = kin.series.point(.root, w.contact),
              kin.heightPx[w.contact] > 1 else { return nil }
        let atContact = (wc - rc) / kin.heightPx[w.contact]
        var best: (size: Double, frame: Int)? = nil
        for f in w.start...w.contact {
            guard let wr = kin.series.point(.wrist(side), f), let rt = kin.series.point(.root, f), kin.heightPx[f] > 1 else { continue }
            let d = ((wr - rt) / kin.heightPx[f]).distance(to: atContact)
            if d > best?.size ?? -1 { best = (d, f) }
        }
        return best
    }
}
