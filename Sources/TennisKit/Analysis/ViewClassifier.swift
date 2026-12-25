import Foundation

/// Works out where the camera stands, from how the player looks (how wide the shoulders appear while
/// not swinging, whether we see the chest or the back) and, when the ball was tracked, from the
/// direction the shots fly in.
public enum ViewClassifier {

    public struct Estimate: Sendable {
        public var view: CameraView
        public var confidence: Double
        public var shoulderRatio: Double
        public var faceVisibility: Double
    }

    public static func classify(kin: Kinematics) -> Estimate {
        let n = kin.frameCount
        var ratios: [Double] = []
        var faceVotes = 0.0, faceTotal = 0.0
        let conf = kin.series.rawConfidence
        for f in 0..<n {
            let wl = kin.wristSpeedRel[0].at(f), wr = kin.wristSpeedRel[1].at(f)
            let quietHands = (wl.isFinite ? wl : 0) < 1.2 && (wr.isFinite ? wr : 0) < 1.2
            guard quietHands, kin.shoulderWidth[f].isFinite else { continue }
            ratios.append(kin.shoulderWidth[f] / kin.trueShoulderWidth)
            // Face visible: confident nose and at least one confident eye.
            let nose = conf[Joint.nose.rawValue][f]
            let eye = max(conf[Joint.leftEye.rawValue][f], conf[Joint.rightEye.rawValue][f])
            if nose > 0 || eye > 0 || conf[Joint.neck.rawValue][f] > 0 {
                faceTotal += 1
                if nose >= 0.3 && eye >= 0.3 { faceVotes += 1 }
            }
        }
        // Not enough quiet frames: use every frame.
        if ratios.count < 10 {
            ratios = kin.shoulderWidth.filter(\.isFinite).map { $0 / kin.trueShoulderWidth }
        }
        let q = Stats.median(ratios) ?? 0.6
        let face = faceTotal > 0 ? faceVotes / faceTotal : 0.5

        return estimate(q: q, front: face - 0.5, face: face, enoughFrames: ratios.count >= 10)
    }

    /// - Parameters:
    ///   - q: how square-on the player is seen (1 = straight from behind or in front, 0 = side-on).
    ///   - front: evidence for being in front (> 0) or behind (< 0), −0.5…0.5.
    ///   - endOn: from which `q` on the camera counts as straight behind / in front. Players turn all the
    ///     time, so from their looks alone the limit is loose (37°).
    private static func estimate(q: Double, front: Double, face: Double, enoughFrames: Bool, endOn: Double = 0.80) -> Estimate {
        let view: CameraView
        var confidence: Double
        if q >= endOn {
            view = front > 0 ? .front : .back
            confidence = 0.55 + min(0.4, (q - endOn) * 3) + 0.2 * abs(front)
        } else if q <= 0.45 {
            view = .side
            confidence = 0.55 + min(0.4, (0.45 - q) * 2)
        } else {
            view = front > 0 ? .sideFront : .sideBack
            let middle = (0.45 + endOn) / 2
            confidence = 0.45 + 0.2 * (1 - abs(q - middle) / (endOn - middle)) + 0.2 * abs(front)
        }
        confidence = min(0.95, confidence) * (enoughFrames ? 1 : 0.6)
        return Estimate(view: view, confidence: confidence, shoulderRatio: q, faceVisibility: face)
    }

    /// How square-on the shoulders are seen just after a contact (1 = from straight behind or in front).
    static func squareAtContact(kin: Kinematics, _ c: Int) -> Double? {
        let a = max(0, c), b = min(kin.frameCount - 1, c + Int(0.1 * kin.sampleRate))
        guard a <= b else { return nil }
        return Stats.median((a...b).compactMap { kin.shoulderWidth[$0].isFinite ? kin.shoulderWidth[$0] / kin.trueShoulderWidth : nil })
    }

    /// Improves the estimate once strokes and ball flights are known.
    ///
    /// Shots fly towards the net, so their direction shows where the camera is: this settles "in front or
    /// behind", which the face alone often gets wrong (waiting to serve, players stand sideways and look
    /// towards a camera behind them).
    ///
    /// - Parameter serveShare: share of the strokes that look like serves. Servers stand sideways while
    ///   they wait, so how wide their shoulders look says little about the camera.
    public static func refine(_ e: Estimate, kin: Kinematics, contacts: [Int], flights: [BallFlight], serveShare: Double) -> Estimate {
        let good = flights.filter { $0.isShot && $0.depthError < 0.3 * $0.speed }
        var front = 0.3 * (2 * e.faceVisibility - 1) - 0.1          // slightly for "behind": the usual place

        // Just after contact the chest faces the net. Seen from behind, the right shoulder is then on the right.
        var back = 0.0, seen = 0.0
        for c in contacts {
            let a = c + Int(0.05 * kin.sampleRate), b = min(kin.frameCount - 1, c + Int(0.3 * kin.sampleRate))
            guard a <= b else { continue }
            for f in a...b {
                guard let l = kin.series.point(.leftShoulder, f), let r = kin.series.point(.rightShoulder, f), kin.heightPx[f] > 1 else { continue }
                let x = (r.x - l.x) / kin.heightPx[f]
                guard abs(x) > 0.05 else { continue }
                seen += 1
                if x > 0 { back += 1 }
            }
        }
        if seen >= 5 { front += 0.4 * (1 - 2 * back / seen) }

        // How square-on the player looks: while waiting (where servers stand sideways to the net, so it says
        // little), and just after contact, when the chest faces the net (less so on one-handed backhands).
        var q = e.shoulderRatio
        var lookSpread = 18 + 30 * serveShare
        // In a rally players are turned most of the time. Between the strokes they face the net, and then it counts whether
        // the back or the chest is seen: from the side it is a little of the one now and a little of the other then.
        let waitingFrames = (0..<kin.frameCount).filter { f in !contacts.contains { kin.times[f] - kin.times[$0] > -1 && kin.times[f] - kin.times[$0] < 0.8 } }
        let waitingTurns = waitingFrames.map { BodySwings.turn(kin, at: $0) }.filter(\.isFinite)
        if !contacts.isEmpty, serveShare < 0.5, Double(waitingTurns.count) > 0.7 * kin.sampleRate, let m = Stats.median(waitingTurns) { q = abs(m) }
        let atContact = contacts.compactMap { squareAtContact(kin: kin, $0) }
        if let m = Stats.median(atContact) {
            let waiting = Angle.degrees(acos(q.clamped(to: 0...1))), hitting = Angle.degrees(acos(m.clamped(to: 0...1)))
            let hittingSpread = 28 - 8 * serveShare
            let ww = 1 / (lookSpread * lookSpread), wh = 1 / (hittingSpread * hittingSpread)
            q = cos(Angle.radians((waiting * ww + hitting * wh) / (ww + wh)))
            lookSpread = 1 / (ww + wh).squareRoot()
        }
        var agree = true
        if !good.isEmpty {
            // Angle from "straight behind": 0…90°, front or back being decided separately.
            let angles = good.map(\.angleFromCamera)
            let folded = Stats.mean(angles.map { min($0, 180 - $0) }) ?? 45
            let n = Double(good.count)
            // Shots go cross-court or down the line, and somebody may practise the same one all the time.
            let ballSpread = (12 * 12 / n + 9 * 9).squareRoot()
            let look = Angle.degrees(acos(q.clamped(to: 0...1)))
            let wb = 1 / (ballSpread * ballSpread), wl = 1 / (lookSpread * lookSpread)
            let angle = (folded * wb + look * wl) / (wb + wl)
            agree = abs(folded - look) < 35
            q = cos(Angle.radians(angle))
            let away = good.map { ($0.velocity.z / max(2, 1.5 * $0.depthError)).clamped(to: -3...3) }.reduce(0, +) / n
            front -= 0.35 * away
        }
        var out = estimate(q: q, front: front.clamped(to: -0.5...0.5), face: e.faceVisibility, enoughFrames: true,
                           endOn: good.isEmpty ? 0.80 : 0.865)            // 30° when the ball shows the angle
        out.shoulderRatio = q
        if !good.isEmpty { out.confidence = agree ? min(0.97, out.confidence + 0.15) : out.confidence * 0.8 }
        return out
    }
}

/// What the analysis knows about where the camera stands relative to the player.
public struct ViewGeometry: Sendable, Hashable {
    public var view: CameraView
    /// Image-x direction the player faces (towards the net): +1 = right, −1 = left, 0 = unknown.
    /// +1 also means the camera is on the player's right-hand side.
    public var facing: Double
    /// ≈ |cos| of the angle between the camera's line of sight and the player's forward direction:
    /// 1 = straight behind / in front, 0 = side-on.
    public var squareness: Double
    /// Pinhole camera: image centre x and focal length in pixels (from the lens field of view).
    public var imageCenterX: Double = 0
    public var focalPx: Double = 0
    /// How far the camera is turned to the right of looking exactly along the court (or, from the side, across it),
    /// degrees. Only known together with the court.
    public var axisAngle: Double = 0
    /// The court is known, and with it where exactly the camera stands.
    public var isExact = false

    public init(view: CameraView, facing: Double = 0, squareness: Double? = nil) {
        self.view = view
        self.facing = facing
        let def: Double
        switch view {
        case .back, .front, .auto: def = 1
        case .side: def = 0
        case .sideBack, .sideFront: def = 0.7
        }
        self.squareness = squareness ?? def
    }

    /// Which way the camera looks at something seen at x, degrees from the direction towards the net, positive to the
    /// right: 0 = from straight behind the player, −90 = from their right-hand side, 180 = from in front. A player off to
    /// one side of the picture is seen at another angle than one in the middle, which changes how turned they look.
    /// Nil where "diagonal" is all that is known: that is too vague.
    public func bearing(x: Double) -> Double? {
        guard isExact || view.isEndOn || view == .side && facing != 0 else { return nil }
        let straight: Double = switch view {
        case .front, .sideFront: 180
        case .side: facing > 0 ? -90 : 90
        default: 0
        }
        return straight + axisAngle + (focalPx > 0 ? Angle.degrees(atan((x - imageCenterX) / focalPx)) : 0)
    }

    /// Where the ball is usually hit, from the player's feet, in body heights: a forehand is struck an arm and a racket to
    /// the right of a right-hander, and a little in front.
    static func contactOffset(of type: StrokeType, dominant: Side) -> (right: Double, ahead: Double) {
        let beside: Double, ahead: Double
        switch type {
        case .serve: (beside, ahead) = (-0.10, 0.26)            // leaning to the tossing side, well into the court
        case .overhead: (beside, ahead) = (0.05, 0.22)
        case .forehand: (beside, ahead) = (0.44, 0.24)
        case .forehandVolley: (beside, ahead) = (0.38, 0.28)
        case .backhand, .backhandVolley: (beside, ahead) = (-0.37, 0.25)
        case .unknown: (beside, ahead) = (0, 0.24)
        }
        return (beside * dominant.sign, ahead)
    }

    /// How much further from the camera than the player's body that is, in body heights.
    public func contactDepth(of type: StrokeType, dominant: Side) -> Double {
        // Along the camera's line of sight: towards the net, and towards the player's right.
        let from = Self.contactOffset(of: type, dominant: dominant), net = isRear ? squareness : -squareness
        return from.ahead * net - from.right * facing * sideness
    }

    /// Which way shots fly, as an angle from the camera's line of sight (0° = straight away from it, 180° = straight at it).
    public var shotAngle: Double {
        let turned = Angle.degrees(acos(squareness.clamped(to: 0...1)))
        return isRear ? turned : 180 - turned
    }

    /// Camera behind the player: image-right is (roughly) the player's right.
    public var isRear: Bool { view != .front && view != .sideFront }
    public var sideness: Double { (1 - squareness * squareness).squareRoot() }
}

extension ViewClassifier {
    /// Clamps the measured shoulder-width ratio to the range that fits the (possibly user-set) view.
    public static func squareness(measured q: Double?, view: CameraView) -> Double {
        let def = ViewGeometry(view: view).squareness
        guard let q, q.isFinite else { return def }
        switch view {
        case .back, .front, .auto: return q.clamped(to: 0.8...1)
        case .side: return q.clamped(to: 0...0.45)
        case .sideBack, .sideFront: return q.clamped(to: 0.45...0.85)
        }
    }

    /// Which way the player faces in the image (towards the net), from (1) the hand's direction of
    /// travel at contact (strokes go towards the net), (2) which ear is visible (the camera sees the
    /// near side of the head), (3) where the nose points when the face is in profile and, best of all,
    /// (4) where the ball flies.
    public static func facing(kin: Kinematics, swings: [SwingWindow], dominant: Side?, flights: [BallFlight] = []) -> Double {
        var score = 0.0
        // Shots fly towards the net.
        let good = flights.filter(\.isShot)
        if let across = Stats.median(good.map { $0.velocity.x / $0.speed }) { score += 3 * (across / 0.3).clamped(to: -1...1) }
        var votes: [Double] = []
        for s in swings {
            let a = max(0, s.contact - 1), b = min(kin.frameCount - 1, s.contact + 1), d = dominant ?? s.side
            var v = Vec2.zero
            for f in a...b {
                if let p = kin.series.velocity(.wrist(d), f) { v = v + p }
            }
            if v.length > 1e-6 { votes.append(v.x / v.length) }
        }
        if let m = Stats.median(votes) { score += m }

        let conf = kin.series.rawConfidence
        var rightOnly = 0.0, leftOnly = 0.0, total = 0.0
        var noseVotes: [Double] = []
        for f in stride(from: 0, to: kin.frameCount, by: 2) {
            let le = conf[Joint.leftEar.rawValue][f] >= 0.3, re = conf[Joint.rightEar.rawValue][f] >= 0.3
            if le || re { total += 1 }
            if re && !le { rightOnly += 1 }
            if le && !re { leftOnly += 1 }
            if conf[Joint.nose.rawValue][f] >= 0.3, let nose = kin.series.point(.nose, f), kin.heightPx[f] > 1 {
                let ear = kin.series.point(.rightEar, f) ?? kin.series.point(.leftEar, f)
                if let ear, (le != re) { noseVotes.append((nose.x - ear.x) / kin.heightPx[f]) }
            }
        }
        if total >= 10 {
            let r = (rightOnly - leftOnly) / total
            if abs(r) > 0.3 { score += 0.7 * (r > 0 ? 1 : -1) }
        }
        if noseVotes.count >= 10, let m = Stats.median(noseVotes), abs(m) > 0.01 { score += 0.7 * (m > 0 ? 1 : -1) }
        return abs(score) > 0.2 ? (score > 0 ? 1 : -1) : 0
    }
}
