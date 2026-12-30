import Foundation
import CoreGraphics

/// Finds the part of the picture worth looking at: the player, with room for the raised racket. Filmed from the
/// fence, a player fills only a small part of the picture; stills and clips show that part.
extension AnalysisReport {

    /// The timeline between two moments.
    public func frames(from: Double, to: Double) -> ArraySlice<TimelineFrame> {
        func first(_ inside: (Double) -> Bool) -> Int {
            var lo = 0, hi = timeline.count
            while lo < hi { let mid = (lo + hi) / 2; if inside(timeline[mid].t) { hi = mid } else { lo = mid + 1 } }
            return lo
        }
        let a = first { $0 >= from }, b = first { $0 > to }
        return timeline[a..<max(a, b)]
    }

    /// The player's standing height in the picture around a stroke, px.
    public func playerHeight(around stroke: StrokeResult) -> Double? {
        let near = frames(from: stroke.startTime - 0.5, to: stroke.endTime + 0.2)
        return Stats.median(BodyScale.estimate(near.map(\.skeleton), sampleRate: max(10, analyzedFrameRate)))
    }

    /// The player at one moment of a stroke. All moments of a stroke get the same size, so they can be compared.
    /// - Parameter aspect: width divided by height.
    public func closeUp(of stroke: StrokeResult, at time: Double, aspect: Double) -> CGRect? {
        guard let height = playerHeight(around: stroke), height > 8,
              let skeleton = nearestSkeleton(to: time, within: 0.2), let body = skeleton.boundingBox else { return nil }
        let overhead = stroke.type.isOverhead
        let tall = height * (overhead ? 1.78 : 1.42)
        // The feet stay near the lower edge, whatever the arms do.
        let feet = Side.allCases.compactMap { skeleton[.ankle($0)]?.y }.max() ?? Double(body.maxY)
        let middle = skeleton.rootPoint?.x ?? Double(body.midX)
        let center = 0.6 * middle + 0.4 * Double(body.midX)
        return Self.fit(CGRect(x: center - 0.5 * tall * aspect, y: feet + 0.13 * height - tall, width: tall * aspect, height: tall), into: video.displaySize)
    }

    /// The player at the moment something was measured, with room for everything that is marked: a tossed ball is far above the head.
    public func closeUp(of stroke: StrokeResult, showing mark: BodyHighlight, aspect: Double) -> CGRect? {
        guard let usual = closeUp(of: stroke, at: mark.time, aspect: aspect) else { return nil }
        let room = 0.05 * usual.height, all = mark.bounds.insetBy(dx: -room, dy: -room)
        guard !usual.contains(all) else { return usual }
        let both = usual.union(all), w = max(both.width, both.height * aspect), h = w / aspect
        return Self.fit(CGRect(x: both.midX - w / 2, y: both.maxY - h, width: w, height: h), into: video.displaySize)
    }

    /// A part of the picture that shows the player through the whole stroke, for clips. Nil if that is most of the
    /// picture anyway.
    public func closeUp(of stroke: StrokeResult, aspect: Double) -> CGRect? {
        guard let height = playerHeight(around: stroke), height > 8 else { return nil }
        var box = CGRect.null
        for f in frames(from: stroke.startTime - 0.3, to: stroke.endTime + 0.3) {
            if let b = f.skeleton?.boundingBox { box = box.union(b) }
        }
        guard !box.isNull else { return nil }
        // Room for the racket and for the ball in the air.
        box = box.insetBy(dx: -0.35 * height, dy: 0)
        box = CGRect(x: box.minX, y: box.minY - (stroke.type.isOverhead ? 0.75 : 0.35) * height, width: box.width, height: box.height + (stroke.type.isOverhead ? 0.90 : 0.50) * height)
        let w = max(Double(box.width), Double(box.height) * aspect), h = w / aspect
        let size = video.displaySize
        guard w < 0.85 * Double(size.width) || h < 0.85 * Double(size.height) else { return nil }
        return Self.fit(CGRect(x: Double(box.midX) - 0.5 * w, y: Double(box.maxY) - h, width: w, height: h), into: size)
    }

    /// The same for two strokes that are looked at side by side: both players get the same size where the videos
    /// allow it.
    /// - Parameter key: a measurement that is marked in both, which has to be in the picture as a whole.
    public static func closeUps(_ a: (report: AnalysisReport, stroke: StrokeResult), _ b: (report: AnalysisReport, stroke: StrokeResult),
                                showing key: MetricKey? = nil, aspect: Double) -> (a: CGRect, b: CGRect) {
        func part(_ x: (report: AnalysisReport, stroke: StrokeResult)) -> (box: CGRect, size: CGSize, body: Double?) {
            let size = x.report.video.displaySize
            let whole = fit(CGRect(x: 0, y: 0, width: 4 * size.height * aspect, height: 4 * size.height), into: size)
            var box = x.report.closeUp(of: x.stroke, aspect: aspect) ?? whole
            if let mark = key.flatMap({ x.report.highlight($0, of: x.stroke) }) {
                let room = 0.03 * box.height, all = mark.bounds.insetBy(dx: -room, dy: -room)
                if !box.contains(all) {
                    let both = box.union(all), w = max(both.width, both.height * aspect)
                    box = fit(CGRect(x: both.midX - w / 2, y: both.maxY - w / aspect, width: w, height: w / aspect), into: size)
                }
            }
            return (box, size, x.report.playerHeight(around: x.stroke))
        }
        let p = part(a), q = part(b)
        guard let m = p.body, let n = q.body, m > 8, n > 8 else { return (p.box, q.box) }
        // Heights of the parts in body heights: the larger one for both.
        let tall = max(Double(p.box.height) / m, Double(q.box.height) / n)
        func resized(_ x: (box: CGRect, size: CGSize, body: Double?), _ body: Double) -> CGRect {
            let h = tall * body
            return fit(CGRect(x: Double(x.box.midX) - 0.5 * h * aspect, y: Double(x.box.maxY) - h, width: h * aspect, height: h), into: x.size)
        }
        return (resized(p, m), resized(q, n))
    }

    /// The parts of the video in which something happens: every stroke with a little before and after it, joined
    /// where they touch.
    public func strokeParts(_ strokes: [StrokeResult], before: Double, after: Double) -> [ClosedRange<Double>] {
        var parts: [ClosedRange<Double>] = []
        for s in strokes.sorted(by: { $0.startTime < $1.startTime }) {
            let from = max(0, s.startTime - before), to = min(video.duration, max(from, s.endTime + after))
            if let last = parts.last, from <= last.upperBound { parts[parts.count - 1] = last.lowerBound...max(last.upperBound, to) } else { parts.append(from...to) }
        }
        return parts
    }

    /// Shrinks and shifts a rectangle until it lies inside the picture, keeping its shape.
    static func fit(_ r: CGRect, into size: CGSize) -> CGRect {
        let k = min(1, size.width / max(1, r.width), size.height / max(1, r.height))
        let w = r.width * k, h = r.height * k
        let x = min(max(0, r.midX - w / 2), size.width - w)
        let y = min(max(0, k < 1 ? r.midY - h / 2 : r.minY), size.height - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// The closest moment in which the player was seen.
    public func nearestSkeleton(to time: Double, within: Double) -> Skeleton? {
        frames(from: time - within, to: time + within).filter { $0.skeleton != nil }.min { abs($0.t - time) < abs($1.t - time) }?.skeleton
    }

    /// The hitting hand's way through a stroke up to a moment: positions and how fast it was there (0–1, compared
    /// with its fastest).
    public func swingPath(of stroke: StrokeResult, until time: Double) -> [(point: Vec2, speed: Double)] {
        let wrist = Joint.wrist(handedness)
        // The swing, not the walk to the ball: from the racket's furthest point back.
        let from = (stroke.moment(.trophy) ?? stroke.moment(.racketBack))?.time ?? stroke.backswingEndTime
        let part = frames(from: from - 0.05, to: min(time, stroke.endTime)), now = timelineIndex(at: time) ?? 0
        var path: [(t: Double, p: Vec2)] = []
        for i in part.indices { if let p = part[i].skeleton?[wrist].flatMap({ carried($0, from: i, to: now) }) { path.append((part[i].t, p)) } }
        guard path.count >= 2 else { return [] }
        let speeds = path.indices.map { i -> Double in
            let a = path[max(0, i - 1)], b = path[min(path.count - 1, i + 1)]
            return b.t > a.t ? a.p.distance(to: b.p) / (b.t - a.t) : 0
        }
        let top = max(1, speeds.max() ?? 1)
        return zip(path, speeds).map { ($0.p, $1 / top) }
    }
}
