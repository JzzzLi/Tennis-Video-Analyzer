import Foundation

/// From points marked by hand to the place of the camera.
extension CourtCamera {

    /// Finds the camera that sees points of the court where somebody marked them. Marks are a few pixels off, and four of
    /// them don't tell a long lens far away from a short one nearby very well: that people hold a camera level, and about
    /// how wide it sees, helps.
    /// - Parameters:
    ///   - marks: places on the ground (court metres: x across, y along) and where they are in the picture. At least four,
    ///     and not all on one line.
    ///   - fieldOfView: across the long side of the picture, degrees, if it is known; it need not be exact.
    public static func fit(to marks: [(place: Vec2, spot: Vec2)], width: Double, height: Double, fieldOfView: Double? = nil) -> CourtCamera? {
        let beside = CourtModel.besideTheLine(marks.map(\.place))
        guard marks.count >= 4, width > 0, height > 0, beside > 0 else { return nil }
        let long = max(width, height) / 2, known = fieldOfView.map { long / tan(Angle.radians($0) / 2) }
        let limit = 0.002 * width            // people hit a point within some pixels
        // How the ground as a whole is seen follows from the marks if they are well spread, but not from marks that are off
        // and close together, or if only one of them lies beside the line of the others. So it is also looked for from
        // everywhere around the court: a camera held level, with a lens that is known, hardly fits from more than one place.
        let starts = (beside > 1 ? seenAs(marks, width: width, height: height, focal: known) : [])
            + around(marks, width: width, height: height, focal: known ?? long / tan(Angle.radians(30)))
        var best: (camera: CourtCamera, cost: Double)? = nil
        for start in starts {
            guard start.position.y > 0, let fitted = adjust(start, to: marks, focal: known, noise: limit) else { continue }
            if best == nil || fitted.cost < best!.cost { best = fitted }
        }
        guard let c = best?.camera, c.position.y > 0.2, c.position.y < 60, (15...130).contains(c.fieldOfViewDegrees) else { return nil }
        return c
    }

    /// Level cameras all around the court that see the middle of the marks where it is, those first that fit best.
    private static func around(_ marks: [(place: Vec2, spot: Vec2)], width: Double, height: Double, focal: Double) -> [CourtCamera] {
        let n = Double(marks.count), place = marks.reduce(Vec2.zero) { $0 + $1.place } / n, spot = marks.reduce(Vec2.zero) { $0 + $1.spot } / n
        let aside = atan((spot.x - width / 2) / focal), below = atan((spot.y - height / 2) / focal)
        var out: [(camera: CourtCamera, off: Double)] = []
        for x in stride(from: -15.0, through: 15, by: 3) {
            for z in stride(from: -15.0, through: 39, by: 4.5) {
                for y in [1.5, 4.5] {
                    let dx = place.x - x, dz = place.y - z
                    guard hypot(dx, dz) > 2 else { continue }
                    let c = CourtCamera(position: Vec3(x, y, z), yaw: atan2(dx, dz) - aside, pitch: atan2(y, hypot(dx, dz)) - below, roll: 0, focal: focal, width: width, height: height)
                    let p = Projector(c)
                    var off = 0.0
                    for m in marks { off += p.project(Vec3(m.place.x, 0, m.place.y)).map { ($0 - m.spot).length } ?? 10 * width }
                    out.append((c, off))
                }
            }
        }
        return out.sorted { $0.off < $1.off }.prefix(12).map(\.camera)
    }

    /// From how the ground as a whole is seen, for different lenses.
    private static func seenAs(_ marks: [(place: Vec2, spot: Vec2)], width: Double, height: Double, focal known: Double?) -> [CourtCamera] {
        guard let h = Homography.fit(from: marks.map(\.place), to: marks.map(\.spot)) else { return [] }
        let long = max(width, height) / 2, cx = width / 2, cy = height / 2, m = h.m
        // Columns: where the directions across and along the court, and its origin, are seen; seen from the middle of the picture.
        let a = Vec3(m[0] - cx * m[6], -(m[3] - cy * m[6]), m[6]), b = Vec3(m[1] - cx * m[7], -(m[4] - cy * m[7]), m[7])
        let c = Vec3(m[2] - cx * m[8], -(m[5] - cy * m[8]), m[8])

        // The two directions are at right angles and equally long: that gives the focal length, unless the view is too flat.
        var focals = [known, long / tan(Angle.radians(30))].compactMap { $0 }
        let across = -(a.x * b.x + a.y * b.y), flat = a.z * b.z
        let sizes = b.x * b.x + b.y * b.y - a.x * a.x - a.y * a.y, depths = a.z * a.z - b.z * b.z
        for square in [across / flat, sizes / depths] where square.isFinite && square > 0.1 * long * long && square < 100 * long * long { focals.append(square.squareRoot()) }

        return focals.compactMap { focal in
            func seen(_ v: Vec3) -> Vec3 { Vec3(v.x / focal, v.y / focal, v.z) }
            var x = seen(a), z = seen(b), t = seen(c)
            let size = 2 / (x.length + z.length)
            guard size.isFinite else { return nil }
            x = x * size; z = z * size; t = t * size
            // The marked points lie in front of the camera.
            let middle = marks.reduce(Vec2.zero) { $0 + $1.place } / Double(marks.count)
            if (x * middle.x + z * middle.y + t).z < 0 { x = -x; z = -z; t = -t }
            x = x.normalized
            z = (z - x * z.dot(x)).normalized
            let y = z.cross(x)
            guard y.length > 0.9 else { return nil }
            // The camera's axes as seen from the court.
            let axes = Axes(right: Vec3(x.x, y.x, z.x), up: Vec3(x.y, y.y, z.y), forward: Vec3(x.z, y.z, z.z))
            return CourtCamera(position: Vec3(-t.dot(x), -t.dot(y), -t.dot(z)), axes: axes, focal: focal, width: width, height: height)
        }
    }

    /// Least squares over the marks and what is known beforehand.
    private static func adjust(_ camera: CourtCamera, to marks: [(place: Vec2, spot: Vec2)], focal known: Double?, noise: Double) -> (camera: CourtCamera, cost: Double)? {
        var q = [camera.position.x, log(camera.position.y), camera.position.z, camera.yaw, camera.pitch, camera.roll, log(camera.focal)]
        let steps = [0.01, 0.002, 0.01, 1e-4, 1e-4, 1e-4, 1e-3], n = steps.count
        func make(_ q: [Double]) -> CourtCamera {
            CourtCamera(position: Vec3(q[0], exp(q[1]), q[2]), yaw: q[3], pitch: q[4], roll: q[5], focal: exp(q[6]), width: camera.width, height: camera.height)
        }
        func residuals(_ q: [Double]) -> [Double]? {
            guard abs(q[1]) < 5, abs(q[6]) < 12 else { return nil }
            let p = Projector(make(q))
            var r: [Double] = []
            for m in marks {
                guard let s = p.project(Vec3(m.place.x, 0, m.place.y)) else { return nil }
                r.append((s.x - m.spot.x) / noise); r.append((s.y - m.spot.y) / noise)
            }
            r.append(q[5] / 0.06)
            r.append(known.map { (q[6] - log($0)) / 0.12 } ?? 0)
            return r
        }
        guard var r = residuals(q) else { return nil }
        var cost = r.reduce(0) { $0 + $1 * $1 }, damping = 1e-3
        for _ in 0..<60 {
            var jac: [[Double]] = []
            for k in 0..<n {
                var q2 = q; q2[k] += steps[k]
                guard let r2 = residuals(q2) else { return nil }
                jac.append(zip(r2, r).map { ($0 - $1) / steps[k] })
            }
            var normal = (0..<n).map { a in (0..<n).map { b in zip(jac[a], jac[b]).reduce(0) { $0 + $1.0 * $1.1 } } }
            for k in 0..<n { normal[k][k] = normal[k][k] * (1 + damping) + 1e-9 }
            guard let delta = LinearAlgebra.solve(normal, (0..<n).map { a in -zip(jac[a], r).reduce(0) { $0 + $1.0 * $1.1 } }) else { break }
            let q2 = zip(q, delta).map { $0 + $1 }
            if let next = residuals(q2), case let c = next.reduce(0, { $0 + $1 * $1 }), c < cost {
                let gain = cost - c
                q = q2; r = next; cost = c; damping = max(1e-9, damping * 0.2)
                if gain < 1e-7 * (1 + cost) { break }
            } else {
                damping *= 8
                if damping > 1e9 { break }
            }
        }
        return (make(q), cost)
    }
}

extension CourtCalibration {
    /// Where the camera must have stood to see the marked points there.
    public func camera(width: Double, height: Double, fieldOfView: Double? = nil) -> CourtCamera? {
        if let fitted { return fitted.scaled(to: width) }
        guard imagePoints.count >= 4, imagePoints.count == courtPoints.count else { return nil }
        return CourtCamera.fit(to: Array(zip(courtPoints, imagePoints)).map { (place: $0, spot: $1) }, width: width, height: height, fieldOfView: fieldOfView)
    }

    /// The marks, to change them.
    public var marks: [CourtMark] {
        zip(courtPoints, imagePoints).compactMap { place, spot in
            CourtModel.landmarks.first { $0.place.distance(to: place) < 0.01 }.map { CourtMark(landmark: $0, spot: spot) }
        }
    }
}

/// A place on the court where lines meet: easy to find in a picture.
public struct CourtLandmark: Identifiable, Equatable, Sendable {
    public let id: Int
    public let place: Vec2
    /// Left and right are those of the player facing the net.
    public let name: String
}

/// A landmark, and where in the picture it is (display pixels).
public struct CourtMark: Identifiable, Equatable, Sendable {
    public var landmark: CourtLandmark
    public var spot: Vec2
    public var id: Int { landmark.id }
    public init(landmark: CourtLandmark, spot: Vec2) { self.landmark = landmark; self.spot = spot }
}

extension CourtModel {
    /// All of them, in the order in which it makes sense to ask for them: from behind, the service lines are nearly
    /// always in the picture as a whole, the corners of the player's own baseline only from further away.
    public static let landmarks: [CourtLandmark] = {
        let d = doublesHalfWidth, s = singlesHalfWidth, near = serviceLineFromBaseline, far = length - serviceLineFromBaseline
        let all: [(Vec2, String)] = [
            (Vec2(-s, near), "the left end of your service line"), (Vec2(s, near), "the right end of your service line"),
            (Vec2(s, 0), "the right singles line and your baseline"), (Vec2(-s, 0), "the left singles line and your baseline"),
            (Vec2(-s, far), "the left end of the far service line"), (Vec2(s, far), "the right end of the far service line"),
            (Vec2(-s, length), "the left singles line and the far baseline"), (Vec2(s, length), "the right singles line and the far baseline"),
            (Vec2(0, near), "the T on your side"), (Vec2(0, far), "the T on the far side"),
            (Vec2(-d, 0), "the left outer corner on your side"), (Vec2(d, 0), "the right outer corner on your side"),
            (Vec2(-d, length), "the left outer corner on the far side"), (Vec2(d, length), "the right outer corner on the far side"),
            (Vec2(0, 0), "the centre mark on your baseline"), (Vec2(0, length), "the centre mark on the far baseline"),
        ]
        return all.enumerated().map { CourtLandmark(id: $0.offset, place: $0.element.0, name: $0.element.1) }
    }()

    /// How many of these places lie beside the line that most of them are on. 0 = all on one line: they can't tell where the
    /// camera is.
    public static func besideTheLine(_ places: [Vec2]) -> Int {
        var least = max(0, places.count - 1)
        for i in places.indices {
            for j in places.indices where j > i {
                let a = places[i], d = places[j] - a
                guard d.length > 0.05 else { continue }
                least = min(least, places.filter { abs(d.x * ($0.y - a.y) - d.y * ($0.x - a.x)) > 0.05 * d.length }.count)
            }
        }
        return least
    }

    /// The landmark to ask for next: the one that follows after the last, but if possible none that lies on a line with two
    /// that are marked already.
    public static func nextLandmark(after last: Int?, marked: [Int]) -> CourtLandmark? {
        let places = landmarks.filter { marked.contains($0.id) }.map(\.place), free = landmarks.filter { !marked.contains($0.id) }
        func helps(_ l: CourtLandmark) -> Bool {
            !places.indices.contains { i in places.indices.contains { j in j > i && besideTheLine([places[i], places[j], l.place]) == 0 } }
        }
        let after = free.filter { $0.id > last ?? -1 }
        return after.first(where: helps) ?? free.first(where: helps) ?? after.first { besideTheLine(places + [$0.place]) > 0 } ?? free.first { besideTheLine(places + [$0.place]) > 0 } ?? free.first
    }
}

extension CourtCamera {
    /// The landmarks this camera has in its picture, and where.
    public func landmarksInPicture(margin: Double = 0.01) -> [CourtMark] {
        let p = Projector(self), edge = margin * width
        return CourtModel.landmarks.compactMap { l in
            guard let q = p.project(Vec3(l.place.x, 0, l.place.y)), q.x > edge, q.y > edge, q.x < width - edge, q.y < height - edge else { return nil }
            return CourtMark(landmark: l, spot: q)
        }
    }

    /// The four of them that lie furthest apart: they say most about where the camera is. Fewer if there aren't four.
    public func bestLandmarks() -> [CourtMark] {
        let all = landmarksInPicture()
        guard all.count > 4 else { return all }
        func area(_ a: Vec2, _ b: Vec2, _ c: Vec2) -> Double { abs((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) }
        /// No three of the four may lie on a line, neither in the picture nor on the court.
        func spread(_ q: [Vec2]) -> Double { min(area(q[0], q[1], q[2]), area(q[0], q[1], q[3]), area(q[0], q[2], q[3]), area(q[1], q[2], q[3])) }
        var best = Array(all.prefix(4)), most = -1.0
        for a in all.indices { for b in (a + 1)..<all.count { for c in (b + 1)..<all.count { for d in (c + 1)..<all.count {
            let four = [all[a], all[b], all[c], all[d]], s = spread(four.map(\.spot))
            if s > most, spread(four.map(\.landmark.place)) > 1 { most = s; best = four }
        } } } }
        return best
    }

    /// The lines of the court the way this camera sees them, for drawing: rows of points, as a lens may bend them. What
    /// lies behind the camera is left out.
    public func seenLines() -> [[Vec2]] {
        CourtModel.lines.flatMap { a, b in seen((0...24).map { let p = a + (b - a) * (Double($0) / 24); return Vec3(p.x, 0, p.y) }) }
    }

    /// The upper edge of the net, the same way.
    public func seenNet() -> [[Vec2]] {
        let post = CourtModel.doublesHalfWidth + 0.914
        return seen((0...24).map { let x = -post + 2 * post * Double($0) / 24; return Vec3(x, CourtModel.netHeight(atX: x), CourtModel.netY) })
    }

    private func seen(_ points: [Vec3]) -> [[Vec2]] {
        let p = Projector(self)
        var rows: [[Vec2]] = [], row: [Vec2] = []
        for point in points {
            if depth(of: point) > 0.3, let q = p.project(point) { row.append(q); continue }
            if row.count > 1 { rows.append(row) }
            row = []
        }
        return row.count > 1 ? rows + [row] : rows
    }
}

extension CourtFinder {
    /// Moves a camera that is about right (from marks made by hand) to where the court's lines lie exactly on the lines in
    /// the picture. Nil if they can't be found near where they should be: then the marks are the better guess.
    public static func snap(_ camera: CourtCamera, to picture: Picture) -> Finding? {
        let bars = Bars(picture), start = camera.scaled(to: Double(picture.width))
        var best: Finding? = nil
        // The marks may be further off than the search for lines reaches: try a few places around.
        for shift in [Vec2(0, 0), Vec2(0, 0.004), Vec2(0, -0.004), Vec2(0.004, 0), Vec2(-0.004, 0)] {
            var c = start
            c.yaw += shift.x; c.pitch += shift.y
            guard let moved = refine(c, bars: bars, focal: start.focal), let f = judge(moved, bars: bars) else { continue }
            if best == nil || f.support > best!.support + 0.02 { best = f }
        }
        // It still has to be about where the marks said.
        guard let best, best.support > 0.5, best.linesAlong >= 1, best.linesAcross >= 1,
              best.camera.position.distance(to: start.position) < 0.35 * max(3, start.position.distance(to: Vec3(0, 0, 3))) else { return nil }
        return best
    }
}
