import Foundation

/// Additional checks for a camera behind the tracked baseline. Measurements
/// here are intersections with the net plane, not 3-D ball locations.
struct RallyTrace {
    private struct Sample {
        let t: Double
        let x: Double
        let height: Double
    }
    private var ball: [Sample] = []
    private let scale: Double
    private let start: Double
    private let end: Double
    private var baselineRatio = 0.0
    private var eye = Vec3(0, 0, 0)
    private(set) var receiverAbsent = false

    init(_ report: AnalysisReport, start: Double, end: Double) {
        self.start = start
        self.end = end
        scale = max(1, report.settings.slowMotionFactor)
        guard let camera = report.court, camera.position.z < -1, abs(camera.position.x) < 8,
              let first = report.timelineIndex(at: start) else { return }
        eye = camera.position
        baselineRatio = -eye.z / (CourtModel.netY - eye.z)
        var seen = 0, frames = 0
        for i in first..<report.timeline.count {
            let frame = report.timeline[i]
            if frame.t >= end { break }
            guard frame.t >= start else { continue }
            frames += 1
            if frame.skeleton != nil { seen += 1 }
            guard let p = frame.ball else { continue }
            let ray = camera.direction(to: report.motion?.toFixed(i).apply(p) ?? p)
            guard ray.z > 0.1 else { continue }
            let q = eye + ray * ((CourtModel.netY - eye.z) / ray.z)
            ball.append(Sample(t: frame.t, x: q.x, height: q.y))
        }
        receiverAbsent = frames >= 24 && seen == 0
    }

    /// Recognize the rise and fall of the opening toss independently of
    /// whether the swing was classified as an overhead, a serve or missed.
    func toss() -> RallyCall.ServeAttempt? {
        let opening = ball.prefix { $0.t < start + 3 * scale }
        guard let peak = opening.max(by: { $0.height < $1.height }) else { return nil }
        let height = eye.y + (peak.height - eye.y) * baselineRatio
        let x = eye.x + (peak.x - eye.x) * baselineRatio
        guard (2.5...4.8).contains(height), (0.35...4.2).contains(abs(x)) else { return nil }
        let nearby = opening.filter { abs($0.t - peak.t) < 0.45 * scale && abs($0.x - peak.x) * baselineRatio < 0.95 }
        guard nearby.count >= 6, let up = nearby.first, let down = nearby.last,
              (peak.height - up.height) * baselineRatio > 0.32,
              (peak.height - down.height) * baselineRatio > 0.24,
              min(peak.t - up.t, down.t - peak.t) > 0.16 * scale else { return nil }
        return .init(opponent: false, time: peak.t / scale + 0.4, fromRight: x > 0)
    }

    /// A far serve travels diagonally from one half across the center.
    /// Only use this for comparing consecutive attempts, never for lines.
    func delivery(at t: Double) -> RallyCall.ServeAttempt? {
        guard let first = ball.first(where: { $0.t >= t - 0.06 * scale }),
              first.t - t < 1.15 * scale else { return nil }
        var flight: [Sample] = []
        for p in ball where p.t >= first.t {
            if p.t >= first.t + 0.65 * scale { break }
            if let last = flight.last, p.t - last.t > 0.08 * scale { break }
            flight.append(p)
        }
        guard flight.count >= 5, let a = flight.first, let b = flight.last,
              abs(b.x - a.x) > 0.85, a.height > 1.45, b.height < a.height - 0.45 else { return nil }
        return .init(opponent: true, time: first.t / scale, fromRight: b.x > a.x)
    }

    func stopsAtNet(after serve: Double) -> Bool {
        guard let tip = ball.last, (0.2...0.95).contains((tip.t - serve) / scale),
              abs(tip.x) < 5.5, (0.45...1.38).contains(tip.height),
              end - tip.t >= 0.3 * scale else { return false }
        return ball.contains { $0.t >= serve && $0.t < tip.t && $0.height > tip.height + 0.6 }
    }

    /// A descending track through this strip could also be a normal return.
    /// Require the preceding flight to end nearby and reject renewed play.
    func endsAt(_ drop: NetDrop, after t: Double, serving: Bool) -> Bool {
        guard drop.start >= start, drop.end < end, drop.start > t else { return false }
        let approach = ball.filter { $0.t > max(t, drop.start - 0.75 * scale) && $0.t <= drop.start }
        // Interpolation between unrelated tracks can create a large
        // lateral jump in the final frames. Stop at the last smooth run.
        guard let tip = zip(approach, approach.dropFirst()).reversed().first(where: { a, b in
            let dt = (b.t - a.t) / scale
            return dt <= 0.1 && abs(b.x - a.x) < 0.15 + dt * 60 && abs(b.x - drop.x) < 4.5
        })?.1,
              drop.start - tip.t < 0.52 * scale,
              (0.6...1.65).contains(tip.height) else { return false }
        let dx = drop.x - tip.x
        if abs(dx) > 1.35 {
            // For a fast crosscourt return the track may be lost well
            // before the tape. The drop must lie along the observed path.
            guard !serving, let earlier = approach.last(where: { tip.t - $0.t >= 0.045 * scale }),
                  tip.t - earlier.t < 0.16 * scale else { return false }
            let travel = (tip.x - earlier.x) * (drop.start - tip.t) / (tip.t - earlier.t)
            guard travel * dx > 0, abs(dx) < min(4.5, abs(travel) + 0.4) else { return false }
        }
        let later = ball.filter { $0.t > drop.end && $0.t < drop.end + (serving ? 1.15 : 1.65) * scale }
        if later.contains(where: { $0.height > 1.4 || $0.height < -0.38 }) { return false }
        if serving { return approach.count >= 4 && approach.contains { $0.height > 1.7 } }
        guard end - drop.end < 1.65 * scale, let a = approach.first else { return false }
        // A low shot from well outside the court can descend steeply
        // into the mesh without first appearing below the tape.
        if abs(tip.x) < 4.5, approach.count >= 8, tip.t - a.t > 0.24 * scale,
           abs(dx) < 0.8, approach.contains(where: { abs($0.x) > 8 }),
           approach.contains(where: { $0.height > tip.height + 0.55 }) { return true }
        // A near return travels away from the player and toward the net.
        // A ball falling straight from the far baseline is insufficient.
        if abs(dx) > 1.35 && approach.count >= 5 {
            return approach.contains { (tip.x - $0.x) * dx > 0 && abs(tip.x - $0.x) > 1.4 && $0.height < 1.1 }
        }
        return approach.count >= 5 && approach.contains {
            abs($0.x - tip.x) > 1.6 && $0.height < 1.05 && tip.t - $0.t > 0.1 * scale
        } && tip.t - a.t > 0.12 * scale
    }

    /// A return still travelling outwards beyond the sideline as it
    /// reaches the net cannot land in singles. Require a continuous
    /// descent from the far court with a substantial lateral margin.
    func wideReply(after t: Double) -> Double? {
        guard let tip = ball.last, tip.t > t + 0.6 * scale, abs(eye.x) < 2 else { return nil }
        // A ball below the net's base must be closer than the net.
        // Allow extra margin for its unknown height above the ground.
        let outside = tip.height < -0.15 && abs(eye.x + (tip.x - eye.x) * eye.y / (eye.y - tip.height))
            > CourtModel.singlesHalfWidth + 1.35
        let atPost = (0.9...1.4).contains(tip.height) && abs(tip.x) > CourtModel.singlesHalfWidth + 0.9
        guard outside || atPost, end - tip.t > (outside ? 0.18 : 0.55) * scale else { return nil }
        let tail = ball.filter { $0.t >= max(t + 0.35 * scale, tip.t - 0.45 * scale) }
        guard tail.count >= 6, let a = tail.first, tip.t - a.t > 0.2 * scale,
              a.height > tip.height + 0.58, abs(a.x) < abs(tip.x) - 0.8,
              zip(tail, tail.dropFirst()).allSatisfy({ p, q in
                  q.t - p.t < 0.1 * scale && abs(q.x) >= abs(p.x) - 0.08 && q.height < p.height + 0.08
              }) else { return nil }
        return tip.t + (outside ? 0.16 : 0.5) * scale
    }

    /// A second flight over the tape after a supposed winner is evidence
    /// that the point is still live, even when its bounce was not measured.
    func hasReply(after t: Double, before limit: Double = .infinity) -> Bool {
        let later = ball.filter { $0.t > t + 0.45 * scale && $0.t < min(limit, t + 3.2 * scale) }
        guard later.count >= 5 else { return false }
        // A lob may leave the frame before it descends. A sustained climb
        // well above the net after the bounce also rules out a sure winner.
        var highStart: Double?, previous = -Double.infinity
        for p in later {
            if p.t - previous > 0.1 * scale { highStart = nil }
            previous = p.t
            if p.height > 3.0 {
                if let highStart, p.t - highStart >= 0.14 * scale { return true }
                if highStart == nil { highStart = p.t }
            } else { highStart = nil }
        }
        for (i, p) in later.enumerated() where p.height > 1.45 {
            if later.dropFirst(i + 1).prefix(24).contains(where: {
                $0.t - p.t < 0.55 * scale && $0.height < 1.22 && $0.height < p.height - 0.68
            }) { return true }
        }
        return false
    }
}
