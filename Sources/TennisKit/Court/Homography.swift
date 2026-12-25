import Foundation

/// A planar projective transform (3×3, row-major), estimated from point correspondences with the
/// normalised Direct Linear Transform. Used to map image pixels onto the court plane (metres).
public struct Homography: Codable, Sendable, Equatable {
    public var m: [Double]

    public init(_ m: [Double]) {
        precondition(m.count == 9)
        self.m = m
    }

    public static let identity = Homography([1, 0, 0, 0, 1, 0, 0, 0, 1])

    public func apply(_ p: Vec2) -> Vec2? {
        let w = m[6] * p.x + m[7] * p.y + m[8]
        guard abs(w) > 1e-12 else { return nil }
        return Vec2((m[0] * p.x + m[1] * p.y + m[2]) / w, (m[3] * p.x + m[4] * p.y + m[5]) / w)
    }

    public static func * (a: Homography, b: Homography) -> Homography {
        var r = [Double](repeating: 0, count: 9)
        for i in 0..<3 { for j in 0..<3 { for k in 0..<3 { r[3 * i + j] += a.m[3 * i + k] * b.m[3 * k + j] } } }
        return Homography(r)
    }

    public var inverse: Homography? {
        let a = m
        let c00 = a[4] * a[8] - a[5] * a[7], c01 = a[5] * a[6] - a[3] * a[8], c02 = a[3] * a[7] - a[4] * a[6]
        let det = a[0] * c00 + a[1] * c01 + a[2] * c02
        guard abs(det) > 1e-15 else { return nil }
        let inv = [
            c00, a[2] * a[7] - a[1] * a[8], a[1] * a[5] - a[2] * a[4],
            c01, a[0] * a[8] - a[2] * a[6], a[2] * a[3] - a[0] * a[5],
            c02, a[1] * a[6] - a[0] * a[7], a[0] * a[4] - a[1] * a[3],
        ].map { $0 / det }
        return Homography(inv)
    }

    /// Least-squares homography mapping `src` onto `dst` (at least 4 non-collinear pairs).
    public static func fit(from src: [Vec2], to dst: [Vec2]) -> Homography? {
        guard src.count == dst.count, src.count >= 4 else { return nil }
        guard let (ts, sn) = normalize(src), let (td, dn) = normalize(dst) else { return nil }

        // Normal equations AᵀA h = Aᵀb with h33 = 1.
        var ata = [[Double]](repeating: [Double](repeating: 0, count: 8), count: 8)
        var atb = [Double](repeating: 0, count: 8)
        func accumulate(_ row: [Double], _ rhs: Double) {
            for i in 0..<8 {
                atb[i] += row[i] * rhs
                for j in 0..<8 { ata[i][j] += row[i] * row[j] }
            }
        }
        for (p, q) in zip(sn, dn) {
            accumulate([p.x, p.y, 1, 0, 0, 0, -p.x * q.x, -p.y * q.x], q.x)
            accumulate([0, 0, 0, p.x, p.y, 1, -p.x * q.y, -p.y * q.y], q.y)
        }
        guard let h = LinearAlgebra.solve(ata, atb) else { return nil }
        let hn = Homography(h + [1])
        guard let tdInv = td.inverse else { return nil }
        var result = tdInv * hn * ts
        let s = result.m[8]
        if abs(s) > 1e-12 { result.m = result.m.map { $0 / s } }
        return result
    }

    /// Hartley normalisation: centroid to the origin, mean distance √2.
    private static func normalize(_ pts: [Vec2]) -> (Homography, [Vec2])? {
        let c = pts.reduce(Vec2.zero, +) / Double(pts.count)
        let meanDist = pts.map { $0.distance(to: c) }.reduce(0, +) / Double(pts.count)
        guard meanDist > 1e-9 else { return nil }
        let s = 2.0.squareRoot() / meanDist
        let t = Homography([s, 0, -s * c.x, 0, s, -s * c.y, 0, 0, 1])
        return (t, pts.map { ($0 - c) * s })
    }
}

public enum LinearAlgebra {
    /// Solves A x = b by Gaussian elimination with partial pivoting.
    public static func solve(_ a: [[Double]], _ b: [Double]) -> [Double]? {
        let n = b.count
        var m = a
        var r = b
        for col in 0..<n {
            var pivot = col
            for row in (col + 1)..<max(col + 1, n) where abs(m[row][col]) > abs(m[pivot][col]) { pivot = row }
            guard abs(m[pivot][col]) > 1e-12 else { return nil }
            if pivot != col { m.swapAt(pivot, col); r.swapAt(pivot, col) }
            for row in (col + 1)..<max(col + 1, n) {
                let f = m[row][col] / m[col][col]
                guard f != 0 else { continue }
                for k in col..<n { m[row][k] -= f * m[col][k] }
                r[row] -= f * r[col]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for row in stride(from: n - 1, through: 0, by: -1) {
            var s = r[row]
            for k in (row + 1)..<max(row + 1, n) { s -= m[row][k] * x[k] }
            x[row] = s / m[row][row]
        }
        return x
    }
}

/// Official court dimensions (ITF), metres.
/// Court coordinates: x across the court (0 = centre line, + = right when looking from the near
/// baseline towards the net), y from the near baseline (0) to the far baseline (23.77).
public enum CourtModel {
    public static let length = 23.77
    public static let doublesWidth = 10.97
    public static let singlesWidth = 8.23
    public static let doublesHalfWidth = 5.485
    public static let singlesHalfWidth = 4.115
    public static let netY = 11.885
    public static let serviceLineFromNet = 6.40
    public static let serviceLineFromBaseline = 11.885 - 6.40

    /// All painted lines as segments in court coordinates.
    public static var lines: [(Vec2, Vec2)] {
        let L = length, dh = doublesHalfWidth, sh = singlesHalfWidth
        let s1 = serviceLineFromBaseline, s2 = L - serviceLineFromBaseline
        return [
            (Vec2(-dh, 0), Vec2(dh, 0)), (Vec2(-dh, L), Vec2(dh, L)),            // baselines
            (Vec2(-dh, 0), Vec2(-dh, L)), (Vec2(dh, 0), Vec2(dh, L)),            // doubles sidelines
            (Vec2(-sh, 0), Vec2(-sh, L)), (Vec2(sh, 0), Vec2(sh, L)),            // singles sidelines
            (Vec2(-sh, s1), Vec2(sh, s1)), (Vec2(-sh, s2), Vec2(sh, s2)),        // service lines
            (Vec2(0, s1), Vec2(0, s2)),                                          // centre service line
            (Vec2(0, 0), Vec2(0, 0.10)), (Vec2(0, L), Vec2(0, L - 0.10)),        // centre marks
        ]
    }

    /// Did a serve bounce where it has to: in the service box diagonally opposite? A ball touching the line is in.
    /// - Parameter serverX: where the server stands across the court. Close to the centre mark either box counts.
    public static func isServiceBox(_ bounce: Vec2, serverX: Double) -> Bool {
        let line = 0.05 + BallPhysics.radius
        guard bounce.y > netY, bounce.y < netY + serviceLineFromNet + line, abs(bounce.x) < singlesHalfWidth + line else { return false }
        return abs(serverX) < 0.15 || bounce.x * (serverX > 0 ? -1 : 1) > -line
    }

    /// Where a ball seen at `p` when it bounced touched the ground: its centre is a ball's radius higher up, which from
    /// a low camera looks like a third of a metre further away.
    public static func groundPoint(ofBallAt p: Vec2, imageToCourt h: Homography) -> Vec2? {
        guard let a = h.apply(p), let b = h.apply(p + Vec2(1, 0)) else { return h.apply(p) }
        let meters = a.distance(to: b)                         // per pixel
        return h.apply(p + Vec2(0, meters > 1e-6 ? min(20, BallPhysics.radius / meters) : 0))
    }

    /// Whether a serve was in, seen in the picture. Nil if it was too close to a line to tell: far away, one pixel
    /// can be a quarter of a metre.
    public static func serveWasIn(ballAt p: Vec2, pixelError e: Double, serverX: Double, imageToCourt h: Homography) -> Bool? {
        let around = [Vec2.zero, Vec2(0, e), Vec2(0, -e), Vec2(e, 0), Vec2(-e, 0)].compactMap { groundPoint(ofBallAt: p + $0, imageToCourt: h) }
        let verdicts = Set(around.map { isServiceBox($0, serverX: serverX) })
        return verdicts.count == 1 ? verdicts.first : nil
    }

    /// The same for a bounce whose place on the ground is known to within `error` (x across, y along), m.
    public static func serveWasIn(_ landing: Vec2, error: Vec2, serverX: Double) -> Bool? {
        let verdicts = Set([Vec2.zero, Vec2(0, error.y), Vec2(0, -error.y), Vec2(error.x, 0), Vec2(-error.x, 0)].map { isServiceBox(landing + $0, serverX: serverX) })
        return verdicts.count == 1 ? verdicts.first : nil
    }

    public static let netLine: (Vec2, Vec2) = (Vec2(-doublesHalfWidth - 0.914, netY), Vec2(doublesHalfWidth + 0.914, netY))
}
