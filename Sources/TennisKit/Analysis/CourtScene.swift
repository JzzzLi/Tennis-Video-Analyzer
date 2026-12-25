import Foundation

/// The player on a court whose camera is known. Everything that otherwise has to be guessed from looks follows exactly:
/// where the player stands, from which side they are seen, how tall they are.
struct CourtScene: Sendable {
    /// The player's baseline is 0, the net lies ahead of them.
    let camera: CourtCamera
    /// Where the player stands: court metres (x across, y along), per frame.
    let feet: [Vec2?]
    /// Measured against the court, m; nil if the feet were hardly ever seen.
    let playerHeight: Double?
    /// The direction in which the player is seen, degrees, in the middle of the session (see `angle(at:)`).
    let usualAngle: Double

    /// Nil if the player can't be standing on this court: then the lines belong to another one, or are no court at all.
    init?(camera: CourtCamera, kin: Kinematics) {
        func places(_ c: CourtCamera) -> [Vec2?] {
            (0..<kin.frameCount).map { f in
                let ankles = Side.allCases.compactMap { kin.series.point(.ankle($0), f) }
                guard !ankles.isEmpty, kin.groundY[f].isFinite else { return nil }
                return c.ground(at: Vec2(ankles.map(\.x).reduce(0, +) / Double(ankles.count), kin.groundY[f]))
            }
        }
        var c = camera, feet = places(camera)
        guard let along = Stats.median(feet.compactMap { $0?.y }) else { return nil }
        // Both ends look the same. The player's is the one they stand on.
        if along > CourtModel.netY { c = camera.fromOtherEnd; feet = places(c) }
        let known = feet.compactMap { $0 }
        guard let x = Stats.median(known.map(\.x)), let y = Stats.median(known.map(\.y)), abs(x) < 12, y > -9, y < CourtModel.netY else { return nil }
        let tall = feet.enumerated().compactMap { f, p -> Double? in
            guard let p, kin.heightPx[f].isFinite, kin.heightPx[f] > 1 else { return nil }
            return kin.heightPx[f] * c.depth(of: Vec3(p.x, 0.9, p.y)) / c.focal
        }
        guard let height = Stats.median(tall), (1.1...2.4).contains(height) else { return nil }
        self.camera = c
        self.feet = feet
        playerHeight = tall.count >= max(5, kin.frameCount / 20) ? height : nil
        usualAngle = Stats.median(known.map { abs(Self.angle(from: c, to: $0)) }) ?? 0
    }

    /// The way from the camera to a place on the court, degrees: 0 = towards the far baseline (the player is seen from
    /// behind), ±90 = across the court (from the side), 180 = back towards the player's own baseline (from in front).
    private static func angle(from c: CourtCamera, to p: Vec2) -> Double {
        Angle.degrees(atan2(p.x - c.position.x, p.y - c.position.z))
    }

    /// From where the player is seen in general.
    var view: CameraView { Self.view(usualAngle) }
    private static func view(_ angle: Double) -> CameraView {
        switch angle {
        case ..<30: return .back
        case ..<63: return .sideBack
        case ...117: return .side
        case ...150: return .sideFront
        default: return .front
        }
    }
    /// What the user says about the camera's place holds where it is about right; what the court shows is exact.
    func view(asked: CameraView) -> CameraView {
        guard asked != .auto else { return view }
        return [-12.0, 0, 12].contains { Self.view((usualAngle + $0).clamped(to: 0...180)) == asked } ? asked : view
    }

    /// |cos| of the angle under which the player is seen: 1 = straight from behind or in front, 0 = from the side.
    var squareness: Double { abs(cos(Angle.radians(usualAngle))) }

    /// Where the player stands around a frame.
    func place(at f: Int) -> Vec2? {
        let near = (max(0, f - 3)...min(feet.count - 1, max(0, f + 3))).compactMap { feet[$0] }
        guard let x = Stats.median(near.map(\.x)), let y = Stats.median(near.map(\.y)) else { return nil }
        return Vec2(x, y)
    }

    /// From where the player is seen at one moment.
    func geometry(at f: Int, view: CameraView) -> ViewGeometry {
        let p = place(at: f) ?? Vec2(0, 0), angle = Self.angle(from: camera, to: p)
        let isRight = camera.position.x > p.x          // the camera is on the player's right-hand side
        var g = ViewGeometry(view: view, facing: view.isEndOn ? 0 : (isRight ? 1 : -1), squareness: view.isEndOn ? 1 : abs(cos(Angle.radians(angle))))
        g.imageCenterX = camera.width / 2
        g.focalPx = camera.focal
        // Which way the camera looks, measured from how it would look straight from behind, from the side or from in front.
        let straight: Double = switch view {
        case .front, .sideFront: 180
        case .side: isRight ? -90 : 90
        default: 0
        }
        g.axisAngle = (Angle.degrees(camera.yaw) - straight).remainder(dividingBy: 360)
        g.isExact = true
        return g
    }
}

/// Follows the ball over the court after each stroke.
struct ShotFollower {
    let camera: CourtCamera
    let tracks: [BallTrack]
    /// Real time of every picture, s, and all that may be the ball there: clearly seen, and faint behind the net.
    let times: [Double]
    let clear: [[BallCandidate]]
    let faint: [[BallCandidate]]?
    let diagonal: Double
    let playerHeight: Double

    func follow(_ l: BallLaunch, type: StrokeType, feet: Vec2, dominant: Side) -> CourtFlight? {
        guard tracks.indices.contains(l.track), times.count > 2 else { return nil }
        let t = tracks[l.track]
        guard l.start < t.count else { return nil }
        let frameTime = Stats.median(zip(times.dropFirst(), times).map { $0 - $1 }.filter { $0 > 0 }) ?? 1.0 / 30
        let bounce = BallTracker.bounces(in: t, frameDiagonal: diagonal).first { $0.index > l.start + 2 }?.index ?? t.count
        let samples = (l.start..<bounce).filter { t.times[$0] >= l.time - 1e-6 && t.times[$0] - l.time < 1.2 }.map {
            CourtFlightFitter.Sample(time: t.times[$0] - l.time, point: t.points[$0], width: t.widths.indices.contains($0) ? t.widths[$0] : 0)
        }
        // Hit an arm and a racket away from the body, a little ahead of it.
        let from = ViewGeometry.contactOffset(of: type, dominant: dominant)
        let place = Vec2(feet.x + from.right * playerHeight, feet.y + from.ahead * playerHeight)
        // Without an arriving ball where and when it was hit is less certain.
        let e = CourtFlightFitter.Expectation(contact: l.position, place: place, give: Vec2(type.isOverhead ? 0.45 : 0.35, 0.45), isServe: type.isOverhead,
                                              contactGive: l.hasIncoming ? 0.02 : 0.15, timeGive: l.hasIncoming ? nil : 0.02)
        let first = times.partitioningIndex { $0 > l.time }
        let spots = times[first...].indices.prefix { times[$0] < l.time + 2.2 }.map { f in
            (time: times[f] - l.time, candidates: clear[f] + (faint.map { $0.indices.contains(f) ? $0[f] : [] } ?? []))
        }
        return CourtFlightFitter.follow(samples: samples, spots: spots, camera: camera, expecting: e, noise: max(0.6, 0.00045 * diagonal), frameTime: frameTime)
    }

    /// What is kept of a flight. The camera's place and the ball's exact size and drag are not known perfectly either: that
    /// adds some 3% to the uncertainty of the speed.
    func detail(_ f: CourtFlight, timeScale: Double) -> ShotDetail {
        var d = ShotDetail(speedError: (f.speedError * f.speedError + 0.0009 * f.speed * f.speed).squareRoot(), contact: Vec2(f.start.x, f.start.z), contactHeight: f.start.y,
                           landing: f.landing, landingError: f.landingError.isFinite ? f.landingError : nil, bounceSeen: f.bounceSeen,
                           flightTime: f.landingTime, netClearance: f.netClearance, netError: f.netError.isFinite ? max(0.05, f.netError) : nil)
        if let end = f.landingTime, end > 0.05, end < 3 {
            let times = (0...30).map { end * Double($0) / 30 }
            let way = CourtFlightFitter.fly(CourtFlightFitter.State(p: f.start, v: f.velocity), spin: .init(top: f.spin, side: f.sidespin), times: times).at
            for (t, p) in zip(times, way) {
                guard let spot = camera.project(p) else { continue }
                d.path.append(spot); d.pathTimes.append(t * timeScale)
            }
        }
        return d
    }
}

private extension Array where Element == Double {
    /// The first index from which on the condition holds; the array is in order.
    func partitioningIndex(where holds: (Double) -> Bool) -> Int {
        var lo = 0, hi = count
        while lo < hi {
            let mid = (lo + hi) / 2
            if holds(self[mid]) { hi = mid } else { lo = mid + 1 }
        }
        return lo
    }
}
