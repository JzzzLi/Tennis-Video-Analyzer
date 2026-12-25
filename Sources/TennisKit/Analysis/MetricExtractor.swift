import Foundation

/// Measures the biomechanical quantities of one stroke from the pose time series.
public enum MetricExtractor {
    /// A shoulder turn that is large enough on every groundstroke, degrees.
    private static let fullTurn = 85.0

    /// Measures a stroke, leaving out everything that depends on joints the detector could not see
    /// at that moment (a blurred hand at contact, feet outside the picture): no number is better than
    /// a made-up one.
    static func measure(_ w: SwingWindow, type: StrokeType, kin: Kinematics, geometry g: ViewGeometry,
                        dominant d: Side, heightMeters: Double, court: CourtScene? = nil) -> [MetricKey: Double] {
        let fs = kin.sampleRate, c = w.contact
        // On a two-handed backhand one hand often hides the other, but they move together: the one that is seen will do.
        let hitting = clearHand(w, type: type, kin: kin, dominant: d)
        var v = measureAll(w, type: type, kin: kin, geometry: g, dominant: d, hitting: hitting, heightMeters: heightMeters, court: court)
        func drop(_ keys: MetricKey...) { for k in keys { v[k] = nil } }
        let hand = Joint.wrist(hitting)

        // A hand hidden behind the body, or a smear in the picture, is guessed: with little confidence, or for a single picture.
        let near = max(1, Int(0.045 * fs)), atContact = (c - near)...(c + near)
        // The ball leaves from the racket, whose sweet spot is ~0.3 body heights from the hand. A "hand"
        // much further from the ball at contact is a detection error, however confident.
        var offBall = false
        if let l = w.launch, let p = kin.series.point(hand, c), kin.heightPx[c] > 1 {
            offBall = p.distance(to: l.position) / kin.heightPx[c] > 0.6
        }
        // So slow a hand on a full swing is not the one that hits: that one was hidden, and another place taken for it.
        let isSlow = (type == .forehand || type == .backhand) && (v[.handSpeed] ?? .infinity) < 2.5
        if isSlow { drop(.finishHeight) }
        if offBall || isSlow || kin.confidence(hand, atContact) < 0.4 {
            drop(.handSpeed, .contactHeight, .contactInFront, .armExtension, .backswingSize, .swingLowToHigh)
            // The ball still shows how high the contact was. On serves and smashes the racket adds
            // about 0.27 body heights above the hand; on other strokes it is roughly level with it.
            if let l = w.launch, l.height.isFinite { v[.contactHeight] = l.height - (type.isOverhead ? 0.27 : 0) }
        }
        if offBall || (type.isOverhead && kin.observed(hand, c...max(c, w.end)) < 0.4) { drop(.swingLowToHigh, .finishHeight, .serveFinishHeight) }
        let swing = w.start...max(w.start, c)
        if Side.allCases.allSatisfy({ kin.observed(.ankle($0), swing) < 0.4 }) { drop(.legLoad, .legDrive, .kneeFlexion, .stanceWidth) }
        if Side.allCases.allSatisfy({ kin.observed(.knee($0), swing) < 0.4 }) { drop(.kneeFlexion) }
        // Measures meant for groundstrokes say nothing about a serve (see `ServeAnalyzer` for those that do).
        if type == .serve { drop(.legLoad, .kneeFlexion, .contactInFront, .backswingSize, .stanceWidth, .headStability, .backswingTime, .serveFinishHeight) }
        return v
    }

    /// The hand to look at: the hitting one, or on a two-handed backhand the other one if that is seen much better.
    private static func clearHand(_ w: SwingWindow, type: StrokeType, kin: Kinematics, dominant d: Side) -> Side {
        guard type == .backhand, StrokeClassifier.isTwoHanded(w, kin: kin) else { return d }
        let swing = (w.contact - Int(0.2 * kin.sampleRate))...(w.contact + Int(0.05 * kin.sampleRate))
        return kin.confidence(.wrist(d.opposite), swing) > kin.confidence(.wrist(d), swing) + 0.15 ? d.opposite : d
    }

    /// When the follow-through of a groundstroke or volley is over: the hand is then about as far up and across from where it hit
    /// the ball as it gets, seen from the body. Where it is hidden, the usual moment has to do.
    static func finish(_ w: SwingWindow, type: StrokeType, kin: Kinematics, dominant d: Side) -> Int {
        let c = w.contact, fs = kin.sampleRate, last = kin.frameCount - 1, usual = min(last, c + Int((0.3 * fs).rounded()))
        let hand = Joint.wrist(clearHand(w, type: type, kin: kin, dominant: d))
        func place(_ f: Int) -> Vec2? {
            guard f >= 0, f <= last, kin.series.rawConfidence[hand.rawValue][f] >= 0.3, kin.heightPx[f].isFinite, kin.heightPx[f] > 1,
                  let a = kin.series.point(hand, f), let b = kin.series.point(.neck, f) else { return nil }
            return (a - b) * (1 / kin.heightPx[f])
        }
        let after = (c + Int((0.12 * fs).rounded(.up)))...(c + Int((0.55 * fs).rounded())), near = Int((0.07 * fs).rounded())
        let seen = after.compactMap { f in place(f).map { (frame: f, place: $0) } }
        guard 2 * seen.count >= after.count, let hit = (0...near).flatMap({ [c - $0, c + $0] }).compactMap(place).first else { return usual }
        // Going up counts more: on the way back to being ready the hand moves across too, but down.
        let far = seen.map { abs($0.place.x - hit.x) + 1.5 * (hit.y - $0.place.y) }, most = max(0.05, far.max() ?? 0)
        // In the picture the hand often stays about as far away for a while: then the usual moment decides.
        func fit(_ i: Int) -> Double { far[i] / most - 0.25 * pow((Double(seen[i].frame - c) / fs - 0.28) / 0.25, 2) }
        return seen.indices.max { fit($0) < fit($1) }.map { seen[$0].frame } ?? usual
    }

    private static func measureAll(_ w: SwingWindow, type: StrokeType, kin: Kinematics, geometry g: ViewGeometry,
                                   dominant d: Side, hitting: Side, heightMeters: Double, court: CourtScene?) -> [MetricKey: Double] {
        let view = g.view
        let fs = kin.sampleRate
        let n = kin.frameCount
        let nd = d.opposite
        let c = w.contact
        var v: [MetricKey: Double] = [:]
        // Nothing beyond a cut in the video belongs to the stroke.
        let earliest = kin.series.breaks.last { $0 <= c } ?? 0, latest = (kin.series.breaks.first { $0 > c } ?? n) - 1
        func clampF(_ f: Int) -> Int { min(latest, max(earliest, f)) }

        // ---- Timing & speed (all strokes).
        let back = kin.times[w.backswingEnd] - kin.times[w.start]
        if back > 0.04 { v[.backswingTime] = back }
        v[.forwardSwingTime] = kin.times[c] - kin.times[w.backswingEnd]
        let around = clampF(c - Int(0.05 * fs))...clampF(c + Int(0.05 * fs))
        if let peak = around.compactMap({ kin.wristSpeed(hitting, relative: false).at($0) }).filter({ $0.isFinite }).max() {
            v[.handSpeed] = peak * heightMeters / planeFraction(type: type, geometry: g, dominant: d)
        }

        // ---- Heights (camera-angle robust).
        if let h = kin.height(.wrist(hitting), c) { v[.contactHeight] = h }
        if let e = armExtension(kin, hitting, c) { v[.armExtension] = e }
        if !kin.trunkTilt.at(c).isNaN { v[.trunkTilt] = abs(kin.trunkTilt[c]) }
        // Head movement over ±0.1 s around contact (landmarks compared pairwise, so a landmark
        // appearing or disappearing as the head turns does not look like movement). A running player
        // takes the head along, which does no harm.
        let headRange = clampF(c - Int(0.1 * fs))...clampF(c + Int(0.1 * fs))
        if kin.heightPx[c] > 1 {
            var maxD: Double? = nil
            for f in headRange { if let dd = headDisplacement(kin, from: c, to: f) { maxD = max(maxD ?? 0, dd) } }
            if let maxD { v[.headStability] = maxD / kin.heightPx[c] }
        }

        // Contact in front of the body (only measurable side-on, where "forward" is across the image).
        if g.squareness <= 0.5, let wc = kin.series.point(.wrist(hitting), c), let wb = kin.series.point(.wrist(hitting), w.backswingEnd),
           let rc = kin.series.point(.root, c), kin.heightPx[c] > 1 {
            let forward = g.facing != 0 ? g.facing : ((wc.x - wb.x) >= 0 ? 1.0 : -1.0)
            v[.contactInFront] = (wc.x - rc.x) * forward / kin.heightPx[c]
        }

        if let size = StrokeClassifier.backswingSize(w, kin: kin, side: hitting) { v[.backswingSize] = size }

        if type.isOverhead {
            measureOverhead(w, kin: kin, dominant: d, into: &v)
            return v
        }

        // ---- Preparation: rotation, leg load, knee bend.
        // The turn is towards the hitting side on forehands, the other way on backhands.
        let turnDirection = ((type == .backhand || type == .backhandVolley) ? -1.0 : 1.0) * d.sign
        let from = clampF(min(w.start, w.backswingEnd - Int(0.6 * fs))), to = max(from, clampF(max(w.backswingEnd + Int(0.05 * fs), c - Int(0.1 * fs))))
        let whole = clampF(min(from, c - Int(1.4 * fs)))...max(to, clampF(c + Int(0.3 * fs)))
        if let turn = TrunkTurn(kin, frames: whole, contact: c, type: type, direction: turnDirection, bearing: g.bearing) {
            // As far as they are turned for a tenth of a second: a single bad picture must not count.
            let order = (from...to).sorted { turn.angle(at: $0) > turn.angle(at: $1) }, top = order.prefix(max(1, Int((0.1 * fs).rounded())))
            let most = turn.angle(at: top.last!)
            // Square to the camera the shoulders look about as wide over a large range of angles. If a much larger, full turn
            // would fit the pictures as well, nothing can be said about one that seems too small.
            let isClear = most >= fullTurn || turn.cost(ofReaching: max(fullTurn, most + 20), in: from...to) > 8
            if most > 0, isClear {
                v[.shoulderTurn] = most
                if let hips = TrunkTurn(kin, frames: whole, contact: c, type: type, direction: turnDirection, bearing: g.bearing, following: turn),
                   let there = Stats.median(top.map { hips.angle(at: $0) }) {
                    v[.hipTurn] = there
                    if let from = g.bearing(x: kin.series.point(.root, top.last!)?.x ?? .nan),
                       [most, there].allSatisfy({ abs(sin(Angle.radians($0 - from * turnDirection))) > 0.6 }) { v[.hipShoulderSeparation] = most - there }
                }
            }
        }
        // The knees are bent for the stroke at the end of the backswing. Before it comes the crouch of the split step.
        func isSeen(_ j: Joint, _ f: Int) -> Bool { kin.series.rawConfidence[j.rawValue][f] > 0 }
        let loading = (clampF(c - Int(0.6 * fs))...c).filter { f in kin.legExtension.at(f).isFinite && Side.allCases.contains { isSeen(.ankle($0), f) && isSeen(.knee($0), f) } }
        if Double(loading.count) > 0.3 * fs, let low = loading.min(by: { kin.legExtension[$0] < kin.legExtension[$1] }) {
            v[.legLoad] = max(0, 1 - kin.legExtension[low])
            // The knees while the hips are about that low.
            if let k = kin.kneeAngle(loading.filter { kin.legExtension[$0] < kin.legExtension[low] + 0.04 }) { v[.kneeFlexion] = k }
            if let s = stance(low...c, kin: kin, geometry: g, court: court, heightMeters: heightMeters) { v[.stanceWidth] = s }
        }

        // ---- Follow-through.
        let hand = Joint.wrist(hitting)
        func clearly(_ range: ClosedRange<Int>) -> [Double] { range.compactMap { kin.series.rawConfidence[hand.rawValue][$0] >= 0.4 ? kin.height(hand, $0) : nil } }
        // The hand is highest within half a second after the hit; what is seen only later has come down again.
        let finishes = clearly(c...max(c, clampF(c + Int(0.5 * fs)))), bottoms = clearly(clampF(w.backswingEnd - Int(0.1 * fs))...c)
        let isFinishSeen = 2 * clearly(clampF(c + Int(0.08 * fs))...clampF(c + Int(0.35 * fs))).count >= Int(0.27 * fs)
        let finishTop = isFinishSeen ? finishes.max() : nil
        // The lowest point comes shortly before the hit, when the hand is fast and easily lost.
        let swingBottom = clearly(clampF(c - Int(0.25 * fs))...c).count * 2 > Int(0.25 * fs) ? bottoms.min() : nil
        if let finishTop, let swingBottom { v[.swingLowToHigh] = finishTop - swingBottom }
        if let finishTop, let sh = kin.height(.shoulder(d), c) { v[.finishHeight] = finishTop - sh }

        // Finish across the body: how far the hand gets to the far side (non-hitting side on forehands, hitting side on
        // backhands). Right after the hit it is still on the near side, moves too fast to be seen clearly and disappears
        // behind the head, so only what is really seen later on counts.
        let crossSign = (type == .backhand || type == .backhandVolley) ? -1.0 : 1.0
        let late = clampF(c + Int(0.15 * fs))...clampF(c + Int(0.65 * fs))
        let across = late.compactMap { f -> Double? in
            guard kin.series.rawConfidence[Joint.wrist(hitting).rawValue][f] > 0, let wr = kin.series.point(.wrist(hitting), f),
                  let neck = kin.series.point(.neck, f), kin.heightPx[f] > 1 else { return nil }
            if view.isEndOn {
                // From behind, the player's non-hitting side is image-left for a right-hander.
                return crossSign * (wr.x - neck.x) * (view == .front ? 1 : -1) * d.sign / kin.heightPx[f]
            }
            guard let sd = kin.series.point(.shoulder(d), f), let sn = kin.series.point(.shoulder(nd), f), sn.distance(to: sd) / kin.heightPx[f] > 0.06 else { return nil }
            return crossSign * (wr - neck).dot((sn - sd).normalized) / kin.heightPx[f]
        }
        if across.count >= max(3, Int(0.12 * fs)) { v[.followThroughAcross] = Stats.percentile(across, 85) }
        return v
    }

    /// Shoulder to hand as a share of the arm's length, in space. An arm that reaches away from the camera looks short; how much
    /// too short its two parts look tells how far each of them does. Nil if that leaves open whether the arm is bent.
    static func armExtension(_ kin: Kinematics, _ side: Side, _ f: Int) -> Double? {
        guard let s = kin.series.point(.shoulder(side), f), let e = kin.series.point(.elbow(side), f), let w = kin.series.point(.wrist(side), f),
              kin.heightPx[f] > 1 else { return nil }
        let h = kin.heightPx[f], length = kin.armLength(side), direct = s.distance(to: w) / h
        let upper = kin.upperArm[Kinematics.idx(side)], fore = kin.forearm[Kinematics.idx(side)]
        func depth(_ whole: Double, _ seen: Double) -> Double { max(0, whole * whole - seen * seen).squareRoot() }
        let a = depth(upper, s.distance(to: e) / h), b = depth(fore, e.distance(to: w) / h)
        // Both parts away from the camera, or one away and one back again.
        let most = min(1, (direct * direct + (a + b) * (a + b)).squareRoot() / length), least = min(1, (direct * direct + (a - b) * (a - b)).squareRoot() / length)
        // At the hit the arm reaches one way, so the first is nearer the truth.
        return most - least < 0.3 ? most : nil
    }

    /// Distance between the feet while both are on the ground, at its widest, body heights. Feet one behind the other look
    /// close together from behind, and feet side by side do so from the side: without the court the picture can show that
    /// a stance is wide, but not that it is narrow. On the court the ground below each foot is known.
    static func stance(_ range: ClosedRange<Int>, kin: Kinematics, geometry g: ViewGeometry, court: CourtScene?, heightMeters: Double) -> Double? {
        let apart = range.compactMap { f -> Double? in
            guard kin.heightPx[f] > 1, let a = kin.series.point(.leftAnkle, f), let b = kin.series.point(.rightAnkle, f),
                  abs(a.y - b.y) < Kinematics.stepInPicture * kin.heightPx[f] else { return nil }
            let seen = a.distance(to: b) / kin.heightPx[f]
            let feet = [a, b].compactMap { p in court?.camera.ground(at: Vec2(p.x, p.y + BodyModel.ankleHeightRatio * kin.heightPx[f])) }
            return feet.count == 2 ? max(seen, feet[0].distance(to: feet[1]) / heightMeters) : seen
        }
        guard apart.count >= 3, let widest = Stats.percentile(apart, 80) else { return nil }
        return court != nil || widest >= 0.28 ? widest : nil
    }

    /// Serves and smashes: hand height at contact and at the end of the follow-through.
    private static func measureOverhead(_ w: SwingWindow, kin: Kinematics, dominant d: Side, into v: inout [MetricKey: Double]) {
        let fs = kin.sampleRate
        let n = kin.frameCount
        let c = w.contact
        func clampF(_ f: Int) -> Int { min(n - 1, max(0, f)) }

        let finishRange = c...clampF(c + Int(0.8 * fs))
        if let low = finishRange.compactMap({ kin.height(.wrist(d), $0) }).min() { v[.serveFinishHeight] = low }
        if let h0 = kin.height(.wrist(d), c) {
            // Contact height: best value within ±2 frames (contact happens at full reach).
            let near = clampF(c - 2)...clampF(c + 2)
            v[.contactHeight] = max(h0, near.compactMap { kin.height(.wrist(d), $0) }.max() ?? h0)
        }
        // A picture can only make an arm look shorter than it is. At contact it always leans a little towards or
        // away from the camera, wherever that stands; without allowing for it, straight arms would be criticised.
        if let e = v[.armExtension] { v[.armExtension] = min(1.05, e / 0.94) }
    }

    /// Typical share of the hand's 3D speed at contact that shows up in the image (the rest is
    /// motion towards or away from the camera), from the usual direction of the swing at contact
    /// (mostly forward, partly up and across). Dividing by it makes speeds from different camera
    /// positions comparable; side-on views need the smallest correction.
    static func planeFraction(type: StrokeType, geometry g: ViewGeometry, dominant d: Side) -> Double {
        let (across, up, forward): (Double, Double, Double) = type.isOverhead ? (0.20, 0.45, 0.87) : (0.35, 0.45, 0.82)
        let cosA = g.squareness, sinA = g.sideness
        let horizontal: Double
        let wing: Double? = (type == .forehand || type == .forehandVolley) ? -1 : (type == .backhand || type == .backhandVolley) ? 1 : nil
        if g.facing != 0, let wing {
            // Forehands travel across towards the non-hitting side, backhands towards the hitting side.
            let lateral = wing * d.sign * across * (g.isRear ? 1 : -1)
            horizontal = lateral * cosA + forward * sinA * g.facing
        } else {
            horizontal = (across * across * cosA * cosA + forward * forward * sinA * sinA).squareRoot()
        }
        return (up * up + horizontal * horizontal).squareRoot().clamped(to: 0.45...1)
    }

    /// Displacement (pixels) of the head between two frames, over the ground or against the hips, whichever is less;
    /// averaged over the head landmarks seen in both, or that of the neck.
    static func headDisplacement(_ kin: Kinematics, from a: Int, to b: Int) -> Double? {
        var sum = Vec2.zero, n = 0.0
        for j in [Joint.nose, .leftEye, .rightEye, .leftEar, .rightEar] {
            if let p = kin.series.point(j, a), let q = kin.series.point(j, b) { sum = sum + (q - p); n += 1 }
        }
        if n == 0, let p = kin.series.point(.neck, a), let q = kin.series.point(.neck, b) { sum = q - p; n = 1 }
        guard n > 0 else { return nil }
        let head = sum / n, body = kin.series.point(.root, a).flatMap { p in kin.series.point(.root, b).map { $0 - p } } ?? .zero
        return min(head.length, (head - body).length)
    }

    /// Mean of the visible head landmarks (nose, eyes, ears), falling back to the neck.
    static func headPoint(_ kin: Kinematics, _ f: Int) -> Vec2? {
        let pts = [Joint.nose, .leftEar, .rightEar, .leftEye, .rightEye].compactMap { kin.series.point($0, f) }
        if pts.isEmpty { return kin.series.point(.neck, f) }
        return pts.reduce(Vec2.zero, +) / Double(pts.count)
    }
}
