import Foundation

/// A possible ball position in one frame (display pixels).
public struct BallCandidate: Codable, Sendable, Hashable {
    public var position: Vec2
    public var radius: Double
    public var score: Double
    /// Size across and along its direction of flight, px: a fast ball is smeared, but only lengthwise.
    /// Nil in scans made before version 3.
    public var width: Double?
    public var length: Double?

    public init(position: Vec2, radius: Double, score: Double, width: Double? = nil, length: Double? = nil) {
        self.position = position
        self.radius = radius
        self.score = score
        self.width = width
        self.length = length
    }
}

/// Finds tennis balls: small optic-yellow spots that stand out from what is around them and were not
/// there a moment before or after. Written from scratch (no OpenCV / ML).
///
/// What moves is only used to know where to look. The spot itself is then cut out by its colour, against
/// the colour around it: that gives its true middle and size, and drops everything on a yellow-green court,
/// at the edge of yellow clothes or in moving shadows, however much it flickers.
public final class BallDetector {
    /// Least yellowness of a ball, and by how much it has to stand out from its surroundings.
    public var minYellow = 30
    public var minContrast = 22
    public var maxCandidates = 8

    /// How long before and after a frame to compare it with, s: a ball in flight has moved on after 1/60 s, one
    /// at the top of a toss needs longer.
    public static let baselines = [1.0 / 60, 0.13]

    public init() {}

    public func detect(prev: FramePlanes, cur: FramePlanes, next: FramePlanes) -> [BallCandidate] {
        detect(cur, against: [(prev, next)])
    }

    /// - Parameter others: pairs of frames before and after this one.
    public func detect(_ cur: FramePlanes, against others: [(before: FramePlanes, after: FramePlanes)]) -> [BallCandidate] {
        let w = cur.width, h = cur.height, count = w * h
        let others = others.filter { $0.before.width == w && $0.before.height == h && $0.after.width == w && $0.after.height == h }
        guard !others.isEmpty, count > 0 else { return [] }

        // Where something yellow has turned up that was not there before and will be gone after.
        var isNew = [UInt8](repeating: 0, count: count)
        let least = UInt8(minYellow), step = UInt8(minContrast * 3 / 4)
        for (before, after) in others {
            cur.yellow.withUnsafeBufferPointer { y in
                before.yellow.withUnsafeBufferPointer { p in
                    after.yellow.withUnsafeBufferPointer { n in
                        isNew.withUnsafeMutableBufferPointer { out in
                            for k in 0..<count {
                                let here = y[k], other = max(p[k], n[k])
                                out[k] |= (here >= least && here > other && here &- other >= step) ? 1 : 0
                            }
                        }
                    }
                }
            }
        }

        let maxArea = max(40, Int(0.0016 * Double(count)))
        // Videos store colour with half the resolution. In one that is hardly larger than what is looked at here, the yellow
        // of a ball therefore runs further beyond its edge.
        let rim = min(3, max(1, Int((2 / max(0.1, cur.scale)).rounded(.up)))), shell = Self.shell(rim + 1)
        var visited = [Bool](repeating: false, count: count), inside = visited
        var out: [BallCandidate] = []
        var region: [Int] = [], stack: [Int] = [], ring: [Int] = []
        cur.yellow.withUnsafeBufferPointer { y in
            for seed in 0..<count where isNew[seed] == 1 && !visited[seed] {
                // Up to the yellowest point nearby.
                var top = seed
                for _ in 0..<16 {
                    let x = top % w, row = top / w
                    var best = top
                    for ny in max(0, row - 1)...min(h - 1, row + 1) {
                        for nx in max(0, x - 1)...min(w - 1, x + 1) where y[ny * w + nx] > y[best] { best = ny * w + nx }
                    }
                    if best == top { break }
                    top = best
                }
                defer { visited[seed] = true }
                guard !visited[top] else { continue }

                // How yellow is it around there? (Not the average: a streak may cross the ring.)
                let x0 = top % w, y0 = top / w, reach = 12
                ring.removeAll(keepingCapacity: true)
                for d in stride(from: -reach, through: reach, by: 2) {
                    for (dx, dy) in [(d, -reach), (d, reach), (-reach, d), (reach, d)] {
                        let nx = x0 + dx, ny = y0 + dy
                        if nx >= 0, ny >= 0, nx < w, ny < h { ring.append(Int(y[ny * w + nx])) }
                    }
                }
                ring.sort()
                let around = ring.isEmpty ? 0 : ring[min(ring.count - 1, ring.count * 7 / 10)]
                let peak = Int(y[top])
                guard peak - around >= minContrast else { visited[top] = true; continue }

                // Everything connected to it that is nearer to its colour than to that of the surroundings.
                let threshold = around + (peak - around) / 2
                region.removeAll(keepingCapacity: true)
                stack.removeAll(keepingCapacity: true)
                stack.append(top); visited[top] = true
                var tooLarge = false
                while let k = stack.popLast() {
                    region.append(k)
                    if region.count > maxArea { tooLarge = true; break }
                    let x = k % w, row = k / w
                    for ny in max(0, row - 1)...min(h - 1, row + 1) {
                        for nx in max(0, x - 1)...min(w - 1, x + 1) {
                            let q = ny * w + nx
                            if Int(y[q]) >= threshold, !visited[q] { visited[q] = true; stack.append(q) }
                        }
                    }
                }
                guard !tooLarge, region.count >= 2 else { continue }

                // Middle and shape, every pixel counting as much as it stands out.
                var sw = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, syy = 0.0, sxy = 0.0, sum = 0.0
                for k in region {
                    let weight = Double(Int(y[k]) - around), dx = Double(k % w - x0), dy = Double(k / w - y0)
                    sw += weight; sx += weight * dx; sy += weight * dy
                    sxx += weight * dx * dx; syy += weight * dy * dy; sxy += weight * dx * dy
                    sum += Double(y[k])
                }
                let mx = sx / sw, my = sy / sw
                let vxx = sxx / sw - mx * mx + 1.0 / 12, vyy = syy / sw - my * my + 1.0 / 12, vxy = sxy / sw - mx * my
                let middle = (vxx + vyy) / 2, spread = (((vxx - vyy) / 2) * ((vxx - vyy) / 2) + vxy * vxy).squareRoot()
                // For an evenly filled ellipse the axes are four standard deviations long.
                let length = 4 * (middle + spread).squareRoot(), width = 4 * max(1.0 / 12, middle - spread).squareRoot()
                let elongation = length / width, fill = Double(region.count) / (.pi / 4 * length * width)
                guard elongation <= 14, fill >= 0.45, width <= 0.02 * Double(w) else { continue }

                // A little further out it has to be over: a fold in yellow shorts goes on, a ball does not.
                for k in region { inside[k] = true }
                ring.removeAll(keepingCapacity: true)
                for k in region {
                    let x = k % w, row = k / w
                    for (dx, dy) in shell {
                        let nx = x + dx, ny = row + dy
                        guard nx >= 0, ny >= 0, nx < w, ny < h, !inside[ny * w + nx] else { continue }
                        // Only those that are this far from the whole region.
                        var touches = false
                        search: for ay in max(0, ny - rim)...min(h - 1, ny + rim) { for ax in max(0, nx - rim)...min(w - 1, nx + rim) where inside[ay * w + ax] { touches = true; break search } }
                        if !touches { ring.append(Int(y[ny * w + nx])) }
                    }
                }
                for k in region { inside[k] = false }
                ring.sort()
                let mean = sum / Double(region.count), outside = ring.isEmpty ? Double(around) : Double(ring[ring.count * 3 / 4])
                guard mean - outside >= Double(minContrast), mean - outside >= 0.5 * mean else { continue }

                let score = ((mean - outside) / 255) * min(1, fill) / (1 + 0.08 * (elongation - 1))
                out.append(BallCandidate(position: Vec2(Double(x0) + mx + 0.5, Double(y0) + my + 0.5) * cur.scale,
                                         radius: (Double(region.count) / .pi).squareRoot() * cur.scale, score: score,
                                         width: width * cur.scale, length: length * cur.scale))
            }
        }
        // The best ones, but not all from the same place: a ball far away must not be crowded out by whatever
        // flickers on the player.
        out.sort { $0.score > $1.score }
        var kept: [BallCandidate] = []
        for c in out where kept.count < maxCandidates && kept.filter({ $0.position.distance(to: c.position) < 0.06 * Double(w) * cur.scale }).count < 3 { kept.append(c) }
        return kept
    }

    /// The square this many pixels around a pixel.
    private static func shell(_ r: Int) -> [(Int, Int)] { (-r...r).flatMap { x in (-r...r).map { y in (x, y) } }.filter { max(abs($0.0), abs($0.1)) == r } }
}

/// Runs the detector over a video as its frames come in. A frame can only be searched once those after it are there.
struct BallFinder {
    private let detector = BallDetector()
    /// How many frames before and after to compare with, shortest first.
    private let reaches: [Int]
    /// The latest frames, oldest first, and where the last of them is in the video.
    private var recent: [(frame: Int, planes: FramePlanes)] = []
    private var found: [Int: [BallCandidate]] = [:]
    private var faint: [Int: [BallCandidate]] = [:]
    private var net: NetSearch? = nil
    private let court: CourtCamera?
    private let tracker: CameraTracker?

    /// - Parameters:
    ///   - court: the camera, if the court has been found: then the ball is looked for behind the net, too.
    ///   - tracker: how the camera moves, if it does. It has to know a frame before it is handed in here.
    init(frameRate: Double, court: CourtCamera? = nil, tracker: CameraTracker? = nil) {
        reaches = Array(Set(BallDetector.baselines.map { max(1, Int(($0 * frameRate).rounded())) })).sorted()
        self.court = court
        self.tracker = tracker
    }

    mutating func add(_ planes: FramePlanes, frame: Int) {
        if net == nil, recent.isEmpty, let court { net = NetSearch(camera: court, width: planes.width, height: planes.height) }
        recent.append((frame, planes))
        let longest = reaches.last ?? 1
        if recent.count > 2 * longest + 1 { recent.removeFirst(recent.count - 2 * longest - 1) }
        if recent.count > longest { search(recent.count - 1 - longest) }
    }

    /// The candidates for every frame.
    mutating func finish(frameCount: Int) -> [[BallCandidate]] {
        for i in recent.indices where found[recent[i].frame] == nil { search(i) }
        return (0..<frameCount).map { found[$0] ?? [] }
    }

    /// After `finish`: faint spots behind the net for every frame. Nil if nobody knows where the net is.
    func behindNet(frameCount: Int) -> [[BallCandidate]]? { net == nil ? nil : (0..<frameCount).map { faint[$0] ?? [] } }

    private mutating func search(_ i: Int) {
        let now = recent[i]
        func seen(_ other: (frame: Int, planes: FramePlanes)) -> FramePlanes {
            guard let tracker else { return other.planes }
            return now.planes.yellow(of: other.planes, by: tracker.map(from: now.frame, to: other.frame), atLeast: detector.minYellow)
        }
        let pairs = reaches.filter { i - $0 >= 0 && i + $0 < recent.count }.map { (before: seen(recent[i - $0]), after: seen(recent[i + $0])) }
        guard !pairs.isEmpty else { return }
        let clear = detector.detect(recent[i].planes, against: pairs)
        found[recent[i].frame] = clear
        if let net {
            let spots = net.find(recent[i].planes, before: pairs[0].before, after: pairs[0].after)
            faint[recent[i].frame] = spots.filter { s in !clear.contains { $0.position.distance(to: s.position) < 4 * recent[i].planes.scale } }
        }
    }
}
