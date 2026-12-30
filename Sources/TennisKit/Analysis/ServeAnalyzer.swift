import Foundation

/// Takes a serve apart: toss, trophy position, leg drive, racket drop, contact and landing.
///
/// Every measurement is made where the camera can see it. A server stands sideways to the net, so from behind
/// the knees bend in full view while the arms are seen edge-on; from the side it is the other way round.
/// What a camera position cannot show is left out rather than guessed.
enum ServeAnalyzer {

    struct Result {
        var detail: ServeDetail
        var values: [MetricKey: Double]
        /// In which picture each value can be seen, video time.
        var sights: [MetricKey: Sight]
        var moments: [KeyMoment]
        /// First and last moment of the serve, video time.
        var start: Double, end: Double
    }

    /// - Parameters:
    ///   - toss: the ball's flight from the hand to the racket, if it was seen.
    ///   - videoTime: video time of an analysis frame (differs from real time in slow-motion clips).
    static func analyze(_ w: SwingWindow, kin: Kinematics, geometry g: ViewGeometry, dominant d: Side, heightMeters: Double,
                        toss: TossFlight?, timeScale: Double, court: CourtScene? = nil) -> Result? {
        let n = kin.frameCount, c = w.contact, nd = d.opposite
        guard n > 5, c > 3, c < n, kin.heightPx[c].isFinite, kin.heightPx[c] > 1 else { return nil }
        var v: [MetricKey: Double] = [:], sights: [MetricKey: Sight] = [:]
        let contactTime = kin.times[c]
        /// - Parameter t: real time, like all times in here.
        func sight(_ t: Double, from: Double? = nil, onBall: Bool? = nil) -> Sight { Sight(time: t * timeScale, from: from.map { $0 * timeScale }, onBall: onBall) }
        func frame(_ t: Double) -> Int { kin.series.frame(at: t) }
        func span(_ from: Double, _ to: Double) -> ClosedRange<Int> { let a = max(0, min(n - 1, frame(from))); return a...max(a, min(n - 1, frame(to))) }
        func typical(_ r: ClosedRange<Int>, _ value: (Int) -> Double?) -> Double? { Stats.median(r.compactMap(value)) }
        /// The moment in which a value taken from several pictures can be seen best.
        func shown(_ x: Double, _ r: ClosedRange<Int>, _ value: (Int) -> Double?) -> Double? {
            MetricExtractor.frame(showing: x, in: r.compactMap { f in value(f).map { (f, $0) } }).map { kin.times[$0] }
        }

        // ---- When: the deepest knee bend, from which the legs push up.
        let release = toss?.releaseTime
        let load = loadFrame(kin: kin, contact: c, release: release, tossHand: nd)
        let loadTime = kin.times[load]
        let around = span(loadTime - 0.05, loadTime + 0.03)

        // ---- The racket drop: the hand falls behind the back, about 0.1 s before the hit. Against the ground it is lowest long
        // before that, because the legs lift the whole body; against the elbow it is lowest just then.
        var drop: Int? = nil
        let dropRange = span(max(loadTime + 0.05, contactTime - 0.35), contactTime - 0.04)
        if dropRange.count >= 3, kin.observed(.wrist(d), dropRange) >= 0.5 {
            let hand = dropRange.compactMap { f in kin.height(.wrist(d), f).flatMap { w in kin.height(.elbow(d), f).map { (frame: f, height: w - $0) } } }
            if let low = hand.min(by: { $0.height < $1.height }), let high = hand.prefix(while: { $0.frame <= low.frame }).map(\.height).max(), high - low.height > 0.04 { drop = low.frame }
        }

        // ---- The ruler: the front foot while waiting for the ball, and the ground below it.
        // The front foot is on the tossing side; from the side it is simply the one nearer the net.
        let waiting = span(max(loadTime - 0.3, (release ?? loadTime - 0.3) - 0.1), loadTime + 0.05)
        let facing = g.view.isEndOn ? 0 : g.facing
        func foot(_ f: Int) -> Vec2? {
            if facing != 0, let a = kin.series.point(.leftAnkle, f), let b = kin.series.point(.rightAnkle, f) { return (a.x - b.x) * facing > 0 ? a : b }
            return kin.series.point(.ankle(nd), f)
        }
        let footX = typical(waiting) { foot($0)?.x } ?? typical(waiting) { kin.series.point(.root, $0)?.x }
        let groundY = typical(waiting) { kin.groundY[$0].isFinite ? kin.groundY[$0] : nil }
        let scale = typical(waiting) { kin.heightPx[$0].isFinite && kin.heightPx[$0] > 1 ? kin.heightPx[$0] : nil }
        guard let footX, let groundY, let scale else { return nil }
        let feetSeen = kin.observed(.ankle(nd), waiting) >= 0.3
        var detail = ServeDetail(releaseTime: nil, ballPeakTime: nil, trophyTime: loadTime * timeScale, dropTime: drop.map { kin.times[$0] * timeScale },
                                 tossPath: [], tossTimes: [], ballPeak: nil, contactPoint: w.launch?.position,
                                 frontFoot: Vec2(footX, groundY), scale: scale, netDirection: facing,
                                 hittingDirection: g.view.isEndOn ? (g.isRear ? 1 : -1) * d.sign : 0, stance: nil, landing: nil, landedIn: nil)
        if let s = typical(around, { kin.distance(.leftAnkle, .rightAnkle, $0) }) { detail.stance = s }

        // ---- The toss.
        if let toss {
            let from = toss.releaseTime, step = max(1 / 60, (contactTime - from) / 80)
            let times = Array(stride(from: from, through: contactTime, by: step))
            if toss.releaseSeen { detail.releaseTime = from * timeScale }
            detail.ballPeakTime = min(toss.peakTime, contactTime) * timeScale
            detail.tossPath = times.map(toss.position)
            detail.tossTimes = times.map { $0 * timeScale }
            detail.ballPeak = toss.peakTime <= contactTime ? toss.peak : toss.position(at: contactTime)
            v[.tossPeak] = (groundY - detail.ballPeak!.y) / scale
            sights[.tossPeak] = sight(min(toss.peakTime, contactTime), onBall: true)
            sights[.tossDrop] = sight(contactTime, from: min(toss.peakTime, contactTime), onBall: true)
            if toss.releaseSeen { v[.tossTime] = contactTime - from }
            // The flight after the hit shows where the racket met the ball; else the end of the toss does, unless the
            // ball went so high that hardly anything of its fall is in the picture.
            if let hit = w.launch?.position ?? (v[.tossPeak]! < 2.1 ? toss.position(at: contactTime) : nil) {
                detail.contactPoint = hit
                v[.tossDrop] = max(0, (hit.y - detail.ballPeak!.y) / scale)
            }
        }
        if let hit = detail.contactPoint, let h = groundHeight(of: hit, at: c, kin: kin) {
            v[.ballContactHeight] = h
            for key in [MetricKey.ballContactHeight, .tossSide, .tossInFront] { sights[key] = sight(contactTime, onBall: true) }
            if feetSeen {
                position(of: hit, footX: footX, scale: scale, geometry: g, dominant: d, into: &v)
                if let court, let row = typical(waiting, { foot($0)?.y }) {
                    position(of: hit, foot: Vec2(footX, row + BodyModel.ankleHeightRatio * scale), on: court, height: heightMeters, geometry: g, dominant: d, into: &v)
                }
            }
        }

        // The tossing arm: how high the hand gets.
        let armRange = span(contactTime - 2.0, contactTime - 0.15)
        if kin.observed(.wrist(nd), span(contactTime - 1.2, contactTime - 0.2)) >= 0.3,
           let top = armRange.compactMap({ kin.height(.wrist(nd), $0) }).max() {
            v[.tossHeight] = top
            sights[.tossHeight] = shown(top, armRange) { kin.height(.wrist(nd), $0) }.map { sight($0) }
            if toss == nil, let peak = armRange.max(by: { (kin.height(.wrist(nd), $0) ?? -9) < (kin.height(.wrist(nd), $1) ?? -9) }) {
                v[.serveRhythm] = contactTime - kin.times[peak]
            }
        }

        // ---- Trophy position.
        if let knee = kneeAngle(around, kin: kin, view: g.view) {
            v[.kneeFlexion] = knee
            sights[.kneeFlexion] = sight(shown(knee, around) { kin.kneeAngle([$0], seenFrom: g.view) } ?? loadTime)
        }
        let armSeen = kin.observed(.elbow(d), around) >= 0.4
        // The elbow belongs on the line through both shoulders. The more that line tilts, the lower that is.
        let width = kin.trueShoulderWidth * BodyModel.torsoRatio
        func tilt(_ f: Int) -> Double? {
            guard let a = kin.height(.shoulder(nd), f), let b = kin.height(.shoulder(d), f) else { return nil }
            return ((a - b) / width).clamped(to: -1...1)
        }
        func raised(_ f: Int) -> Double? {
            guard let a = kin.height(.elbow(d), f), let b = kin.height(.shoulder(d), f), let slope = tilt(f) else { return nil }
            return a - b + BodyModel.upperArmRatio * slope
        }
        if armSeen, let e = typical(around, raised) {
            v[.trophyElbow] = e
            sights[.trophyElbow] = sight(shown(e, around, raised) ?? loadTime)
        }
        func bend(_ f: Int) -> Double? {
            guard let s = kin.series.point(.shoulder(d), f), let e = kin.series.point(.elbow(d), f), let h = kin.series.point(.wrist(d), f) else { return nil }
            return Angle.interior(s, e, h)
        }
        if armSeen, kin.observed(.wrist(d), around) >= 0.4,
           let open = typical(around, { kin.shoulderWidth[$0].isFinite ? kin.shoulderWidth[$0] / kin.trueShoulderWidth : nil }), open > 0.75,
           let angle = typical(around, bend) {
            v[.trophyElbowAngle] = angle
            sights[.trophyElbowAngle] = sight(shown(angle, around, bend) ?? loadTime)
        }
        // How much higher the tossing shoulder is than the hitting one, at its most.
        func lean(_ f: Int) -> Double? { tilt(f).map { Angle.degrees(asin($0)) } }
        let near = span(loadTime - 0.2, loadTime + 0.1), leans = near.compactMap(lean)
        if leans.count >= 3, let most = Stats.percentile(leans, 85) {
            v[.shoulderTilt] = most
            sights[.shoulderTilt] = sight(shown(most, near, lean) ?? loadTime)
        }

        // ---- Leg drive: how far and how fast the hips come up, and whether the feet leave the ground.
        if feetSeen {
            if let low = typical(span(loadTime - 0.03, loadTime + 0.03), { kin.height(.root, $0) }),
               let top = span(contactTime - 0.03, contactTime + 0.1).compactMap({ kin.height(.root, $0) }).max() {
                v[.legDrive] = max(0, top - low)
                sights[.legDrive] = shown(top, span(contactTime - 0.03, contactTime + 0.1)) { kin.height(.root, $0) }.map { sight($0, from: loadTime) }
            }
            if let air = jump(contact: c, load: load, kin: kin) {
                v[.jump] = air
                sights[.jump] = sight(contactTime)
            }
        }
        v[.driveTime] = contactTime - loadTime

        // ---- Finish: the hand comes all the way down; the body moves into the court.
        let after = span(contactTime + 0.05, contactTime + 0.8)
        var finish = min(n - 1, max(w.end, c + 1))
        if kin.observed(.wrist(d), after) >= 0.4,
           let low = after.min(by: { (kin.height(.wrist(d), $0) ?? 9) < (kin.height(.wrist(d), $1) ?? 9) }), let h = kin.height(.wrist(d), low) {
            v[.serveFinishHeight] = h
            sights[.serveFinishHeight] = sight(kin.times[low])
            finish = low
        }
        if facing != 0, g.sideness > 0.4 {
            let before = typical(span(loadTime - 0.1, loadTime + 0.05)) { kin.series.point(.root, $0)?.x }
            let landed = kin.times[n - 1] >= contactTime + 0.35 ? typical(span(contactTime + 0.3, contactTime + 0.45)) { kin.series.point(.root, $0)?.x } : nil
            if let before, let landed {
                v[.intoCourt] = (landed - before) * facing / scale / g.sideness
                sights[.intoCourt] = sight(kin.times[frame(contactTime + 0.375)], from: loadTime)
            }
        }

        // ---- The moments worth a look.
        let first = min(kin.times[w.start], (release ?? loadTime - 0.5) - 0.5)
        var moments = [KeyMoment(kind: .start, time: max(kin.times[0], first) * timeScale)]
        if let release = detail.releaseTime { moments.append(KeyMoment(kind: .release, time: release)) }
        moments.append(KeyMoment(kind: .trophy, time: loadTime * timeScale))
        // Without a clear low point the usual moment shows about the same thing.
        moments.append(KeyMoment(kind: .drop, time: kin.times[drop ?? max(load + 1, frame(contactTime - 0.1))] * timeScale))
        moments.append(KeyMoment(kind: .contact, time: contactTime * timeScale))
        moments.append(KeyMoment(kind: .finish, time: kin.times[finish] * timeScale))
        return Result(detail: detail, values: v, sights: sights, moments: moments, start: moments[0].time, end: max(kin.times[finish], kin.times[w.end]) * timeScale)
    }

    // MARK: Pieces

    /// The last moment of the deepest knee bend before contact. If the legs hardly bend, the moment the tossing
    /// arm is highest stands in for it.
    static func loadFrame(kin: Kinematics, contact c: Int, release: Double?, tossHand: Side) -> Int {
        let fs = kin.sampleRate, n = kin.frameCount, time = kin.times[c]
        let from = max(0, kin.series.frame(at: max(time - 1.2, (release ?? time - 1.2) - 0.1)))
        let to = max(from, min(n - 1, kin.series.frame(at: time - 0.15)))
        let hips = Signal.movingAverage((from...to).map { kin.height(.root, $0) ?? .nan }, halfWindow: max(1, Int(0.025 * fs)))
        let before = Stats.median((max(0, from - Int(0.6 * fs))...from).compactMap { kin.height(.root, $0) })
        if let low = hips.enumerated().filter({ $0.element.isFinite }).min(by: { $0.element < $1.element }) {
            let standing = max(before ?? 0, hips.first(where: \.isFinite) ?? 0)
            if standing - low.element > 0.015 {
                var k = low.offset
                while k + 1 < hips.count, hips[k + 1].isFinite, hips[k + 1] < low.element + 0.004 { k += 1 }
                return from + k
            }
        }
        let arm = (from...to).max { (kin.height(.wrist(tossHand), $0) ?? -9) < (kin.height(.wrist(tossHand), $1) ?? -9) }
        if let arm, kin.height(.wrist(tossHand), arm) != nil { return arm }
        return max(from, min(to, kin.series.frame(at: time - 0.4)))
    }

    /// Height above the ground in body heights, for a point in the air near the player.
    private static func groundHeight(of p: Vec2, at f: Int, kin: Kinematics) -> Double? {
        guard kin.groundY[f].isFinite, kin.heightPx[f] > 1 else { return nil }
        return (kin.groundY[f] - p.y) / kin.heightPx[f]
    }

    /// Typical first serve: the ball is hit a little to the tossing side of the front foot (12–19 cm among
    /// professionals), and well inside the court.
    private static let usualSide = -0.08, usualAhead = 0.33

    /// Where the ball is hit, seen from the front foot: how far inside the court (from the side), or how far
    /// to the hitting side (from behind or in front).
    private static func position(of hit: Vec2, footX: Double, scale: Double, geometry g: ViewGeometry, dominant d: Side, into v: inout [MetricKey: Double]) {
        if g.view.isEndOn {
            // The ball is further into the court than the foot, so (from behind) it appears shifted towards the middle.
            var x = footX
            if g.focalPx > 0 {
                let distance = g.focalPx / scale                                   // of the player, body heights
                x = g.imageCenterX + (footX - g.imageCenterX) * distance / max(1, distance + usualAhead * (g.isRear ? 1 : -1))
            }
            v[.tossSide] = (hit.x - x) / scale * (g.isRear ? 1 : -1) * d.sign
        } else if g.facing != 0, g.sideness > 0.4 {
            // On a diagonal the sideways position mixes in: take the usual one out.
            let sideways = usualSide * d.sign * g.squareness * (g.isRear ? 1 : -1)
            v[.tossInFront] = ((hit.x - footX) / scale - sideways) * g.facing / g.sideness
        }
    }

    /// The same on a court whose lines are known. The ball is somewhere on the line of sight through where it was hit; the usual
    /// distance in the direction the camera can't see says where.
    private static func position(of hit: Vec2, foot: Vec2, on court: CourtScene, height: Double, geometry g: ViewGeometry, dominant d: Side,
                                 into v: inout [MetricKey: Double]) {
        guard var place = court.camera.ground(at: foot) else { return }
        let eye = court.camera.position, ray = court.camera.direction(to: hit)
        if g.view.isEndOn, abs(place.y) < 1.2 {
            // The back leg often hides the front foot from behind, and how far away it is shows least there. But a server
            // stands right behind the baseline.
            let sight = court.camera.direction(to: foot), y = place.y.clamped(to: -0.45...0)
            place = Vec2(eye.x + sight.x * (y - eye.z) / sight.z, y)
        }
        let far = g.view.isEndOn ? (place.y + usualAhead * height - eye.z) / ray.z : (place.x + usualSide * d.sign * height - eye.x) / ray.x
        guard far.isFinite, far > 0 else { return }
        let ball = eye + ray * far
        if g.view.isEndOn {
            v[.tossSide] = (ball.x - place.x) / height * d.sign
        } else if g.sideness > 0.4 {
            v[.tossInFront] = (ball.z - place.y) / height
        } else { return }
        v[.ballContactHeight] = ball.y / height
    }

    /// Both knees averaged; if neither leg is seen well, from how far the hips have come down.
    static func kneeAngle(_ range: ClosedRange<Int>, kin: Kinematics, view: CameraView) -> Double? {
        if let seen = kin.kneeAngle(Array(range), seenFrom: view) { return seen }
        guard Side.allCases.contains(where: { kin.observed(.ankle($0), range) >= 0.4 && kin.observed(.hip($0), range) >= 0.4 }),
              let e = Stats.median(range.compactMap { kin.legExtension.at($0).isFinite ? kin.legExtension[$0] : nil }) else { return nil }
        // Hips–ankle distance against straight legs. The feet are apart, so the legs are a little longer than high.
        let high = e * BodyModel.standingHips - BodyModel.ankleHeightRatio
        let apart = max(0.06, 0.5 * (Stats.median(range.compactMap { kin.distance(.leftAnkle, .rightAnkle, $0) }) ?? 0.2) - 0.05)
        return 2 * Angle.degrees(asin(((high * high + apart * apart).squareRoot() / BodyModel.legRatio).clamped(to: 0...1)))
    }

    /// Height of the lower foot above the ground at contact, body heights. The feet move into the court during
    /// the jump, which changes the row the ground is in, so it is taken between take-off and landing.
    static func jump(contact c: Int, load: Int, kin: Kinematics) -> Double? {
        let n = kin.frameCount
        func low(_ f: Int) -> Double? {
            let y = Side.allCases.compactMap { s in kin.series.rawConfidence[Joint.ankle(s).rawValue][f] > 0 ? kin.series.point(.ankle(s), f)?.y : nil }
            return y.count == 2 ? y.max() : nil
        }
        func row(_ from: Double, _ to: Double) -> (t: Double, y: Double)? {
            guard to <= kin.times[n - 1] else { return nil }
            let r = kin.series.frames(from: from, to: to)
            let y = r.compactMap(low)
            guard y.count >= max(2, r.count / 3), let m = Stats.median(y) else { return nil }
            return (0.5 * (from + to), m)
        }
        let time = kin.times[c]
        guard let a = row(kin.times[load] - 0.12, kin.times[load] + 0.03), let b = row(time + 0.25, time + 0.45) else { return nil }
        let share = ((time - a.t) / (b.t - a.t)).clamped(to: 0...1)
        let ground = a.y + (b.y - a.y) * share
        let feet = (max(0, c - 1)...min(n - 1, c + 1)).compactMap(low)
        guard let y = Stats.median(feet) else { return nil }
        return max(0, (ground - y) / kin.heightPx[c])
    }
}
