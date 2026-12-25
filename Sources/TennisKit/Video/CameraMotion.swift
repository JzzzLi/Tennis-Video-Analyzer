import Foundation

/// How the camera turned and zoomed while it filmed.
///
/// Held by hand, or following the player, a camera shows the court through a window that moves. As long as it stays in one
/// place, two of its pictures differ by nothing but a plane-to-plane mapping, however deep the scene is. Once that is known
/// for every picture, all places can be carried over to a single one, as if the camera had stood still. Everything else in
/// the analysis then works as usual.
public struct CameraMotion: Codable, Sendable, Equatable {
    /// For every analysed frame: from its picture to the one all places are carried over to (display pixels). The first eight
    /// numbers of the 3×3 matrix, row by row; the ninth is 1.
    var maps: [[Double]]
    /// The frame whose picture that is.
    public private(set) var frame: Int

    init(_ all: [Homography], fixed frame: Int) {
        self.frame = frame
        maps = all.map { h in
            let m = h.m.map { $0 / h.m[8] }
            func cut(_ x: Double, _ digits: Double) -> Double { (x * digits).rounded() / digits }
            return [cut(m[0], 1e7), cut(m[1], 1e7), cut(m[2], 1e3), cut(m[3], 1e7), cut(m[4], 1e7), cut(m[5], 1e3), cut(m[6], 1e10), cut(m[7], 1e10)]
        }
    }

    public var count: Int { maps.count }
    /// From the picture of a frame to the fixed one.
    public func toFixed(_ frame: Int) -> Homography { maps.isEmpty ? .identity : Homography(maps[min(max(0, frame), maps.count - 1)] + [1]) }
    /// From the fixed picture to that of a frame.
    public func fromFixed(_ frame: Int) -> Homography { toFixed(frame).inverse ?? .identity }
    /// From the picture of one frame to that of another.
    public func map(from a: Int, to b: Int) -> Homography { a == b ? .identity : fromFixed(b) * toFixed(a) }

    /// The same movement with everything carried over to the picture of another frame.
    func fixed(to other: Int) -> CameraMotion {
        let back = fromFixed(other)
        return CameraMotion(maps.indices.map { back * toFixed($0) }, fixed: other)
    }
}

extension Homography {
    /// How much longer something small becomes there.
    func scale(at p: Vec2) -> Double {
        guard let a = apply(p), let b = apply(p + Vec2(1, 0)), let c = apply(p + Vec2(0, 1)) else { return 1 }
        let u = b - a, v = c - a
        return abs(u.x * v.y - u.y * v.x).squareRoot()
    }
}

extension Skeleton {
    func carried(by h: Homography) -> Skeleton {
        var out = self
        for j in points.indices where confidences[j] > 0 {
            if let p = h.apply(points[j]) { out.points[j] = p } else { out.confidences[j] = 0 }
        }
        return out
    }
}

extension BallCandidate {
    func carried(by h: Homography) -> BallCandidate? {
        guard let p = h.apply(position) else { return nil }
        let k = h.scale(at: position)
        return BallCandidate(position: p, radius: radius * k, score: score, width: width.map { $0 * k }, length: length.map { $0 * k })
    }
}

extension CourtCamera {
    /// The same camera at another moment, turned and zoomed: `h` leads from this picture to that one.
    func turned(by h: Homography) -> CourtCamera? {
        // Seen from the middles of both pictures, h = K₂ R K₁⁻¹.
        let cx = width / 2, cy = height / 2, m = h.m
        func row(_ i: Int) -> Vec3 {
            // Directions of the first camera: right, down, forward.
            Vec3(m[3 * i] * focal, m[3 * i + 1] * focal, m[3 * i] * cx + m[3 * i + 1] * cy + m[3 * i + 2])
        }
        var z = row(2)
        let size = z.length
        guard size > 1e-12 else { return nil }
        var x = (row(0) - z * cx) / size, y = (row(1) - z * cy) / size
        z = z / size
        if x.cross(y).dot(z) < 0 { return nil }
        if z.z < 0 { x = -x; y = -y; z = -z }
        let f = (x.length * y.length).squareRoot()
        guard f > 1 else { return nil }
        x = (x - z * x.dot(z)).normalized
        y = z.cross(x)
        let a = axes
        func turned(_ v: Vec3) -> Vec3 { a.right * v.x - a.up * v.y + a.forward * v.z }
        return CourtCamera(position: position, axes: Axes(right: turned(x), up: -turned(y), forward: turned(z)), focal: f, width: width, height: height)
    }
}

/// Follows what does not move by itself (walls, lines, spectators) from picture to picture, and from it works out how the
/// camera moved. Written from scratch: corners that can be recognised, their way found by comparing small patches at several
/// sizes, and the one mapping most of them agree on. The player and the ball don't agree, and so don't count.
final class CameraTracker {

    // MARK: Pictures at several sizes

    struct Layer {
        let width: Int, height: Int
        var pixels: [Float]

        /// Half the size.
        func half() -> Layer {
            let w = width / 2, h = height / 2
            var out = [Float](repeating: 0, count: w * h)
            pixels.withUnsafeBufferPointer { p in
                for y in 0..<h {
                    let a = 2 * y * width, b = a + width
                    for x in 0..<w { out[y * w + x] = 0.25 * (p[a + 2 * x] + p[a + 2 * x + 1] + p[b + 2 * x] + p[b + 2 * x + 1]) }
                }
            }
            return Layer(width: w, height: h, pixels: out)
        }
    }

    struct Pyramid {
        var layers: [Layer]
        /// Pixels of the original per pixel of the first layer.
        let scale: Double

        /// - Parameter width: about how wide the first layer is to be.
        init(luma: [UInt8], width w: Int, height h: Int, width target: Int = 480) {
            let k = max(1, Int((Double(w) / Double(target)).rounded())), ow = w / k, oh = h / k
            var out = [Float](repeating: 0, count: ow * oh)
            luma.withUnsafeBufferPointer { p in
                for y in 0..<oh { for x in 0..<ow {
                    var sum = 0
                    for ky in 0..<k { let row = (y * k + ky) * w + x * k; for kx in 0..<k { sum += Int(p[row + kx]) } }
                    out[y * ow + x] = Float(sum) / Float(k * k)
                } }
            }
            layers = [Layer(width: ow, height: oh, pixels: out)]
            while layers.count < 5, layers.last!.width >= 60 { layers.append(layers.last!.half()) }
            scale = Double(k)
        }
        var width: Double { Double(layers[0].width) }
        var height: Double { Double(layers[0].height) }
    }

    // MARK: Corners

    /// Places that can be recognised in every direction, spread over the whole picture.
    static func corners(_ l: Layer, perCell: Int = 2) -> [Vec2] {
        let w = l.width, h = l.height, reach = 3, cell = 30
        guard w > 40, h > 40 else { return [] }
        var xx = [Float](repeating: 0, count: w * h), yy = xx, xy = xx
        l.pixels.withUnsafeBufferPointer { p in
            for y in 1..<(h - 1) { for x in 1..<(w - 1) {
                let i = y * w + x, gx = 0.5 * (p[i + 1] - p[i - 1]), gy = 0.5 * (p[i + w] - p[i - w])
                xx[i] = gx * gx; yy[i] = gy * gy; xy[i] = gx * gy
            } }
        }
        var found: [(p: Vec2, strength: Float)] = []
        for cy in 0...((h - 1) / cell) { for cx in 0...((w - 1) / cell) {
            var here: [(x: Int, y: Int, s: Float)] = []
            for y in stride(from: max(9, cy * cell), to: min(h - 9, (cy + 1) * cell), by: 2) { for x in stride(from: max(9, cx * cell), to: min(w - 9, (cx + 1) * cell), by: 2) {
                var a: Float = 0, b: Float = 0, c: Float = 0
                for dy in -reach...reach { let row = (y + dy) * w + x; for dx in -reach...reach { a += xx[row + dx]; b += yy[row + dx]; c += xy[row + dx] } }
                let s = 0.5 * (a + b - ((a - b) * (a - b) + 4 * c * c).squareRoot())       // the weaker of the two directions
                if s > 60 { here.append((x, y, s)) }
            } }
            here.sort { $0.s > $1.s }
            var kept: [(x: Int, y: Int, s: Float)] = []
            for f in here where kept.count < perCell && !kept.contains(where: { abs($0.x - f.x) < 9 && abs($0.y - f.y) < 9 }) { kept.append(f) }
            found += kept.map { (Vec2(Double($0.x), Double($0.y)), $0.s) }
        } }
        return found.map(\.p)
    }

    // MARK: Finding a patch again

    private static let radius = 7, side = 15

    /// Where the patch around `p` of one picture is in another, near `guess`.
    /// - Parameter warp: how the surroundings of `p` are turned and stretched in the other picture (2×2, row by row).
    static func find(_ p: Vec2, of a: Pyramid, in b: Pyramid, near guess: Vec2, warp: (Double, Double, Double, Double), from top: Int) -> Vec2? {
        let det = warp.0 * warp.3 - warp.1 * warp.2
        guard abs(det) > 0.1 else { return nil }
        let inv = (Float(warp.3 / det), Float(-warp.1 / det), Float(-warp.2 / det), Float(warp.0 / det))
        let n = side * side
        return withUnsafeTemporaryAllocation(of: Float.self, capacity: 3 * n) { memory -> Vec2? in
            let patch = memory.baseAddress!, gx = patch + n, gy = gx + n
            var q = guess
            for level in stride(from: min(top, a.layers.count - 1, b.layers.count - 1), through: 0, by: -1) {
                let s = Double(1 << level), la = a.layers[level], lb = b.layers[level]
                // Middles of pixels: a place x in the first layer is at (x + 0.5) / s - 0.5 in a smaller one.
                let px = Float((p.x + 0.5) / s - 0.5), py = Float((p.y + 0.5) / s - 0.5)
                var qx = Float((q.x + 0.5) / s - 0.5), qy = Float((q.y + 0.5) / s - 0.5)
                let ok = la.pixels.withUnsafeBufferPointer { pa in lb.pixels.withUnsafeBufferPointer { pb -> Bool in
                    func at(_ p: UnsafeBufferPointer<Float>, _ w: Int, _ h: Int, _ x: Float, _ y: Float) -> Float {
                        let x = min(max(x, 0), Float(w - 1) - 0.001), y = min(max(y, 0), Float(h - 1) - 0.001)
                        let ix = Int(x), iy = Int(y), fx = x - Float(ix), fy = y - Float(iy), i = iy * w + ix
                        return (p[i] * (1 - fx) + p[i + 1] * fx) * (1 - fy) + (p[i + w] * (1 - fx) + p[i + w + 1] * fx) * fy
                    }
                    let r = Float(radius)
                    guard px > r / 2, py > r / 2, px < Float(la.width) - r / 2, py < Float(la.height) - r / 2 else { return level > 0 }
                    // The patch as it should look there, and how it changes from pixel to pixel.
                    var mean: Float = 0
                    for v in 0..<side { for u in 0..<side {
                        let dx = Float(u - radius), dy = Float(v - radius)
                        let x = at(pa, la.width, la.height, px + inv.0 * dx + inv.1 * dy, py + inv.2 * dx + inv.3 * dy)
                        patch[v * side + u] = x; mean += x
                    } }
                    mean /= Float(n)
                    var xx: Float = 0, yy: Float = 0, xy: Float = 0, energy: Float = 0
                    for v in 0..<side { for u in 0..<side {
                        let i = v * side + u
                        let dx = 0.5 * (patch[v * side + min(side - 1, u + 1)] - patch[v * side + max(0, u - 1)])
                        let dy = 0.5 * (patch[min(side - 1, v + 1) * side + u] - patch[max(0, v - 1) * side + u])
                        gx[i] = dx; gy[i] = dy
                        xx += dx * dx; yy += dy * dy; xy += dx * dy
                    } }
                    for i in 0..<n { patch[i] -= mean; energy += patch[i] * patch[i] }
                    let d = xx * yy - xy * xy
                    guard d > 1e-3 * (xx + yy) * (xx + yy), xx + yy > 40 else { return level > 0 }
                    var match: Float = 0
                    for _ in 0..<12 {
                        guard qx > 1, qy > 1, qx < Float(lb.width) - 2, qy < Float(lb.height) - 2 else { return false }
                        var bx: Float = 0, by: Float = 0, there: Float = 0, both: Float = 0, own: Float = 0
                        withUnsafeTemporaryAllocation(of: Float.self, capacity: n) { seen in
                            for v in 0..<side { for u in 0..<side {
                                let x = at(pb, lb.width, lb.height, qx + Float(u - radius), qy + Float(v - radius))
                                seen[v * side + u] = x; there += x
                            } }
                            there /= Float(n)
                            for i in 0..<n {
                                let x = seen[i] - there, e = x - patch[i]
                                bx += e * gx[i]; by += e * gy[i]; both += x * patch[i]; own += x * x
                            }
                        }
                        match = both / (own * energy + 1).squareRoot()
                        let sx = (yy * bx - xy * by) / d, sy = (xx * by - xy * bx) / d
                        qx -= max(-3, min(3, sx)); qy -= max(-3, min(3, sy))
                        if sx * sx + sy * sy < 0.0006 { break }
                    }
                    return level > 0 || match > 0.8
                } }
                guard ok else { return nil }
                q = Vec2((Double(qx) + 0.5) * s - 0.5, (Double(qy) + 0.5) * s - 0.5)
            }
            return q
        }
    }

    // MARK: The mapping most of them agree on

    /// - Returns: the mapping from `a` to `b`, and which pairs follow it. Nil if too few do.
    static func agree(_ a: [Vec2], _ b: [Vec2], tolerance: Double = 0.9) -> (map: Homography, inside: [Int])? {
        guard a.count >= 8, var map = common(a, b) else { return nil }
        func off(_ i: Int) -> Double { map.apply(a[i])?.distance(to: b[i]) ?? .infinity }
        // First turning and stretching, then the whole mapping. Every step throws out more of what moves by itself.
        for limit in [3, 2, 1.5, 1.2, tolerance, tolerance, tolerance] {
            let inside = a.indices.filter { off($0) < limit }
            guard inside.count >= 8 else { return nil }
            let p = inside.map { a[$0] }, q = inside.map { b[$0] }
            guard let next = limit > 1.5 || inside.count < 14 ? similar(p, q) : Homography.fit(from: p, to: q) else { return nil }
            map = next
        }
        let inside = a.indices.filter { off($0) < tolerance }
        guard inside.count >= 8, inside.count * 4 >= a.count || areMany(inside.map { a[$0] }) else { return nil }
        return (map, inside)
    }

    /// Enough to be sure, whatever the others do: a player close to the camera can have most of the places on them.
    static func areMany(_ places: [Vec2]) -> Bool { places.count >= 24 && Set(places.map(part)).count >= 14 }

    /// Which part of the picture a place is in.
    private static func part(_ p: Vec2) -> Int { Int(max(0, p.x) / 30) + 64 * Int(max(0, p.y) / 30) }

    /// The shift, turn and stretch that fits in most parts of the picture. Every two pairs suggest one. The player, on whom many
    /// of the places can be, fills only a few parts, and the rest hardly ever moves the same way in two of them by chance.
    private static func common(_ a: [Vec2], _ b: [Vec2]) -> Homography? {
        let all = a.map(part), parts = Array(Set(all)).sorted(), own = all.map { x in parts.firstIndex(of: x)! }
        var best: (fits: Double, c: Double, s: Double, x: Double, y: Double)? = nil
        var seen = [Int](repeating: -1, count: parts.count), state: UInt64 = 5
        func any() -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(a.count))
        }
        for round in 0..<160 {
            let i = any(), k = any(), u = a[k] - a[i], v = b[k] - b[i], size = u.lengthSquared
            guard size > 1600 else { continue }
            let c = (u.x * v.x + u.y * v.y) / size, s = (u.x * v.y - u.y * v.x) / size, stretch = c * c + s * s
            guard stretch > 0.4, stretch < 2.5 else { continue }
            let x = b[i].x - c * a[i].x + s * a[i].y, y = b[i].y - s * a[i].x - c * a[i].y
            var fits = 0.0
            for j in a.indices {
                let dx = c * a[j].x - s * a[j].y + x - b[j].x, dy = s * a[j].x + c * a[j].y + y - b[j].y
                guard dx * dx + dy * dy < 4 else { continue }
                fits += seen[own[j]] == round ? 0.05 : 1
                seen[own[j]] = round
            }
            if fits > best?.fits ?? 0 { best = (fits, c, s, x, y) }
        }
        return best.map { Homography([$0.c, -$0.s, $0.x, $0.s, $0.c, $0.y, 0, 0, 1]) }
    }

    /// Shift, turn and one stretch for everything, by least squares.
    static func similar(_ a: [Vec2], _ b: [Vec2]) -> Homography? {
        let n = Double(a.count), ca = a.reduce(.zero, +) / n, cb = b.reduce(.zero, +) / n
        var re = 0.0, im = 0.0, all = 0.0
        for (p, q) in zip(a, b) {
            let u = p - ca, v = q - cb
            re += u.x * v.x + u.y * v.y; im += u.x * v.y - u.y * v.x; all += u.lengthSquared
        }
        guard all > 1e-9 else { return nil }
        let c = re / all, s = im / all
        return Homography([c, -s, cb.x - c * ca.x + s * ca.y, s, c, cb.y - s * ca.x - c * ca.y, 0, 0, 1])
    }

    /// The mapping from one picture to another, starting from an idea of it.
    static func register(_ a: Pyramid, _ places: [Vec2], to b: Pyramid, near idea: Homography, from top: Int) -> Match? {
        var p = [Vec2?](repeating: nil, count: places.count), q = p
        p.withUnsafeMutableBufferPointer { p in q.withUnsafeMutableBufferPointer { q in
            nonisolated(unsafe) let p = p, q = q
            let parts = 8
            DispatchQueue.concurrentPerform(iterations: parts) { part in
                for i in (places.count * part / parts)..<(places.count * (part + 1) / parts) {
                    let x = places[i]
                    guard let g = idea.apply(x), let gx = idea.apply(x + Vec2(4, 0)), let gy = idea.apply(x + Vec2(0, 4)),
                          g.x > 3, g.y > 3, g.x < b.width - 4, g.y < b.height - 4 else { continue }
                    let u = (gx - g) / 4, v = (gy - g) / 4
                    p[i] = x                                            // it should be in the picture
                    q[i] = find(x, of: a, in: b, near: g, warp: (u.x, v.x, u.y, v.y), from: top)
                }
            }
        } }
        let expected = p.compactMap { $0 }.count
        let pairs = places.indices.compactMap { i in p[i].flatMap { x in q[i].map { (x, $0) } } }
        // What is left over after the first idea is small: that is what has to be agreed on.
        guard expected >= 12 else { return nil }
        let rest = pairs.compactMap { pair in idea.apply(pair.0).map { ($0, pair.1) } }
        guard rest.count == pairs.count, let found = agree(rest.map(\.0), rest.map(\.1)) else { return nil }
        return Match(map: found.map * idea, share: Double(found.inside.count) / Double(expected), pairs: found.inside.map { pairs[$0] })
    }

    /// What two pictures have in common: the mapping between them, the share of the places expected to be in both that
    /// follow it, and those places.
    struct Match {
        var map: Homography, share: Double, pairs: [(Vec2, Vec2)]
        func isSure(_ least: Double) -> Bool { share > least || CameraTracker.areMany(pairs.map(\.0)) }
    }

    // MARK: Where the camera looked

    /// A camera that stays where it is can only turn and zoom.
    struct Look {
        /// From the directions of the first picture to those of this one, and the focal length, px of the first layer.
        var turn: Rotation
        var focal: Double

        /// The mapping from a picture taken like this to one taken like the other.
        func map(to other: Look, middle c: Vec2) -> Homography {
            let r = other.turn * turn.transposed
            let k = Homography([other.focal, 0, c.x, 0, other.focal, c.y, 0, 0, 1])
            let back = Homography([1 / focal, 0, -c.x / focal, 0, 1 / focal, -c.y / focal, 0, 0, 1])
            let m = k * Homography(r.rows) * back
            return Homography(m.m.map { $0 / m.m[8] })
        }
    }

    struct Rotation {
        var rows: [Double]
        static let none = Rotation(rows: [1, 0, 0, 0, 1, 0, 0, 0, 1])
        var transposed: Rotation { Rotation(rows: [rows[0], rows[3], rows[6], rows[1], rows[4], rows[7], rows[2], rows[5], rows[8]]) }
        static func * (a: Rotation, b: Rotation) -> Rotation { Rotation(rows: (Homography(a.rows) * Homography(b.rows)).m) }
        func apply(_ v: Vec3) -> Vec3 {
            Vec3(rows[0] * v.x + rows[1] * v.y + rows[2] * v.z, rows[3] * v.x + rows[4] * v.y + rows[5] * v.z, rows[6] * v.x + rows[7] * v.y + rows[8] * v.z)
        }
        /// The nearest true turn: rounding errors would grow with every turn that is worked out from the ones before.
        var exact: Rotation {
            let x = Vec3(rows[0], rows[1], rows[2]).normalized, z = x.cross(Vec3(rows[3], rows[4], rows[5])).normalized, y = z.cross(x)
            return Rotation(rows: [x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z])
        }
        /// Turned further about an axis, by its length in radians.
        func turned(by w: Vec3) -> Rotation {
            let angle = w.length
            guard angle > 1e-12 else { return self }
            // The axis stays, what is across it turns.
            let k = w / angle, c = cos(angle), s = sin(angle)
            func column(_ e: Vec3) -> Vec3 {
                let along = k * k.dot(e), across = e - along
                return along + across * c + k.cross(e) * s
            }
            let x = column(Vec3(1, 0, 0)), y = column(Vec3(0, 1, 0)), z = column(Vec3(0, 0, 1))
            return Rotation(rows: [x.x, y.x, z.x, x.y, y.y, z.y, x.z, y.z, z.z]) * self
        }
    }

    /// How the second picture of some pairs was taken, if the first one's is known. Least squares, with less and less weight
    /// for what is far off.
    static func look(_ pairs: [(Vec2, Vec2)], from a: Look, near idea: Look, middle c: Vec2, rounds: Int = 5) -> (look: Look, off: Double) {
        var b = Look(turn: idea.turn.exact, focal: idea.focal), off = 0.0
        let back = a.turn.transposed, k = pairs.count > 90 ? pairs.count / 60 : 1
        let rays = stride(from: 0, to: pairs.count, by: k).map { i in (back.apply(Vec3((pairs[i].0.x - c.x) / a.focal, (pairs[i].0.y - c.y) / a.focal, 1)), pairs[i].1 - c) }
        for _ in 0..<rounds {
            var n = [Double](repeating: 0, count: 16), g = [Double](repeating: 0, count: 4), all = [Double]()
            let seen = rays.map { ray -> (u: Double, v: Double, ex: Double, ey: Double) in
                let d = b.turn.apply(ray.0), u = d.x / d.z, v = d.y / d.z, ex = ray.1.x - b.focal * u, ey = ray.1.y - b.focal * v
                all.append((ex * ex + ey * ey).squareRoot())
                return (u, v, ex, ey)
            }
            off = Stats.median(all) ?? 0
            let limit = max(0.25, 2 * off)
            for (i, s) in seen.enumerated() {
                let w = all[i] < limit ? 1 : limit / all[i]
                let jx = [-b.focal * s.u * s.v, b.focal * (1 + s.u * s.u), -b.focal * s.v, b.focal * s.u]
                let jy = [-b.focal * (1 + s.v * s.v), b.focal * s.u * s.v, b.focal * s.u, b.focal * s.v]
                for r in 0..<4 { g[r] += w * (jx[r] * s.ex + jy[r] * s.ey); for q in 0..<4 { n[4 * r + q] += w * (jx[r] * jx[q] + jy[r] * jy[q]) } }
            }
            for r in 0..<4 { n[5 * r] += 1e-6 * n[5 * r] + 1e-9 }
            let normal: [[Double]] = (0..<4).map { r in Array(n[(4 * r)..<(4 * r + 4)]) }
            guard let d = LinearAlgebra.solve(normal, g) else { break }
            b.turn = b.turn.turned(by: Vec3(d[0], d[1], d[2])); b.focal *= exp(d[3].clamped(to: -0.3...0.3))
        }
        return (b, off)
    }

    // MARK: A whole video

    /// Is the camera moving at all? Judged by a few pictures from all over the video. While it is being set up at the start or
    /// taken down at the end doesn't count.
    static func moves(_ pictures: [(luma: [UInt8], width: Int, height: Int)]) -> Bool {
        guard pictures.count >= 3 else { return false }
        let all = pictures.map { Pyramid(luma: $0.luma, width: $0.width, height: $0.height) }, a = all[all.count / 2], places = corners(a.layers[0])
        guard places.count >= 12 else { return false }
        let elsewhere = all.indices.filter { i in
            // Whatever else goes on, on a tripod most of the background stays where it is, to less than a pixel. (In drawn
            // videos there is hardly any background: a fifth of the places is enough.)
            let still = places.filter { p in find(p, of: a, in: all[i], near: p, warp: (1, 0, 0, 1), from: 0).map { $0.distance(to: p) < 0.0025 * a.width } ?? false }
            return Double(still.count) < 0.18 * Double(places.count)
        }
        return 4 * elsewhere.count > all.count
    }

    /// A picture that others are compared with.
    private struct Key { var picture: Pyramid, places: [Vec2], frame: Int }
    private var keys: [Key] = []
    private var previous: Pyramid?
    /// For every picture: which one it was compared with, what they have in common, and how it was taken as far as is known.
    private var frames: [(key: Int, pairs: [(Vec2, Vec2)], look: Look)] = []
    /// Pictures in which the way was lost.
    private(set) var lost = 0
    /// How many pictures there were.
    var count: Int { frames.count }
    private var scale = 1.0, middle = Vec2.zero, width = 0.0, height = 0.0
    private let fieldOfView: Double

    /// - Parameter fieldOfView: across the picture's long side, degrees, as far as that is known: only a first idea.
    init(fieldOfView: Double? = nil) { self.fieldOfView = fieldOfView ?? 55 }

    /// Takes the next picture.
    func add(_ planes: FramePlanes) {
        let now = Pyramid(luma: planes.luma, width: planes.width, height: planes.height)
        scale = now.scale; width = now.width; height = now.height
        middle = Vec2(now.width / 2 - 0.5, now.height / 2 - 0.5)
        defer { previous = now }
        guard let last = frames.last, let previous else {
            let focal = max(width, height) / 2 / tan(Angle.radians(fieldOfView) / 2)
            keys.append(Key(picture: now, places: Self.corners(now.layers[0]), frame: 0))
            frames.append((0, [], Look(turn: .none, focal: focal)))
            return
        }
        // It goes on moving as it did.
        var next = last.look
        if frames.count > 1 {
            let before = frames[frames.count - 2].look
            next = Look(turn: (last.look.turn * before.turn.transposed * last.look.turn).exact, focal: last.look.focal * (last.look.focal / before.focal).clamped(to: 0.9...1.1))
        }
        var k = keys.count - 1, base = frames[keys[k].frame].look
        var found = Self.register(keys[k].picture, keys[k].places, to: now, near: base.map(to: next, middle: middle), from: 3).flatMap { $0.share > 0.35 ? $0 : nil }
        if found == nil {
            // Too different from the picture it was compared with, or a sudden jerk: start again from the last one.
            if keys[k].frame != frames.count - 1 { keys.append(Key(picture: previous, places: Self.corners(previous.layers[0]), frame: frames.count - 1)); k += 1 }
            base = last.look
            for (idea, top) in [(next, 3), (last.look, 4)] where found == nil {
                found = Self.register(keys[k].picture, keys[k].places, to: now, near: base.map(to: idea, middle: middle), from: top).flatMap { $0.isSure(0.25) ? $0 : nil }
            }
        }
        guard let found else {
            lost += 1
            frames.append((k, [], next))
            keys.append(Key(picture: now, places: Self.corners(now.layers[0]), frame: frames.count - 1))
            return
        }
        let look = Self.look(found.pairs, from: base, near: next, middle: middle).look
        frames.append((k, found.pairs, look))
        // Compare with a newer picture before the old one has gone out of sight.
        let inside = keys[k].places.filter { p in found.map.apply(p).map { $0.x > 4 && $0.y > 4 && $0.x < width - 5 && $0.y < height - 5 } ?? false }
        if found.share < 0.6 || !(0.8...1.25).contains(look.focal / base.focal) || Double(inside.count) < 0.6 * Double(keys[k].places.count) {
            keys.append(Key(picture: now, places: Self.corners(now.layers[0]), frame: frames.count - 1))
        }
    }

    /// The mapping from one of the latest pictures to another, in the pixels of the pictures handed in.
    func map(from a: Int, to b: Int) -> Homography { inOriginalPixels(frames[a].look.map(to: frames[b].look, middle: middle)) }

    /// The middles of pixels again: a place x in the original is at x / scale − 0.5 in the first layer, whose first pixel has
    /// its middle at 0. Everywhere else places are counted from the picture's edge.
    private func inOriginalPixels(_ h: Homography) -> Homography {
        let toLayer = Homography([1 / scale, 0, -0.5, 0, 1 / scale, -0.5, 0, 0, 1])
        let back = Homography([scale, 0, 0.5 * scale, 0, scale, 0.5 * scale, 0, 0, 1])
        let m = back * h * toLayer
        return Homography(m.m.map { $0 / m.m[8] })
    }

    /// How every picture was taken if the first one had this focal length, and how badly the pairs then fit together.
    private func follow(focal: Double, every step: Int = 1, rounds: Int = 5) -> (looks: [Look], off: Double) {
        let ratio = focal / frames[0].look.focal, isKey = Set(keys.map(\.frame))
        var looks = frames.map { Look(turn: $0.look.turn, focal: $0.look.focal * ratio) }
        var off = 0.0, count = 0.0
        for i in 1..<max(1, frames.count) where i % step == 0 || isKey.contains(i) {
            guard !frames[i].pairs.isEmpty else {
                // Where the way was lost: as it went on from the picture before.
                let old = frames[i - 1].look, new = frames[i].look, base = looks[i - 1]
                looks[i] = Look(turn: (new.turn * old.turn.transposed * base.turn).exact, focal: base.focal * new.focal / old.focal)
                continue
            }
            let base = looks[keys[frames[i].key].frame]
            // The old idea belongs to another focal length: small turns shrink as it grows.
            let r = Self.look(frames[i].pairs, from: base, near: i > 0 ? Look(turn: looks[i - 1].turn, focal: looks[i].focal) : looks[i], middle: middle, rounds: rounds)
            looks[i] = r.look
            // Only pictures that look somewhere else tell anything about the lens.
            off += r.off; count += 1
        }
        return (looks, count > 0 ? off / count : 0)
    }

    /// The whole movement, in display pixels, carried over to a picture about in the middle of where the camera looked.
    /// - Parameter scale: display pixels per pixel of the pictures.
    func motion(scale s: Double) -> CameraMotion {
        guard frames.count > 1 else { return CameraMotion(frames.map { _ in .identity }, fixed: 0) }
        // With the right lens everything fits together best.
        let step = max(1, frames.count / 150), long = max(width, height) / 2
        func off(_ degrees: Double) -> Double { follow(focal: long / tan(Angle.radians(degrees) / 2), every: step, rounds: 3).off }
        let tried = stride(from: 24.0, through: 84, by: 6).map { ($0, off($0)) }
        var best = tried.min { $0.1 < $1.1 }!
        for width in [3.0, 1.5, 0.75] { for d in [best.0 - width, best.0 + width] { let o = off(d); if o < best.1 { best = (d, o) } } }
        // Where that makes no difference, the lens stays what it was thought to be.
        let usual = off(fieldOfView)
        let field = usual > 1.04 * best.1 + 0.002 ? best.0 : fieldOfView
        var looks = follow(focal: long / tan(Angle.radians(field) / 2)).looks
        foundField = field
        looks = settled(looks)
        // The middle of all directions, not zoomed in or out more than usual.
        let ways = looks.map { Vec3($0.turn.rows[6], $0.turn.rows[7], $0.turn.rows[8]) }, zoom = Stats.median(looks.map(\.focal)) ?? 1
        let middling = ways.reduce(Vec3.zero, +).normalized
        let fixed = looks.indices.min { a, b in
            func off(_ i: Int) -> Double { ways[i].distance(to: middling) + 0.3 * abs(log(looks[i].focal / zoom)) }
            return off(a) < off(b)
        }!
        let own = looks[fixed]
        return CameraMotion(looks.map { l in
            Homography([s, 0, 0, 0, s, 0, 0, 0, 1]) * inOriginalPixels(l.map(to: own, middle: middle)) * Homography([1 / s, 0, 0, 0, 1 / s, 0, 0, 0, 1])
        }, fixed: fixed)
    }
    /// Across the long side of the first picture, degrees.
    private(set) var foundField = 0.0

    /// Small errors add up from one compared picture to the next. Where the camera comes back to a place it has shown before,
    /// those pictures are compared directly, and the difference is spread over the way.
    private func settled(_ start: [Look]) -> [Look] {
        var looks = start
        guard keys.count > 2 else { return looks }
        struct Tie { var a: Int, b: Int, pairs: [(Vec2, Vec2)], weight = 1.0 }
        var ties = keys.indices.dropFirst().map { k -> Tie in
            let i = keys[k].frame, a = frames[i].key
            guard frames[i].pairs.isEmpty else { return Tie(a: a, b: k, pairs: frames[i].pairs) }
            // Where the way was lost, it probably went on about as before.
            let map = looks[keys[a].frame].map(to: looks[i], middle: middle)
            let places = [0.1, 0.5, 0.9].flatMap { x in [0.1, 0.5, 0.9].map { Vec2(x * width, $0 * height) } }
            return Tie(a: a, b: k, pairs: places.compactMap { p in map.apply(p).map { (p, $0) } }, weight: 0.005)
        }
        var far: [(a: Int, b: Int, shift: Double)] = []
        for a in keys.indices { for b in keys.indices where b > a + 1 {
            let map = looks[keys[a].frame].map(to: looks[keys[b].frame], middle: middle), size = map.scale(at: middle)
            guard (0.7...1.4).contains(size), let to = map.apply(middle) else { continue }
            let shift = to.distance(to: middle)
            if shift < 0.4 * width { far.append((a, b, shift)) }
        } }
        far.sort { $0.shift < $1.shift }
        for f in far.prefix(150) {
            let idea = looks[keys[f.a].frame].map(to: looks[keys[f.b].frame], middle: middle)
            if let m = Self.register(keys[f.a].picture, keys[f.a].places, to: keys[f.b].picture, near: idea, from: 4), m.share > 0.4, m.pairs.count >= 20 {
                ties.append(Tie(a: f.a, b: f.b, pairs: m.pairs))
            }
        }
        guard ties.count > keys.count - 1 else { return looks }
        // All of them at once: four unknowns for each but the first.
        let n = 4 * (keys.count - 1)
        var own = keys.map { looks[$0.frame] }
        for _ in 0..<6 {
            var normal = [[Double]](repeating: [Double](repeating: 0, count: n), count: n), g = [Double](repeating: 0, count: n)
            for tie in ties {
                let a = own[tie.a], b = own[tie.b], r = b.turn * a.turn.transposed, k = max(1, tie.pairs.count / 40)
                var rows: [(jx: [Double], jy: [Double], ex: Double, ey: Double)] = []
                for i in stride(from: 0, to: tie.pairs.count, by: k) {
                    let p = tie.pairs[i].0 - middle, q = tie.pairs[i].1 - middle
                    let d = r.apply(Vec3(p.x / a.focal, p.y / a.focal, 1)), u = d.x / d.z, v = d.y / d.z, f = b.focal
                    let jx = [-f * u * v, f * (1 + u * u), -f * v, f * u], jy = [-f * (1 + v * v), f * u * v, f * u, f * v]
                    // Turning the first one is turning the second one back.
                    func back(_ j: [Double]) -> [Double] { (0..<3).map { c in -(j[0] * r.rows[c] + j[1] * r.rows[3 + c] + j[2] * r.rows[6 + c]) } }
                    let e = r.apply(Vec3(-p.x / a.focal, -p.y / a.focal, 0))
                    rows.append((back(jx) + [f * (e.x - u * e.z) / d.z] + jx, back(jy) + [f * (e.y - v * e.z) / d.z] + jy, q.x - f * u, q.y - f * v))
                }
                let off = rows.map { ($0.ex * $0.ex + $0.ey * $0.ey).squareRoot() }, limit = max(0.4, 2 * (Stats.median(off) ?? 0))
                let at = (0..<4).map { 4 * (tie.a - 1) + $0 } + (0..<4).map { 4 * (tie.b - 1) + $0 }
                for (row, o) in zip(rows, off) {
                    let w = tie.weight * (o < limit ? 1 : limit / o)
                    for i in 0..<8 where at[i] >= 0 {
                        g[at[i]] += w * (row.jx[i] * row.ex + row.jy[i] * row.ey)
                        for j in 0..<8 where at[j] >= 0 { normal[at[i]][at[j]] += w * (row.jx[i] * row.jx[j] + row.jy[i] * row.jy[j]) }
                    }
                }
            }
            for i in 0..<n { normal[i][i] = normal[i][i] * (1 + 1e-6) + 1e-6 }
            guard let d = LinearAlgebra.solve(normal, g) else { return looks }
            for k in 1..<keys.count {
                own[k].turn = own[k].turn.turned(by: Vec3(d[4 * k - 4], d[4 * k - 3], d[4 * k - 2]))
                own[k].focal *= exp(d[4 * k - 1].clamped(to: -0.2...0.2))
            }
        }
        for (k, key) in keys.enumerated() { looks[key.frame] = own[k] }
        let isKey = Set(keys.map(\.frame))
        for i in frames.indices where !isKey.contains(i) {
            let base = keys[frames[i].key].frame
            looks[i] = frames[i].pairs.isEmpty ? looks[max(0, i - 1)] : Self.look(frames[i].pairs, from: looks[base], near: looks[i], middle: middle).look
        }
        return looks
    }
}

extension FramePlanes {
    /// What was yellow at another moment, seen the way the camera looks at this one. Places can be off by a pixel, so
    /// everything counts a little wider than it is. Only worked out where this picture itself is yellow: nothing else is
    /// compared.
    /// - Parameter map: from this picture to the other one, in their pixels.
    func yellow(of other: FramePlanes, by map: Homography, atLeast least: Int) -> FramePlanes {
        let w = width, h = height, m = map.m, bands = 8
        var out = [UInt8](repeating: 0, count: w * h)
        out.withUnsafeMutableBufferPointer { out in yellow.withUnsafeBufferPointer { own in other.yellow.withUnsafeBufferPointer { seen in
            nonisolated(unsafe) let out = out, own = own, seen = seen
            DispatchQueue.concurrentPerform(iterations: bands) { band in
                for y in (h * band / bands)..<(h * (band + 1) / bands) { for x in 0..<w where own[y * w + x] >= least {
                    let px = Double(x) + 0.5, py = Double(y) + 0.5, d = m[6] * px + m[7] * py + m[8]
                    let qx = (m[0] * px + m[1] * py + m[2]) / d - 0.5, qy = (m[3] * px + m[4] * py + m[5]) / d - 0.5
                    // Out of sight at that moment: nobody knows whether it is new.
                    guard qx >= 0, qy >= 0, qx < Double(w - 1), qy < Double(h - 1) else { out[y * w + x] = 255; continue }
                    let i = Int(qy) * w + Int(qx)
                    out[y * w + x] = max(max(seen[i], seen[i + 1]), max(seen[i + w], seen[i + w + 1]))
                } }
            }
        } } }
        return FramePlanes(width: w, height: h, scale: scale, luma: [], yellow: out)
    }
}
