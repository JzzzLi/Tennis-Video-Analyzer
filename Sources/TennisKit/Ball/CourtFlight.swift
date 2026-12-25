import Foundation

/// The flight of a ball over the court, seen from a camera whose place at the court is known.
public struct CourtFlight: Sendable, Hashable {
    /// Where it was hit, court metres (see `CourtCamera`), and how fast it left, m/s.
    public var start: Vec3
    public var velocity: Vec3
    /// Lift coefficients of the spin. Top: + = topspin (the ball drops faster), − = slice. Side: + = curves to the right, seen
    /// from behind.
    public var spin: Double
    public var sidespin: Double
    /// Standard error of the speed, m/s.
    public var speedError: Double
    /// Where and how long after the hit it comes down (or came down, if the bounce was seen).
    public var landing: Vec2?
    public var landingTime: Double?
    public var landingError: Double
    /// Whether the ball was also followed after the bounce: then the landing is measured, not predicted.
    public var bounceSeen: Bool
    /// How high above the net's edge it crossed, m; nil if it doesn't get there. And the standard error of that.
    public var netClearance: Double?
    public var netError = Double.infinity

    public var speed: Double { velocity.length }
}

/// Fits a real flight (gravity, air drag, spin) to a ball's path in the picture.
///
/// One camera can't see distance. But the hit happened where the player stands, the ball falls and slows down as every
/// ball does, it gets smaller as it flies off, and where it bounces it touches the ground, whose every point is known.
public enum CourtFlightFitter {
    public struct Sample: Sendable {
        /// Seconds after the hit.
        public var time: Double
        public var point: Vec2
        /// The ball's width in the picture, px; 0 = not known.
        public var width: Double
        public init(time: Double, point: Vec2, width: Double = 0) { self.time = time; self.point = point; self.width = width }
    }

    // MARK: Flight

    struct State { var p: Vec3, v: Vec3 }

    /// ½ · air density · cross-section / mass, per metre.
    static let air = 0.5 * 1.2 * (Double.pi * BallPhysics.radius * BallPhysics.radius) / 0.0577

    /// The spin, as lift coefficients: topspin (pushes the ball down) and sidespin (pushes it to the right, seen from behind).
    struct Spin { var top: Double; var side: Double = 0 }

    static func acceleration(_ v: Vec3, spin: Spin) -> Vec3 {
        let speed = v.length
        guard speed > 1e-6 else { return Vec3(0, -BallPhysics.gravity, 0) }
        var a = v * (-BallPhysics.drag * speed) - Vec3(0, BallPhysics.gravity, 0)
        // Spin pushes at right angles to the flight.
        let u = v / speed, down = u * u.y - Vec3.up, size = down.length
        if size > 1e-6 {
            let push = air * speed * speed / size
            a = a + down * (push * spin.top) + down.cross(u) * (-push * spin.side)
        }
        return a
    }

    static func step(_ s: State, _ dt: Double, spin: Spin) -> State {
        let a = acceleration(s.v, spin: spin), middle = s.v + a * (0.5 * dt)
        return State(p: s.p + middle * dt, v: s.v + acceleration(middle, spin: spin) * dt)
    }

    /// Follows a ball until it comes down: where it is at each of the times (ascending), then the landing.
    static func fly(_ start: State, spin: Spin, times: [Double], until limit: Double = 3) -> (at: [Vec3], landing: (time: Double, state: State)?) {
        var s = start, t = 0.0, at: [Vec3] = [], next = 0
        at.reserveCapacity(times.count)
        let dt = 0.01
        while next < times.count, times[next] < 0 { at.append(start.p + start.v * times[next]); next += 1 }
        while t < limit {
            let n = step(s, dt, spin: spin)
            let lands = n.p.y < BallPhysics.radius && n.v.y < 0
            let end = lands ? t + dt * max(0, min(1, (s.p.y - BallPhysics.radius) / max(1e-9, s.p.y - n.p.y))) : t + dt
            while next < times.count, times[next] <= end { at.append(Vec3.lerp(s.p, n.p, (times[next] - t) / dt)); next += 1 }
            if lands { return (at, (end, State(p: Vec3.lerp(s.p, n.p, (end - t) / dt), v: n.v))) }
            s = n; t += dt
            if next >= times.count && limit <= t { break }
        }
        return (at, nil)
    }

    /// The same through the first bounce and on until the second: where it is at each of the times.
    static func path(_ start: State, spin: Spin, rebound: Vec3, times: [Double]) -> (at: [Vec3], landing: (time: Double, state: State)?) {
        var (at, landing) = fly(start, spin: spin, times: times)
        if let l = landing, at.count < times.count {
            let second = fly(State(p: l.state.p, v: rebound), spin: Spin(top: 0.05), times: times[at.count...].map { $0 - l.time }, until: 1.5)
            at += second.at
            // After the second bounce nobody follows it any more.
            if at.count < times.count { at += Array(repeating: second.landing?.state.p ?? l.state.p, count: times.count - at.count) }
        }
        return (at, landing)
    }

    // MARK: Fit

    /// What is known before looking at the ball.
    public struct Expectation: Sendable {
        /// Where in the picture the ball was hit.
        public var contact: Vec2
        /// Where over the court that must have been, going by where the player stood, and how far off that may be, m
        /// (x across, y along).
        public var place: Vec2
        public var give: Vec2
        /// +1 if the shot goes towards the far end of the court, −1 towards the near one.
        public var direction: Double
        public var isServe: Bool
        /// How far off the place in the picture may be, m at the player's distance, and the moment of the hit, s (nil: it
        /// lies somewhere between two pictures).
        public var contactGive: Double
        public var timeGive: Double?
        public init(contact: Vec2, place: Vec2, give: Vec2 = Vec2(0.4, 0.45), direction: Double = 1, isServe: Bool = false,
                    contactGive: Double = 0.02, timeGive: Double? = nil) {
            self.contact = contact; self.place = place; self.give = give; self.direction = direction; self.isServe = isServe
            self.contactGive = contactGive; self.timeGive = timeGive
        }
    }

    /// Everything that describes a flight, and how sure it is.
    struct Solution {
        /// Shift of the contact (sideways, up, away: m), velocity, spin, how much wider the ball looks than it is, velocity
        /// after the bounce, how much later than thought it was hit (s), sidespin.
        var q: [Double]
        var cost: Double
        var normal: [[Double]]
        var landing: (time: Double, state: State)?
        var misfit: Double
    }

    /// Follows a shot from the hit until it has bounced. A first idea of the flight comes from the sightings that surely belong
    /// to it; that says where to look for the ball next, however faint it is there, and every find makes the idea better.
    /// - Parameters:
    ///   - samples: the ball's path in the picture from the hit on, before it bounces.
    ///   - spots: everything that may be the ball after those, by picture: seconds after the hit, places and how clear they are.
    ///   - noise: how precisely a slow ball is located, px; a fast one is smeared and located less well.
    ///   - frameTime: from one picture to the next, s.
    public static func follow(samples: [Sample], spots: [(time: Double, candidates: [BallCandidate])] = [], camera: CourtCamera, expecting e: Expectation, noise: Double, frameTime: Double) -> CourtFlight? {
        guard let problem = Problem(camera: camera, expecting: e, noise: noise, frameTime: frameTime) else { return nil }
        var used = samples.sorted { $0.time < $1.time }
        guard used.count >= 3, let last = used.last?.time, last > 0.05, var best = problem.solve(used) else { return nil }

        /// One way in which it may have gone on. Which of two spots is the ball often shows only some pictures later.
        struct Trail { var used: [Sample], solution: Solution, sinceFit = 0, score = 0.0 }
        var trails = [Trail(used: used, solution: best)]
        for (time, candidates) in spots.filter({ $0.time > last && $0.time < 2.2 }).sorted(by: { $0.time < $1.time }) {
            var next: [Trail] = [], isOver = true
            for trail in trails {
                guard let l = trail.solution.landing, time < l.time + 0.32 else { next.append(trail); continue }
                isOver = false
                guard !candidates.isEmpty, let (p, give) = problem.expected(trail.solution, at: time) else { next.append(trail); continue }
                // It may well have bounced a little earlier than expected: then it is higher up already.
                let isAtBounce = abs(time - l.time) < 0.12, early = time > l.time - 0.1 ? 24 * noise : 0
                let near = candidates.compactMap { c -> (spot: BallCandidate, far: Double, gain: Double)? in
                    let d = c.position - p, x = abs(d.x) / (3 * give.x + 3 * noise), y = d.y > 0 ? d.y / (3 * give.y + 3 * noise) : -d.y / (3 * give.y + 3 * noise + early)
                    let far = (x * x + y * y).squareRoot()
                    guard far < 1, abs(d.x) < 30 * noise, abs(d.y) < 30 * noise else { return nil }
                    return (c, far, 1 - far * far + min(0.6, 2 * c.score))
                }.sorted { $0.gain > $1.gain }
                let isUnsure = (near.first?.far ?? 1) > 0.5
                if isAtBounce || isUnsure { next.append(trail) }
                for c in near.prefix(isAtBounce ? 3 : isUnsure ? 2 : 1) {
                    var t = trail
                    t.used.append(Sample(time: time, point: c.spot.position))
                    t.sinceFit += 1; t.score += c.gain
                    if t.sinceFit >= 2 || isAtBounce {
                        guard let better = problem.solve(t.used, from: t.solution) else { continue }
                        // What doesn't fit costs more than it brings.
                        t.score -= max(0, better.cost - t.solution.cost) / 6
                        t.solution = better; t.sinceFit = 0
                    }
                    next.append(t)
                }
            }
            if isOver { break }
            trails = Array(next.sorted { $0.score > $1.score }.prefix(4))
        }
        if let trail = trails.first { best = trail.solution; used = trail.used }
        // Once more from all sides, and without what doesn't belong to it.
        if used.count > samples.count {
            let fitting = used.enumerated().filter { i, s in
                i < samples.count || (problem.place(best, at: s.time).map { $0.distance(to: s.point) < 5 * noise } ?? false)
            }.map(\.element)
            if let better = problem.solve(fitting, from: best) { best = better; used = fitting }
        }
        return problem.flight(best, samples: used)
    }

    /// One flight in front of one camera.
    struct Problem {
        let camera: CourtCamera, e: Expectation, noise: Double
        private let projector: CourtCamera.Projector, right: Vec3, up: Vec3, ray: Vec3, rayLength: Double, depth0: Double
        /// How far off the moment of the hit may be, s: it falls somewhere between two pictures.
        let timing: Double
        let frameTime: Double
        static let smear = 0.06
        static let sideGive = 0.03
        private static let steps = [0.005, 0.005, 0.02, 0.05, 0.05, 0.05, 0.005, 0.01, 0.05, 0.05, 0.05, 0.0005, 0.005]

        init?(camera: CourtCamera, expecting e: Expectation, noise: Double, frameTime: Double) {
            self.camera = camera; self.e = e; self.noise = noise; self.frameTime = frameTime
            timing = e.timeGive ?? max(0.003, 0.35 * frameTime)
            projector = CourtCamera.Projector(camera)
            right = projector.axes.right; up = projector.axes.up
            // The ball was hit on this line of sight, about as far away as the player.
            ray = camera.direction(to: e.contact); rayLength = ray.length
            depth0 = camera.depth(of: Vec3(e.place.x, camera.position.y / 2, e.place.y))
            guard depth0 > 0.5, depth0 < 80, noise > 0 else { return nil }
        }

        private static func spin(_ q: [Double]) -> Spin { Spin(top: q[6], side: q[12]) }

        func start(_ q: [Double]) -> State {
            State(p: camera.position + ray * (depth0 + q[2] / rayLength) + right * q[0] + up * q[1], v: Vec3(q[3], q[4], q[5]))
        }

        func place(_ s: Solution, at time: Double) -> Vec2? {
            path(start(s.q), spin: Self.spin(s.q), rebound: Vec3(s.q[8], s.q[9], s.q[10]), times: [max(0, time - s.q[11])]).at.first.flatMap(projector.project)
        }

        /// Where the ball must be at a time, and how far off that may be (standard error), px.
        func expected(_ s: Solution, at time: Double) -> (place: Vec2, give: Vec2)? {
            guard let here = place(s, at: time) else { return nil }
            var gx: [Double] = [], gy: [Double] = []
            for k in s.q.indices {
                var moved = s
                moved.q[k] += Self.steps[k]
                guard let there = place(moved, at: time) else { return nil }
                gx.append((there.x - here.x) / Self.steps[k]); gy.append((there.y - here.y) / Self.steps[k])
            }
            guard let x = LinearAlgebra.solve(s.normal, gx), let y = LinearAlgebra.solve(s.normal, gy) else { return nil }
            let scale = max(1, s.misfit).squareRoot()
            return (here, Vec2(max(0, zip(x, gx).map(*).reduce(0, +)).squareRoot() * scale, max(0, zip(y, gy).map(*).reduce(0, +)).squareRoot() * scale))
        }

        /// How precisely each of the sightings is located, px.
        private func scatter(_ samples: [Sample]) -> [Double] {
            samples.indices.map { k in
                let a = samples[max(0, k - 1)], b = samples[min(samples.count - 1, k + 1)]
                let way = b.time - a.time > 1e-6 ? a.point.distance(to: b.point) / (b.time - a.time) * frameTime : 0
                return noise + Self.smear * way
            }
        }

        private func evaluate(_ q: [Double], _ samples: [Sample], _ times: [Double], _ sigma: [Double]) -> (r: [Double], landing: (time: Double, state: State)?)? {
            guard abs(q[11]) < 0.05 else { return nil }
            // Until it is hit the ball is about where it is hit.
            let s = start(q), flight = path(s, spin: Self.spin(q), rebound: Vec3(q[8], q[9], q[10]), times: times.map { max(0, $0 - q[11]) })
            guard flight.at.count == samples.count else { return nil }
            var r: [Double] = []
            r.reserveCapacity(3 * samples.count + 14)
            for (k, sample) in samples.enumerated() {
                guard let i = projector.project(flight.at[k]) else { return nil }
                r.append((i.x - sample.point.x) / sigma[k]); r.append((i.y - sample.point.y) / sigma[k])
                if sample.width > 0 {
                    let expected = 2 * BallPhysics.radius * camera.focal / max(0.5, camera.depth(of: flight.at[k])) * q[7]
                    r.append((expected - sample.width) / (0.8 * noise + 0.12 * expected))
                } else { r.append(0) }
            }
            // Before looking: people hit balls within reach, hardly faster than this, with some topspin.
            let give = 3 * noise * depth0 / camera.focal + e.contactGive
            r.append(q[0] / give); r.append(q[1] / give)
            r.append((s.p.x - e.place.x) / e.give.x); r.append((s.p.z - e.place.y) / e.give.y)
            r.append(q[3] / 9)
            r.append(q[4] / (e.isServe ? 6 : 5))
            r.append((q[5] * e.direction - (e.isServe ? 38 : 22)) / 14)
            r.append((q[6] - (e.isServe ? 0.08 : 0.12)) / 0.10)
            r.append((q[7] - 1.1) / 0.2)
            r.append(q[11] / timing)
            r.append(q[12] / (e.isServe ? 0.12 : Self.sideGive))
            if let l = flight.landing {
                // A shot is meant to land in the court: that says little about a single one.
                r.append((l.state.p.z * e.direction - (e.direction > 0 ? 19 : -4.8)) / 7)
                // A bounce takes about a quarter of the upward and a third of the forward speed.
                let v1 = l.state.v
                r.append((q[8] - 0.65 * v1.x) / (1 + 0.15 * abs(v1.z)))
                r.append((q[9] + 0.75 * v1.y) / (0.5 + 0.12 * abs(v1.y)))
                r.append((q[10] - 0.65 * v1.z) / (1 + 0.12 * abs(v1.z)))
            } else { r += [0, 0, 0, 0] }
            return (r, flight.landing.map { ($0.time + q[11], $0.state) })
        }

        private static func cost(_ r: [Double]) -> Double { r.reduce(0) { $0 + (abs($1) <= 2.5 ? $1 * $1 : 5 * abs($1) - 6.25) } }

        /// Least squares, from an earlier solution or from several guesses.
        func solve(_ samples: [Sample], from earlier: Solution? = nil) -> Solution? {
            let times = samples.map(\.time), sigma = scatter(samples), n = Self.steps.count
            var guesses: [[Double]] = []
            if let earlier { guesses = [earlier.q] } else {
                for speed in [14.0, 24, 38] { for lift in [1.0, 4.5] {
                    let up = e.isServe ? lift - 5 : lift
                    guesses.append([0, 0, 0, 0, up, speed * e.direction, e.isServe ? 0.08 : 0.12, 1.1, 0, 4, 0.6 * speed * e.direction, 0, 0])
                } }
            }
            var best: Solution? = nil
            for guess in guesses {
                var q = guess
                guard var now = evaluate(q, samples, times, sigma) else { continue }
                var c = Self.cost(now.r), damping = 1e-2
                var normal = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
                for _ in 0..<40 {
                    var jac: [[Double]] = []
                    for k in 0..<n {
                        var q2 = q; q2[k] += Self.steps[k]
                        guard let r2 = evaluate(q2, samples, times, sigma)?.r else { break }
                        jac.append(zip(r2, now.r).map { ($0 - $1) / Self.steps[k] })
                    }
                    guard jac.count == n else { break }
                    let r = now.r, w = r.map { abs($0) <= 2.5 ? 1.0 : 2.5 / abs($0) }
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
                    for a in 0..<n { damped[a][a] = damped[a][a] * (1 + damping) + 1e-9 }
                    guard let delta = LinearAlgebra.solve(damped, g.map { -$0 }) else { break }
                    let q2 = zip(q, delta).map { $0 + $1 }
                    if let next = evaluate(q2, samples, times, sigma), Self.cost(next.r) < c {
                        let gain = c - Self.cost(next.r)
                        q = q2; now = next; c = Self.cost(next.r); damping = max(1e-7, damping * 0.3)
                        if gain < 1e-4 * (1 + c) { break }
                    } else {
                        damping *= 6
                        if damping > 1e7 { break }
                    }
                }
                if best == nil || c < best!.cost {
                    best = Solution(q: q, cost: c, normal: normal, landing: now.landing, misfit: c / max(1, Double(2 * samples.count - 4)))
                }
            }
            return best
        }

        func flight(_ s: Solution, samples: [Sample]) -> CourtFlight? {
            // More than three times the expected scatter: not a free flight.
            guard s.misfit < 9 else { return nil }
            let scale = max(1, s.misfit).squareRoot(), first = start(s.q), v = first.v
            guard v.length > 2 else { return nil }
            func error(_ value: ([Double]) -> Double?) -> Double {
                guard let here = value(s.q) else { return .infinity }
                var gradient: [Double] = []
                for k in s.q.indices {
                    var q2 = s.q; q2[k] += Self.steps[k]
                    guard let there = value(q2) else { return .infinity }
                    gradient.append((there - here) / Self.steps[k])
                }
                guard let x = LinearAlgebra.solve(s.normal, gradient) else { return .infinity }
                return max(0, zip(x, gradient).map(*).reduce(0, +)).squareRoot() * scale
            }
            let landing = s.landing
            let before = samples.filter { s in landing.map { s.time < $0.time && s.time > $0.time - 0.2 } ?? false }.count
            let after = samples.filter { s in landing.map { s.time > $0.time } ?? false }.count
            return CourtFlight(start: first.p, velocity: v, spin: s.q[6], sidespin: s.q[12], speedError: error { Vec3($0[3], $0[4], $0[5]).length },
                               landing: landing.map { Vec2($0.state.p.x, $0.state.p.z) }, landingTime: landing?.time,
                               landingError: landing == nil ? .infinity : error { fly(start($0), spin: Self.spin($0), times: []).landing?.state.p.z },
                               bounceSeen: before >= 2 && after >= 2, netClearance: netClearance(first, spin: Self.spin(s.q)),
                               netError: error { netClearance(start($0), spin: Self.spin($0)) })
        }
    }

    static func netClearance(_ start: State, spin: Spin) -> Double? {
        var s = start
        for _ in 0..<600 {
            let n = step(s, 0.005, spin: spin)
            if (s.p.z - CourtModel.netY) * (n.p.z - CourtModel.netY) <= 0, n.p.z != s.p.z {
                let k = (CourtModel.netY - s.p.z) / (n.p.z - s.p.z), p = Vec3.lerp(s.p, n.p, k)
                return p.y - CourtModel.netHeight(atX: p.x)
            }
            if n.p.y < 0 && n.v.y < 0 { return nil }
            s = n
        }
        return nil
    }
}
