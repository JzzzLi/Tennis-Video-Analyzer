import Foundation

/// Looks for the ball behind the net, where most shots come down when the camera stands behind the player. The mesh breaks
/// the ball up into a weak blur that the strict search passes over. But the net covers only a small part of the picture:
/// a few false finds do no harm there, as long as nobody takes them for a ball without knowing where it must be.
struct NetSearch: Sendable {
    private let columns: Range<Int>
    private let rows: Range<Int>
    /// For every row the columns that belong to the net.
    private let spans: [Range<Int>]
    private static let most = 6

    /// Nil if the net covers hardly anything of the picture.
    init?(camera: CourtCamera, width: Int, height: Int) {
        let camera = camera.scaled(to: Double(width)), post = CourtModel.doublesHalfWidth + 0.914, z = CourtModel.netY
        let corners = [Vec3(-post, 1.07, z), Vec3(0, 0.914, z), Vec3(post, 1.07, z), Vec3(post, 0, z), Vec3(-post, 0, z)].compactMap { camera.project($0) }
        guard corners.count == 5, let top = corners.map(\.y).min(), let bottom = corners.map(\.y).max() else { return nil }
        let first = max(3, Int(top) - 1), last = min(height - 4, Int(bottom) + 2)
        guard first < last else { return nil }
        rows = first..<last
        spans = rows.map { row in
            let y = Double(row) + 0.5
            var crossings: [Double] = []
            for i in corners.indices {
                let a = corners[i], b = corners[(i + 1) % corners.count]
                if (a.y <= y) != (b.y <= y) { crossings.append(a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x)) }
            }
            guard let l = crossings.min(), let r = crossings.max(), r > 3, l < Double(width - 3) else { return 0..<0 }
            let from = Int(max(3, l)), to = Int(min(Double(width - 3), r))
            return from < to ? from..<to : 0..<0
        }
        let filled = spans.filter { !$0.isEmpty }
        guard filled.map(\.count).reduce(0, +) > 400, let l = filled.map(\.lowerBound).min(), let r = filled.map(\.upperBound).max() else { return nil }
        columns = l..<r
    }

    /// Spots that are brighter or yellower than the same place just before and just after.
    func find(_ cur: FramePlanes, before: FramePlanes, after: FramePlanes) -> [BallCandidate] {
        let w = cur.width, across = columns.count, down = rows.count
        guard before.width == w, after.width == w, before.height == cur.height, after.height == cur.height, rows.upperBound < cur.height, columns.upperBound < w else { return [] }
        var out: [BallCandidate] = []
        for (here, earlier, later, least) in [(cur.yellow, before.yellow, after.yellow, Float(5)), (cur.luma, before.luma, after.luma, Float(8))] {
            var gain = [Float](repeating: 0, count: across * down)
            here.withUnsafeBufferPointer { c in earlier.withUnsafeBufferPointer { b in later.withUnsafeBufferPointer { a in
                /// How much a pixel stands out from its past and future.
                @inline(__always) func rise(_ i: Int) -> Float { Float(Int(c[i]) - Int(max(b[i], a[i]))) }
                for r in 0..<down {
                    for x in spans[r] {
                        let i = (rows.lowerBound + r) * w + x
                        let row0 = rise(i - w - 1) + 2 * rise(i - w) + rise(i - w + 1), row1 = rise(i - 1) + 2 * rise(i) + rise(i + 1)
                        let row2 = rise(i + w - 1) + 2 * rise(i + w) + rise(i + w + 1)
                        gain[r * across + x - columns.lowerBound] = (row0 + 2 * row1 + row2) / 16
                    }
                }
            } } }
            var tops: [(x: Int, r: Int, value: Float)] = []
            for r in 2..<max(2, down - 2) {
                for x in 2..<max(2, across - 2) {
                    let v = gain[r * across + x]
                    guard v >= least, tops.count < 200 else { continue }
                    var isTop = true
                    search: for dr in -2...2 { for dx in -2...2 where gain[(r + dr) * across + x + dx] > v || (gain[(r + dr) * across + x + dx] == v && (dr, dx) < (0, 0)) { isTop = false; break search } }
                    if isTop { tops.append((x, r, v)) }
                }
            }
            for t in tops.sorted(by: { $0.value > $1.value }).prefix(Self.most) {
                // Its middle, from the pixels around that stand out at least half as much.
                var sum: Float = 0, sx: Float = 0, sy: Float = 0
                for dr in -2...2 { for dx in -2...2 {
                    let v = max(0, gain[(t.r + dr) * across + t.x + dx] - 0.4 * t.value)
                    sum += v; sx += v * Float(dx); sy += v * Float(dr)
                } }
                let p = Vec2(Double(columns.lowerBound + t.x) + Double(sx / sum) + 0.5, Double(rows.lowerBound + t.r) + Double(sy / sum) + 0.5) * cur.scale
                if let same = out.firstIndex(where: { $0.position.distance(to: p) < 3 * cur.scale }) {
                    out[same].score = max(out[same].score, Double(t.value) / 255)
                } else {
                    out.append(BallCandidate(position: p, radius: 1.5 * cur.scale, score: Double(t.value) / 255))
                }
            }
        }
        return out
    }
}
