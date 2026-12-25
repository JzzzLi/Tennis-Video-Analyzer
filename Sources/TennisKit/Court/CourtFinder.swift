import Foundation
import CoreGraphics

/// Finds the lines of a tennis court in a picture, and from them where the camera stands.
///
/// A court line is a bright bar between two darker sides. All long straight bars are collected (there are many more of
/// them: fences, benches, the net). Then pairs of them are tried as pairs of court lines: two lines along the court
/// and two across it settle where the camera stands and where it looks. (Filmed from the side there is often only one
/// across it, a baseline; that will do if it is roughly known what lens was used.) The place from which most of the
/// court's lines fall on bright bars wins, and is then adjusted until all lines fit as well as they can.
public enum CourtFinder {

    /// A grey picture, row by row.
    public struct Picture: Sendable {
        public let width: Int
        public let height: Int
        public var pixels: [UInt8]
        public init(width: Int, height: Int, pixels: [UInt8]) {
            precondition(pixels.count == width * height)
            self.width = width; self.height = height; self.pixels = pixels
        }
    }

    public struct Finding: Sendable, Equatable {
        /// The camera in the pixels of the picture looked at.
        public var camera: CourtCamera
        /// The share of the court's lines within the picture that are really there, 0–1.
        public var support: Double
        /// How far the lines lie from where they should, px (root mean square).
        public var error: Double
        /// How many lines along and across the court were found.
        public var linesAlong: Int
        public var linesAcross: Int
        /// The share of the net's upper edge within the picture that is there; nil if it isn't in the picture.
        public var netSupport: Double?
        /// How much paint there is where a court has none, 0–1: lines that run on past the baselines or the service lines.
        /// Then these are other lines than they were taken for.
        public var overrun: Double = 0
        /// Good enough to rely on. The fewer lines there are, the better they have to match.
        public var isCertain: Bool {
            let lines = linesAlong + linesAcross
            guard linesAlong >= 1, linesAcross >= 1, lines >= 4, error < 2.5, overrun < 0.35 else { return false }
            return support - overrun >= (lines == 4 ? 0.945 : lines == 5 ? 0.75 : 0.6) + ((netSupport ?? 1) < 0.2 ? 0.2 : 0)
        }
    }

    /// - Parameter fieldOfView: across the long side of the picture, degrees, if it is known; it need not be exact.
    public static func find(in picture: Picture, fieldOfView: Double? = nil) -> Finding? {
        let bars = Bars(picture)
        let lines = Array((bars.lines(steep: false) + bars.lines(steep: true)).sorted { $0.length > $1.length }.prefix(34))
        guard lines.count >= 4 else { return nil }
        let long = Double(max(picture.width, picture.height)) / 2
        let known = fieldOfView.map { long / tan(Angle.radians($0) / 2) }
        // Anything between a very wide lens and a short telephoto lens.
        let focals = known.map { f in [0.8, 0.9, 1, 1.1, 1.25].map { f * $0 } } ?? stride(from: log(0.75), through: log(5), by: 0.11).map { long * exp($0) }
        func best(of guesses: [CourtCamera]) -> Finding? {
            guesses.compactMap { refine($0, bars: bars, focal: known).flatMap { judge($0, bars: bars) } }.max { rank($0) < rank($1) }
        }
        let first = best(of: places(lines: lines, focals: focals, bars: bars, acrossLines: 2))
        if let first, first.isCertain { return first }
        // Without knowing the lens, what phones have: 50 to 75 degrees.
        let phone = known.map { f in [0.93, 1, 1.07].map { f * $0 } } ?? [50.0, 58, 66, 75].map { long / tan(Angle.radians($0) / 2) }
        let second = best(of: places(lines: Array(lines.prefix(26)), focals: phone, bars: bars, acrossLines: 1))
        guard let first, let second else { return first ?? second }
        return second.isCertain || rank(second) > rank(first) ? second : first
    }

    static func rank(_ f: Finding) -> Double {
        f.support * Double(min(8, f.linesAlong + f.linesAcross)) * (0.7 + 0.6 * (f.netSupport ?? 0.5)) * (1 - f.overrun) / (1 + 0.1 * f.error)
    }

    // MARK: From pairs of lines to camera places

    /// A straight bright bar in the picture: along = slope · (row − middle row) + offset, where a steep one is looked at row
    /// by row and a flat one column by column.
    struct Line {
        var steep: Bool
        var slope: Double, offset: Double
        /// Rows (columns) on which it is there.
        var length: Double
    }

    /// The middle of the paint. The court's measures are taken to the outer edges of the lines, which are 5 cm wide,
    /// the baselines mostly 10 cm: from close by that is several pixels.
    private static let along: [Double] = [-doubles, -singles, 0, singles, doubles]
    private static let across: [Double] = [0.05, service, CourtModel.length - service, CourtModel.length - 0.05]
    private static let doubles = CourtModel.doublesHalfWidth - 0.025, singles = CourtModel.singlesHalfWidth - 0.025
    private static let service = CourtModel.serviceLineFromBaseline + 0.025
    /// The painted lines from end to end, in court metres.
    static let paint: [(Vec2, Vec2)] = along.map { x in
        x == 0 ? (Vec2(0, service), Vec2(0, CourtModel.length - service)) : (Vec2(x, 0), Vec2(x, CourtModel.length))
    } + across.enumerated().map { i, z in
        i == 1 || i == 2 ? (Vec2(-singles, z), Vec2(singles, z)) : (Vec2(-CourtModel.doublesHalfWidth, z), Vec2(CourtModel.doublesHalfWidth, z))
    }

    /// Where the lines would run on if they didn't end there.
    private static let unpainted: [(Vec2, Vec2)] = {
        let end = CourtModel.length, out = CourtModel.doublesHalfWidth
        var all: [(Vec2, Vec2)] = [(Vec2(0, 0.5), Vec2(0, service - 0.4)), (Vec2(0, end - 0.5), Vec2(0, end - service + 0.4))]
        for x in along where x != 0 { all += [(Vec2(x, -0.4), Vec2(x, -5.5)), (Vec2(x, end + 0.4), Vec2(x, end + 5.5))] }
        for (i, z) in across.enumerated() {
            for side in [-1.0, 1] {
                all.append(i == 1 || i == 2 ? (Vec2(side * (singles + 0.25), z), Vec2(side * (doubles - 0.25), z)) : (Vec2(side * (out + 0.3), z), Vec2(side * (out + 3), z)))
            }
        }
        return all
    }()

    /// Tries all pairs of lines as pairs of lines along the court, together with one or two others as lines across it.
    /// Returns the best places, best first.
    private static func places(lines: [Line], focals: [Double], bars: Bars, acrossLines: Int) -> [CourtCamera] {
        let cx = Double(bars.width) / 2, cy = Double(bars.height) / 2
        func pairs(_ v: [Double]) -> [(Double, Double)] {
            v.indices.flatMap { i in v.indices.filter { $0 > i }.map { (v[i], v[$0]) } }
        }
        let alongPairs = pairs(along), acrossPairs = pairs(across)
        let samples = Samples(spacing: 1.0)
        struct Guess { var camera: CourtCamera; var score: Double }

        // Camera axes: x right, y up, z forward. The plane through the camera and a line has the normal n; two
        // parallel lines share the direction n1 × n2.
        struct Pair { var a: Vec3, b: Vec3, direction: Vec3 }
        nonisolated(unsafe) var found: [[Guess]] = []
        let lock = NSLock()
        let jobs = focals.count * 8
        DispatchQueue.concurrentPerform(iterations: jobs) { job in
            let focal = focals[job / 8]
            let normals = lines.map { l -> Vec3 in
                (l.steep ? Vec3(focal, l.slope * focal, cx - l.offset) : Vec3(l.slope * focal, focal, l.offset - cy)).normalized
            }
            var all: [Pair] = []
            for i in normals.indices {
                for j in normals.indices where j > i {
                    let d = normals[i].cross(normals[j]), size = d.length
                    guard size > 0.015 else { continue }         // (nearly) the same line twice
                    all.append(Pair(a: normals[i], b: normals[j], direction: d * ((d.z < 0 ? -1 : 1) / size)))
                }
            }
            var top: [Guess] = []
            /// The court's axes as seen from the camera are turned into the camera's axes as seen from the court.
            func consider(x: Double, h: Double, z: Double, ex: Vec3, ey: Vec3, ez: Vec3) {
                let axes = CourtCamera.Axes(right: Vec3(ex.x, ey.x, ez.x), up: Vec3(ex.y, ey.y, ez.y), forward: Vec3(ex.z, ey.z, ez.z))
                let least = top.count < 40 ? 0 : top.last!.score
                let score = samples.score(position: Vec3(x, h, z), axes: axes, focal: focal, bars: bars)
                guard score > least else { return }
                let camera = CourtCamera(position: Vec3(x, h, z), axes: axes, focal: focal, width: Double(bars.width), height: Double(bars.height))
                top.insert(Guess(camera: camera, score: score), at: top.firstIndex { $0.score < score } ?? top.count)
                if top.count > 40 { top.removeLast() }
            }
            /// Held level within reason, and not looking at the sky or straight down.
            func isLikely(up ey: Vec3) -> Bool { abs(ey.x) < 0.18 * ey.y && ey.z > -0.8 && ey.z < 0.3 }

            for k in stride(from: job % 8, to: all.count, by: 8) {
                let l = all[k], ez = l.direction
                if acrossLines == 1 {
                    for n in normals {
                        // It runs at right angles to the other two, in its own plane through the camera.
                        let az = n.dot(ez), side = n.cross(ez), size = side.length
                        guard abs(az) > 0.02, size > 0.05 else { continue }
                        var ey = ez.cross(side / size)
                        if ey.y < 0 { ey = -ey }
                        guard isLikely(up: ey) else { continue }
                        let ex = ey.cross(ez), ax = l.a.dot(ex), bx = l.b.dot(ex)
                        guard abs(ax) > 1e-4, abs(bx) > 1e-4 else { continue }
                        let s1 = l.a.dot(ey) / ax, s2 = l.b.dot(ey) / bx, u = n.dot(ey) / az
                        guard abs(s1 - s2) > 1e-3 else { continue }
                        for p in alongPairs {
                            let h = (p.1 - p.0) / abs(s1 - s2), x = (p.0 + p.1) / 2 - (s1 + s2) / 2 * h
                            guard h > 0.6, h < 8, abs(x) < 20 else { continue }
                            for q in across where (-15...39).contains(q - u * h) { consider(x: x, h: h, z: q - u * h, ex: ex, ey: ey, ez: ez) }
                        }
                    }
                    continue
                }
                for c in all {
                    guard abs(ez.dot(c.direction)) < 0.08 else { continue }
                    var ey = ez.cross(c.direction).normalized
                    if ey.y < 0 { ey = -ey }
                    guard isLikely(up: ey) else { continue }
                    let ex = ey.cross(ez)
                    let ax = l.a.dot(ex), bx = l.b.dot(ex), az = c.a.dot(ez), bz = c.b.dot(ez)
                    guard abs(ax) > 1e-4, abs(bx) > 1e-4, abs(az) > 1e-4, abs(bz) > 1e-4 else { continue }
                    // A line along the court lies at x = camera x + s · camera height, one across it at z = camera z + u · height.
                    let s1 = l.a.dot(ey) / ax, s2 = l.b.dot(ey) / bx, u1 = c.a.dot(ey) / az, u2 = c.b.dot(ey) / bz
                    guard abs(s1 - s2) > 1e-3, abs(u1 - u2) > 1e-3 else { continue }
                    for p in alongPairs {
                        let h1 = (p.1 - p.0) / abs(s1 - s2)
                        guard h1 > 0.3, h1 < 25 else { continue }
                        for q in acrossPairs {
                            let h2 = (q.1 - q.0) / abs(u1 - u2)
                            guard abs(h1 - h2) < 0.1 * (h1 + h2) / 2 else { continue }
                            let h = (h1 + h2) / 2
                            let x = (p.0 + p.1) / 2 - (s1 + s2) / 2 * h, z = (q.0 + q.1) / 2 - (u1 + u2) / 2 * h
                            guard abs(x) < 40, z > -45, z < 70 else { continue }
                            consider(x: x, h: h, z: z, ex: ex, ey: ey, ez: ez)
                        }
                    }
                }
            }
            lock.lock(); found.append(top); lock.unlock()
        }
        // Many of them are nearly the same place: keep one of each.
        var kept: [Guess] = []
        for g in found.joined().sorted(by: { ($0.score, $0.camera.position.x) > ($1.score, $1.camera.position.x) }) {
            let same = kept.contains {
                $0.camera.position.distance(to: g.camera.position) < 0.12 * g.camera.position.y + 0.3 && abs($0.camera.focal / g.camera.focal - 1) < 0.05
                    && $0.camera.axes.forward.dot(g.camera.axes.forward) > 0.9995
            }
            if !same { kept.append(g) }
            if kept.count >= 60 { break }
        }
        return kept.map(\.camera)
    }

    /// Points along all court lines.
    private struct Samples {
        struct Stretch { var start: Vec3, step: Vec3, count: Int, isAlong: Bool }
        let stretches: [Stretch]

        init(spacing: Double) {
            stretches = paint.map { a, b in
                let n = max(2, Int(a.distance(to: b) / spacing))
                return Stretch(start: Vec3(a.x, 0, a.y), step: Vec3((b.x - a.x) / Double(n), 0, (b.y - a.y) / Double(n)), count: n + 1, isAlong: a.x == b.x)
            }
        }

        /// How well the court's lines, seen from there, match the bright bars: pixels that match minus some of those that don't.
        func score(position: Vec3, axes: CourtCamera.Axes, focal: Double, bars: Bars) -> Double {
            var sum = 0.0
            let cx = Double(bars.width) / 2, cy = Double(bars.height) / 2
            for s in stretches {
                let d = s.start - position
                var x = d.dot(axes.right), y = d.dot(axes.up), z = d.dot(axes.forward)
                let dx = s.step.dot(axes.right), dy = s.step.dot(axes.up), dz = s.step.dot(axes.forward)
                // The line's direction in the picture, from its two ends in front of the camera.
                var last: Vec2? = nil
                for _ in 0..<s.count {
                    defer { x += dx; y += dy; z += dz }
                    guard z > 0.2 else { last = nil; continue }
                    let p = Vec2(cx + focal * x / z, cy - focal * y / z)
                    defer { last = p }
                    guard let last else { continue }
                    let step = p - last, length = step.length
                    guard length > 0.5, p.x > 2, p.y > 2, p.x < Double(bars.width) - 3, p.y < Double(bars.height) - 3 else { continue }
                    let weight = min(40, length)
                    if let off = bars.nearest(to: p, direction: step, slopeTolerance: 0.25) {
                        sum += weight * (1 - off * off / 100)
                    } else {
                        sum -= 0.4 * weight
                    }
                }
            }
            return sum
        }
    }

    // MARK: Fitting all lines

    /// Moves the camera until the court's lines lie on the bright bars as well as possible.
    /// - Parameter isStraight: the lens doesn't bend straight lines.
    static func refine(_ camera: CourtCamera, bars: Bars, focal known: Double? = nil, isStraight: Bool = false) -> CourtCamera? {
        let n = 8
        var q = [camera.position.x, camera.position.y, camera.position.z, camera.yaw, camera.pitch, camera.roll, log(camera.focal), camera.bend]
        let steps = [0.01, 0.005, 0.01, 1e-4, 1e-4, 1e-4, 1e-3, 1e-3]
        func make(_ q: [Double]) -> CourtCamera {
            CourtCamera(position: Vec3(q[0], q[1], q[2]), yaw: q[3], pitch: q[4], roll: q[5], focal: exp(q[6]), width: camera.width, height: camera.height, bend: q[7])
        }
        let windows: [Double] = [10, 10, 10, 9, 8, 7, 6, 5, 5, 4, 4, 4, 4, 4]
        for window in windows {
            // Which spots of the picture belong to which points of the court, going by the present place.
            let matches = matches(for: make(q), bars: bars, window: window)
            guard matches.count >= 20 else { return nil }
            var normal = [[Double]](repeating: [Double](repeating: 0, count: n), count: n), right = [Double](repeating: 0, count: n)
            func add(_ row: [Double], _ residual: Double, _ weight: Double) {
                for a in 0..<n {
                    right[a] -= weight * row[a] * residual
                    for b in 0..<n { normal[a][b] += weight * row[a] * row[b] }
                }
            }
            /// Something known beforehand about one of the numbers.
            func expect(_ k: Int, _ value: Double, give: Double) {
                var row = [Double](repeating: 0, count: n)
                row[k] = 1 / give
                add(row, (q[k] - value) / give, 1)
            }
            let here = CourtCamera.Projector(make(q))
            let moved = (0..<n).map { k in var q2 = q; q2[k] += steps[k]; return CourtCamera.Projector(make(q2)) }
            for m in matches {
                guard let p = here.project(m.place) else { continue }
                let r = (p - m.spot).dot(m.normal)
                var row = [Double](repeating: 0, count: n)
                for k in 0..<n {
                    guard let p2 = moved[k].project(m.place) else { continue }
                    row[k] = (p2 - p).dot(m.normal) / steps[k]
                }
                add(row, r, abs(r) < 1.5 ? 1 : 1.5 / abs(r))
            }
            // People hold a camera level, phones straighten most of what their lenses bend, and the file may tell the lens.
            expect(5, 0, give: 0.1)
            expect(7, 0, give: isStraight ? 1e-7 : 0.01)
            if let known { expect(6, log(known), give: 0.15) }
            for a in 0..<n { normal[a][a] *= 1.0001 }
            guard let delta = LinearAlgebra.solve(normal, right) else { return nil }
            for k in 0..<n { q[k] += delta[k] }
            guard q.allSatisfy(\.isFinite), q[1] > 0.2, q[1] < 40, abs(q[5]) < 0.3, abs(q[7]) < 0.15 else { return nil }
        }
        // Somewhere around the court, with a lens that people use.
        var c = make(q)
        if isStraight { c.bend = 0 }
        guard c.position.y > 0.3, c.position.y < 15, abs(c.position.x) < 25, abs(c.position.z - CourtModel.netY) < 40, (25...110).contains(c.fieldOfViewDegrees) else { return nil }
        return c
    }

    private struct Match { var place: Vec3, spot: Vec2, normal: Vec2, line: Int }

    /// Points of the court's lines, about every 8 px, with the bright bar found there.
    private static func matches(for camera: CourtCamera, bars: Bars, window: Double) -> [Match] {
        var out: [Match] = []
        walk(paint, camera, bars: bars) { line, place, p, direction in
            let along = direction.normalized, normal = Vec2(-along.y, along.x)
            guard let off = bars.offset(at: p, direction: direction, within: window, slopeTolerance: 0.2) else { return }
            // Bars are measured along the row or column.
            let spot = p + (abs(direction.y) > abs(direction.x) ? Vec2(off, 0) : Vec2(0, off))
            out.append(Match(place: place, spot: spot, normal: normal, line: line))
        }
        return out
    }

    /// Goes along lines on the ground, as far as they are within the picture, in steps of about 8 px.
    private static func walk(_ lines: [(Vec2, Vec2)], _ camera: CourtCamera, bars: Bars, _ visit: (_ line: Int, _ place: Vec3, _ p: Vec2, _ direction: Vec2) -> Void) {
        let projector = CourtCamera.Projector(camera)
        for (i, l) in lines.enumerated() {
            let a = Vec3(l.0.x, 0, l.0.y), b = Vec3(l.1.x, 0, l.1.y), n = Int(max(40, 17 * a.distance(to: b)))
            var next = 0.0, last: Vec2? = nil
            for k in 0...n {
                let place = Vec3.lerp(a, b, Double(k) / Double(n))
                if a.z == b.z, a.z < 0.1 || a.z > CourtModel.length - 0.1, abs(place.x) < 0.25 { continue }       // the baselines' centre marks
                guard let p = projector.project(place) else { last = nil; continue }
                defer { last = p }
                guard let last else { continue }
                next -= (p - last).length
                guard next <= 0, p.x > 2, p.y > 2, p.x < Double(bars.width) - 3, p.y < Double(bars.height) - 3 else { continue }
                next = 8
                visit(i, place, p, p - last)
            }
        }
    }

    /// How much of the court is really there, seen from this place.
    static func judge(_ camera: CourtCamera, bars: Bars) -> Finding? {
        var seen = [Int: (all: Int, found: Int)](), squares = 0.0, count = 0, all = 0.0, found = 0.0
        walk(paint, camera, bars: bars) { line, place, p, direction in
            var s = seen[line] ?? (0, 0)
            s.all += 1
            // The net hides much of what is behind it.
            let weight = isBehindNet(place, from: camera.position) ? 0.35 : 1
            all += weight
            if let off = bars.offset(at: p, direction: direction, within: 4, slopeTolerance: 0.2) {
                s.found += 1; count += 1; found += weight
                let across = min(abs(direction.x), abs(direction.y)) / direction.length      // measured along the row, not at right angles
                squares += off * off * (1 - across * across)
            }
            seen[line] = s
        }
        guard all >= 20, count > 0 else { return nil }
        var empty = 0, painted = 0
        walk(unpainted, camera, bars: bars) { _, _, p, direction in
            empty += 1
            if bars.offset(at: p, direction: direction, within: 4, slopeTolerance: 0.2) != nil { painted += 1 }
        }
        // Lines of which a fair piece is in the picture and most of that is there.
        let there = seen.filter { $0.value.all >= 6 && Double($0.value.found) >= 0.5 * Double($0.value.all) }.keys
        func isAlong(_ i: Int) -> Bool { i < along.count }
        let net = netSupport(camera, bars: bars)
        return Finding(camera: camera, support: found / all, error: (squares / Double(count)).squareRoot(),
                       linesAlong: there.filter(isAlong).count, linesAcross: there.filter { !isAlong($0) }.count, netSupport: net,
                       overrun: empty >= 15 ? Double(painted) / Double(empty) : 0)
    }

    private static func isBehindNet(_ p: Vec3, from eye: Vec3) -> Bool {
        let a = p.z - CourtModel.netY, b = eye.z - CourtModel.netY
        guard a * b < 0 else { return false }
        let k = b / (b - a), x = eye.x + (p.x - eye.x) * k
        return abs(x) < CourtModel.doublesHalfWidth + 0.914 && eye.y * (1 - k) < CourtModel.netHeight(atX: x)
    }

    private static func netSupport(_ camera: CourtCamera, bars: Bars) -> Double? {
        let projector = CourtCamera.Projector(camera), edge = CourtModel.doublesHalfWidth + 0.914
        var all = 0, found = 0, last: Vec2? = nil
        for k in 0...120 {
            let x = edge * (Double(k) / 60 - 1)
            guard let p = projector.project(Vec3(x, CourtModel.netHeight(atX: x) - 0.03, CourtModel.netY)) else { last = nil; continue }
            defer { last = p }
            guard let last, p.x > 2, p.y > 2, p.x < Double(bars.width) - 3, p.y < Double(bars.height) - 3 else { continue }
            all += 1
            if bars.offset(at: p, direction: p - last, within: 8, slopeTolerance: 0.2) != nil { found += 1 }
        }
        return all >= 15 ? Double(found) / Double(all) : nil
    }

    // MARK: Bright bars

    /// All places where a row or a column of the picture crosses a bright bar.
    struct Bars {
        let width: Int, height: Int
        private var rows: Crossings          // steep bars, crossed by going along rows
        private var columns: Crossings       // flat bars, crossed by going down columns

        init(_ p: Picture) {
            width = p.width; height = p.height
            let widest = max(8, Int(0.016 * Double(max(p.width, p.height))))
            var turned = [UInt8](repeating: 0, count: p.pixels.count)
            p.pixels.withUnsafeBufferPointer { src in
                turned.withUnsafeMutableBufferPointer { dst in
                    for y in 0..<p.height { for x in 0..<p.width { dst[x * p.height + y] = src[y * p.width + x] } }
                }
            }
            rows = Crossings(p.pixels, columns: p.width, rows: p.height, widest: widest)
            columns = Crossings(turned, columns: p.height, rows: p.width, widest: widest)
        }

        func lines(steep: Bool) -> [Line] { (steep ? rows : columns).lines().map { Line(steep: steep, slope: $0.slope, offset: $0.offset, length: $0.length) } }

        /// Distance to the nearest bar running in that direction, along the row or column; nil if there is none within 10 px.
        @inline(__always) func nearest(to p: Vec2, direction d: Vec2, slopeTolerance: Double) -> Double? {
            offset(at: p, direction: d, within: 10, slopeTolerance: slopeTolerance).map(abs)
        }

        /// Where the nearest bar is, measured along the row (steep ones) or column (flat ones).
        @inline(__always) func offset(at p: Vec2, direction d: Vec2, within window: Double, slopeTolerance: Double) -> Double? {
            abs(d.y) > abs(d.x) ? rows.offset(row: Int(p.y), place: p.x, slope: d.x / d.y, within: window, slopeTolerance: slopeTolerance)
                : columns.offset(row: Int(p.x), place: p.y, slope: d.y / d.x, within: window, slopeTolerance: slopeTolerance)
        }
    }

    /// The bars crossed on each row of a picture (which may be a picture turned on its side).
    struct Crossings {
        struct Crossing { var row: Int32, place: Float, slope: Float, width: Float, contrast: Float }
        let columnCount: Int, rowCount: Int
        private(set) var all: [Crossing] = []
        /// For every pixel the crossing nearest to it on its row, within `reach`; −1 = none.
        private var nearest: [Int32]
        private static let reach = 10

        init(_ pixels: [UInt8], columns w: Int, rows h: Int, widest: Int) {
            columnCount = w; rowCount = h
            let bands = 16
            nonisolated(unsafe) var parts = [[Crossing]](repeating: [], count: bands)
            let lock = NSLock()
            pixels.withUnsafeBufferPointer { px in
                nonisolated(unsafe) let base = px.baseAddress!
                DispatchQueue.concurrentPerform(iterations: bands) { band in
                    let from = max(1, h * band / bands), to = min(h - 1, h * (band + 1) / bands)
                    guard from < to else { return }
                    let part = Self.scan(base, columns: w, rows: from..<to, widest: widest)
                    lock.lock(); parts[band] = part; lock.unlock()
                }
            }
            all = Array(parts.joined())
            nearest = [Int32](repeating: -1, count: w * h)
            let crossings = all
            nearest.withUnsafeMutableBufferPointer { near in
                for (i, c) in crossings.enumerated() {
                    let row = Int(c.row) * w, middle = Int(c.place.rounded())
                    for x in max(0, middle - Self.reach)...min(w - 1, middle + Self.reach) {
                        let other = near[row + x]
                        if other < 0 || abs(crossings[Int(other)].place - Float(x)) > abs(c.place - Float(x)) { near[row + x] = Int32(i) }
                    }
                }
            }
        }

        @inline(__always) func offset(row: Int, place: Double, slope: Double, within window: Double, slopeTolerance: Double) -> Double? {
            let x = Int(place.rounded())
            guard row >= 0, row < rowCount, x >= 0, x < columnCount else { return nil }
            let i = nearest[row * columnCount + x]
            guard i >= 0 else { return nil }
            let c = all[Int(i)], off = Double(c.place) - place
            guard abs(off) <= window, abs(Double(c.slope) - slope) < slopeTolerance else { return nil }
            return off
        }

        /// Looks for a rise in brightness followed by a fall not too far on.
        private static func scan(_ p: UnsafePointer<UInt8>, columns w: Int, rows: Range<Int>, widest: Int) -> [Crossing] {
            var out: [Crossing] = []
            var rising = [Int32](repeating: 0, count: w)
            let steepest: Int32 = 26
            rising.withUnsafeMutableBufferPointer { g in
                for y in rows {
                    let above = p + (y - 1) * w, here = p + y * w, below = p + (y + 1) * w
                    @inline(__always) func value(_ x: Int) -> Int32 { Int32(above[x]) + 2 * Int32(here[x]) + Int32(below[x]) }
                    for x in 1..<(w - 1) { g[x] = value(x + 1) - value(x - 1) }
                    g[0] = 0; g[w - 1] = 0
                    /// Where exactly the edge is, and how far it moves sideways from one row to the next.
                    func edge(_ x: Int) -> (place: Float, slope: Float, strength: Float) {
                        let a = Float(g[x - 1]), b = Float(g[x]), c = Float(g[x + 1]), curve = a - 2 * b + c
                        let shift = abs(curve) > 1e-3 ? max(-0.6, min(0.6, 0.5 * (a - c) / curve)) : 0
                        let down = Float(Int32(below[x - 1]) + 2 * Int32(below[x]) + Int32(below[x + 1]) - Int32(above[x - 1]) - 2 * Int32(above[x]) - Int32(above[x + 1]))
                        return (Float(x) + shift, -down / b, abs(b))
                    }
                    var rise = -1
                    for x in 2..<(w - 2) {
                        let v = g[x]
                        if v > steepest, v >= g[x - 1], v > g[x + 1] {
                            if rise < 0 || x - rise > widest || 2 * v >= g[rise] { rise = x }
                        } else if v < -steepest, v <= g[x - 1], v < g[x + 1], rise >= 0 {
                            defer { rise = -1 }
                            guard x - rise <= widest else { continue }
                            var inside = 0
                            for k in rise...x { inside = max(inside, Int(here[k])) }
                            let contrast = inside - Int(max(here[max(0, rise - 2)], here[min(w - 1, x + 2)]))
                            guard contrast >= 9 else { continue }
                            let l = edge(rise), r = edge(x)
                            let slope = (l.slope * l.strength + r.slope * r.strength) / (l.strength + r.strength)
                            guard abs(slope) < 1.25, abs(l.slope - r.slope) < 0.8 else { continue }
                            out.append(Crossing(row: Int32(y), place: (l.place + r.place) / 2, slope: slope, width: r.place - l.place, contrast: Float(contrast)))
                        }
                    }
                }
            }
            return out
        }

        /// The long straight bars: every crossing votes for the lines through it that run roughly in its direction.
        func lines(atMost limit: Int = 40) -> [(slope: Double, offset: Double, length: Double)] {
            guard all.count > 20 else { return [] }
            let slopeStep = 0.005, slopes = 501, middle = Double(rowCount) / 2, first = -1.25
            let margin = 1.25 * middle, offsetStep = 2.0, offsets = Int((Double(columnCount) + 2 * margin) / offsetStep) + 1
            var votes = [Float](repeating: 0, count: slopes * offsets)
            var isUsed = [Bool](repeating: false, count: all.count)
            func vote(_ c: Crossing, _ sign: Float, _ v: UnsafeMutableBufferPointer<Float>) {
                let row = Double(c.row) - middle, centre = Int(((Double(c.slope) - first) / slopeStep).rounded())
                let weight = sign * min(1, c.contrast / 30)
                for s in max(0, centre - 24)...min(slopes - 1, max(0, centre + 24)) {
                    let offset = Double(c.place) - (first + Double(s) * slopeStep) * row
                    let o = Int((offset + margin) / offsetStep)
                    if o >= 0 && o < offsets { v[s * offsets + o] += weight }
                }
            }
            votes.withUnsafeMutableBufferPointer { v in for c in all { vote(c, 1, v) } }

            var out: [(slope: Double, offset: Double, length: Double)] = []
            var weak = 0
            while out.count < limit, weak < 12 {
                // The strongest line left; neighbouring cells share its votes.
                var best = 0, most: Float = 0
                votes.withUnsafeBufferPointer { v in
                    for i in v.indices where v[i] > most { most = v[i]; best = i }
                }
                guard most > 12 else { break }
                var slope = first + Double(best / offsets) * slopeStep, offset = (Double(best % offsets) + 0.5) * offsetStep - margin
                var members: [Int] = []
                for (tolerance, slopeTolerance) in [(5.0, 0.2), (3.0, 0.2), (2.0, 0.2), (2.0, 0.2)] {
                    members = all.indices.filter { i in
                        let c = all[i]
                        return !isUsed[i] && abs(Double(c.place) - slope * (Double(c.row) - middle) - offset) < tolerance && abs(Double(c.slope) - slope) < slopeTolerance
                    }
                    guard members.count >= 10 else { break }
                    var sw = 0.0, sr = 0.0, sp = 0.0, srr = 0.0, srp = 0.0
                    for i in members {
                        let c = all[i], w = Double(min(1, c.contrast / 30)), r = Double(c.row) - middle
                        sw += w; sr += w * r; sp += w * Double(c.place); srr += w * r * r; srp += w * r * Double(c.place)
                    }
                    let d = sw * srr - sr * sr
                    guard d > 1e-6 else { break }
                    slope = (sw * srp - sr * sp) / d
                    offset = (sp - slope * sr) / sw
                }
                // Its votes are spent, whatever it is.
                votes.withUnsafeMutableBufferPointer { v in
                    for i in members { isUsed[i] = true; vote(all[i], -1, v) }
                    for ds in -1...1 { for o in -1...1 {
                        let i = best + ds * offsets + o
                        if i >= 0 && i < v.count { v[i] = 0 }
                    } }
                }
                // Rows on which it is there, in pieces of some length: scattered hits are chance.
                var length = 0, run = 0, last = -10
                for r in members.map({ Int(all[$0].row) }).sorted() where r != last {
                    if r - last <= 3 { run += r - last } else { if run >= 12 { length += run }; run = 0 }
                    last = r
                }
                if run >= 12 { length += run }
                if length >= 30 { out.append((slope, offset, Double(length))) } else { weak += 1 }
            }
            return out
        }
    }
}
