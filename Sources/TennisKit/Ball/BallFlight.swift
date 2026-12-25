import Foundation

/// How a tennis ball flies: gravity plus air drag (which takes about 2% of the speed per metre).
public enum BallPhysics {
    public static let radius = 0.0335            // m
    public static let gravity = 9.81             // m/s²
    /// Deceleration = drag · v². ½ · air density · drag coefficient · cross-section / mass.
    public static let drag = 0.5 * 1.2 * 0.55 * (Double.pi * 0.0335 * 0.0335) / 0.0577      // ≈ 0.020 per metre

    /// Speed off the racket from the average speed over a flight of `distance` metres.
    public static func launchSpeed(distance: Double, time: Double) -> Double {
        (exp(drag * distance) - 1) / (drag * time)
    }
}

/// The ball's real, three-dimensional velocity as it leaves the racket, reconstructed from one camera.
public struct BallFlight: Sendable, Hashable {
    /// Metres per second along the camera's axes: x to the right, y down, z away from the camera.
    public var velocity: Vec3
    /// Standard errors from the fit, m/s.
    public var speedError: Double
    public var depthError: Double

    public var speed: Double { velocity.length }
    /// Where the ball goes, as an angle from the camera's line of sight: 0° = straight away from it (the
    /// camera is behind the player), 90° = across the picture, 180° = straight at it.
    public var angleFromCamera: Double { Angle.degrees(atan2(abs(velocity.x), velocity.z)) }
    /// A shot across the court, well enough measured to show its direction; not a ball bounced or tossed by hand.
    public var isShot: Bool {
        speedError < 0.25 * speed && (velocity.x * velocity.x + velocity.z * velocity.z).squareRoot() > max(8, 0.8 * speed)
    }
}

/// Fits a real ball flight to the ball's path in the picture.
///
/// One camera can't see distance, but a flying ball gives it away: flying off, it seems to slow down
/// and shrink towards a vanishing point; coming closer it speeds up. Gravity and drag are known, and the
/// player's height tells how far away the flight starts, so the path determines the full velocity.
public enum BallFlightFitter {

    /// - Parameters:
    ///   - samples: ball positions (px) at times (s) after the hit.
    ///   - start: where the ball was hit (px).
    ///   - distance: how far the player is from the camera, m.
    ///   - focal: focal length, px.
    ///   - center: middle of the picture, px.
    ///   - noise: how precisely the ball is located, px.
    ///   - heading: which way the shot must have gone, if that is known: as an angle from the camera's line of sight
    ///     (see `BallFlight.angleFromCamera`) and how sure that is, degrees. A fast ball close to the camera is out
    ///     of the picture after three or four frames, too few to show all three directions by themselves.
    public static func fit(samples: [(time: Double, point: Vec2)], start: Vec2, distance z0: Double, focal: Double,
                           center: Vec2, noise: Double, heading: (angle: Double, spread: Double)? = nil) -> BallFlight? {
        guard samples.count >= (heading == nil ? 5 : 3), z0 > 0.5, focal > 1, noise > 0,
              let duration = samples.map(\.time).max(), duration >= (heading == nil ? 0.06 : 0.03) else { return nil }
        // Unknowns: where the ball was hit in the picture (roughly known) and its velocity.
        let startSpread = 0.12 * focal / z0            // 12 cm at the player's distance
        let speedSpread = 40.0                         // no shot is much faster than this

        func project(_ q: [Double], _ t: Double) -> Vec2? {
            let v = Vec3(q[2], q[3], q[4]), speed = v.length
            // Along a nearly straight path drag gives distance = ln(1 + k·v·t) / k.
            let way = speed > 1e-6 ? log(1 + BallPhysics.drag * speed * max(0, t)) / (BallPhysics.drag * speed) : t
            let z = z0 + v.z * way
            guard z > 0.3 else { return nil }
            let x = (q[0] - center.x) / focal * z0 + v.x * way
            let y = (q[1] - center.y) / focal * z0 + v.y * way + 0.5 * BallPhysics.gravity * t * t
            return Vec2(center.x + focal * x / z, center.y + focal * y / z)
        }
        func residuals(_ q: [Double]) -> [Double]? {
            var r: [Double] = []
            r.reserveCapacity(2 * samples.count + 6)
            for s in samples {
                guard let p = project(q, s.time) else { return nil }
                r.append((p.x - s.point.x) / noise); r.append((p.y - s.point.y) / noise)
            }
            r.append((q[0] - start.x) / startSpread); r.append((q[1] - start.y) / startSpread)
            for k in 2...4 { r.append(q[k] / speedSpread) }
            if let heading {
                // A little rounding keeps this smooth for shots straight at or away from the camera.
                let across = (q[2] * q[2] + 1).squareRoot()
                r.append((Angle.degrees(atan2(across, q[4])) - heading.angle) / heading.spread)
            }
            return r
        }
        func cost(_ r: [Double]) -> Double {       // Huber: single bad points count less
            r.reduce(0) { $0 + (abs($1) <= 3 ? $1 * $1 : 6 * abs($1) - 9) }
        }

        // Levenberg–Marquardt from three guesses (across the picture, away, towards the camera).
        let n = 5
        guard let first = samples.first(where: { $0.time > 0 }), let later = samples.last(where: { $0.time <= max(0.06, first.time) }) else { return nil }
        let across = (later.point - start) / max(later.time, 1e-3) * (z0 / focal)
        var guesses: [Double] = [0, 15, -15]
        if let heading { guesses.append((abs(across.x) / tan(Angle.radians(heading.angle.clamped(to: 15...165)))).clamped(to: -60...60)) }
        var best: (q: [Double], cost: Double, normal: [[Double]])? = nil
        for depthGuess in guesses {
            var q = [start.x, start.y, across.x.clamped(to: -60...60), across.y.clamped(to: -60...60), depthGuess]
            guard var r = residuals(q) else { continue }
            var c = cost(r), damping = 1e-2
            var normal = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
            for _ in 0..<60 {
                // Numerical derivatives.
                var jac: [[Double]] = []
                for k in 0..<n {
                    let step = k < 2 ? 0.5 : 0.02
                    var q2 = q; q2[k] += step
                    guard let r2 = residuals(q2) else { break }
                    jac.append(zip(r2, r).map { ($0 - $1) / step })
                }
                guard jac.count == n else { break }
                let w = r.map { abs($0) <= 3 ? 1.0 : 3 / abs($0) }
                var g = [Double](repeating: 0, count: n)
                for a in 0..<n {
                    for b in a..<n {
                        var sum = 0.0
                        for i in r.indices { sum += w[i] * jac[a][i] * jac[b][i] }
                        normal[a][b] = sum; normal[b][a] = sum
                    }
                    for i in r.indices { g[a] += w[i] * jac[a][i] * r[i] }
                }
                var damped = normal
                for a in 0..<n { damped[a][a] *= 1 + damping }
                guard let delta = LinearAlgebra.solve(damped, g.map { -$0 }) else { break }
                let q2 = zip(q, delta).map { $0 + $1 }
                if let r2 = residuals(q2), cost(r2) < c {
                    let gain = c - cost(r2)
                    q = q2; r = r2; c = cost(r2); damping = max(1e-7, damping * 0.3)
                    if gain < 1e-6 * (1 + c) { break }
                } else {
                    damping *= 5
                    if damping > 1e8 { break }
                }
            }
            if best == nil || c < best!.cost { best = (q, c, normal) }
        }
        guard let best else { return nil }

        // How well is it determined?
        let freedom = Double(2 * samples.count - n + (heading == nil ? 0 : 1))
        let misfit = best.cost / max(1, freedom)
        guard misfit < 9 else { return nil }           // three times the expected scatter: not a free flight
        let scale = max(1, misfit).squareRoot()
        let v = Vec3(best.q[2], best.q[3], best.q[4])
        guard v.length > 1 else { return nil }
        func error(of gradient: [Double]) -> Double? {
            LinearAlgebra.solve(best.normal, gradient).map { x in max(0, zip(x, gradient).map(*).reduce(0, +)).squareRoot() * scale }
        }
        guard let speedError = error(of: [0, 0, v.x / v.length, v.y / v.length, v.z / v.length]),
              let depthError = error(of: [0, 0, 0, 0, 1]) else { return nil }
        return BallFlight(velocity: v, speedError: speedError, depthError: depthError)
    }
}
