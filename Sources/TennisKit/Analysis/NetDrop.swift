import Foundation

/// The ordinary flight tracker can lose the ball against the mesh. Keep a
/// separate observation when it falls down the net, even if the preceding
/// flight was too short to fit. Direction is decided later, within a rally.
struct NetDrop: Codable, Sendable {
    let start: Double
    let end: Double
    let x: Double

    private struct Spot {
        let t: Double
        let x: Double
        let height: Double
    }

    /// Intersect each ray with the vertical plane of the net. In these
    /// coordinates a ball caught in the mesh falls almost straight down.
    static func detect(scan: ScanResult, camera: CourtCamera, timeline: [TimelineFrame],
                       factor: Double, edits: [Int]) -> [NetDrop] {
        guard camera.position.z < 0, abs(camera.position.x) < 8, camera.position.y > 1.1,
              scan.ballCandidates.count == timeline.count,
              let faint = scan.faintBalls, faint.count == timeline.count else { return [] }
        var buffer: [[Spot]] = []
        var result: [NetDrop] = []
        let boundaries = Set(edits)
        var resume = -Double.infinity
        for i in timeline.indices {
            let frame = timeline[i]
            if boundaries.contains(i) { buffer.removeAll(keepingCapacity: true); resume = -.infinity }
            guard frame.t > resume else { continue }
            let body = frame.skeleton?.boundingBox
            var row: [Spot] = []
            func add(_ p: Vec2) {
                // Clothing, the racket and the ball being bounced by the
                // server all move through the same strip of the picture.
                if let body, body.contains(CGPoint(x: p.x, y: p.y)) { return }
                let ray = camera.direction(to: p)
                guard ray.z > 0.1 else { return }
                let q = camera.position + ray * ((CourtModel.netY - camera.position.z) / ray.z)
                guard abs(q.x) < CourtModel.doublesHalfWidth + 0.5,
                      q.y >= -0.12, q.y < CourtModel.netHeight(atX: q.x) - 0.04 else { return }
                row.append(Spot(t: frame.t, x: q.x, height: q.y))
            }
            // analyzeStill has already stabilized the ordinary candidates.
            for c in scan.ballCandidates[i] { add(c.position) }
            for c in faint[i] {
                add(scan.motion?.toFixed(i).apply(c.position) ?? c.position)
            }
            if row.isEmpty { continue }
            buffer.removeAll { frame.t - $0[0].t > 0.49 * factor }
            for bottom in row where bottom.height <= 0.17 {
                if let drop = trace(to: bottom, in: buffer, factor: factor) {
                    result.append(drop)
                    resume = frame.t + 0.45 * factor
                    buffer.removeAll(keepingCapacity: true)
                    break
                }
            }
            if frame.t > resume { buffer.append(row) }
        }
        return result
    }

    private static func trace(to bottom: Spot, in buffer: [[Spot]], factor: Double) -> NetDrop? {
        var path = [bottom]
        var last = bottom
        var bridged = false
        for row in buffer.reversed() {
            let dt = (last.t - row[0].t) / factor
            // A dark band of mesh can obscure the middle. Bridge once
            // only when a vertical descent resumes in the same place.
            let gap = dt > 0.078
            if gap && (dt > 0.36 || bridged || path.count < 3) { break }
            guard dt > 0 else { continue }
            let next = row.filter {
                let dy = $0.height - last.height
                if gap { return dy > 0.12 && dy < 0.55 && abs($0.x - last.x) < 0.095 }
                return dy > 0.008 && dy <= 0.035 + dt * 10 &&
                    abs($0.x - last.x) < 0.035 + 4 * dt && abs($0.x - bottom.x) < 0.52
            }.min { abs($0.x - last.x) < abs($1.x - last.x) }
            guard let next else { continue }
            if gap { bridged = true }
            path.append(next)
            last = next
        }
        // The initial deflection may include a sideways kick off the tape.
        // Keep just the straight part of the descent.
        while path.count >= 5, let top = path.last {
            let fall = top.height - bottom.height
            guard fall > 0.32, top.height > 0.38, bottom.t - top.t >= 0.075 * factor else { break }
            let slope = (top.x - bottom.x) / fall
            if path.allSatisfy({ abs($0.x - bottom.x - slope * ($0.height - bottom.height)) < 0.105 }) {
                return NetDrop(start: top.t, end: bottom.t, x: top.x)
            }
            path.removeLast()
        }
        return nil
    }
}
