import AVFoundation
import CoreGraphics
import Foundation

/// A film cut from analysed videos: parts at normal speed, in slow motion, or standing still, each with a caption. It is put
/// together while it is shown, so nothing has to be written to disk, and the analysis can be drawn over it like over any video.
public struct Film: Sendable {
    /// Something that was measured, said at a stop.
    public struct Fact: Sendable, Hashable {
        public var text: String
        /// What can be marked on the body in the picture that is shown there; nil = nothing.
        public var mark: MetricKey?
        public init(_ text: String, mark: MetricKey? = nil) { self.text = text; self.mark = mark }
    }
    public struct Part: Sendable, Identifiable, Hashable {
        public var id: Int
        /// Which of the videos, and what of it: video time, s. A still picture ends where it begins.
        public var clip: Int
        public var from: Double
        public var to: Double
        /// When it begins in the film and how long it takes there, s.
        public var start: Double
        public var length: Double
        public var chapter: Int
        /// The part of the picture that is shown, in display pixels; nil = all of it.
        public var crop: CGRect?
        public var stroke: Int?
        public var moment: KeyMoment.Kind?
        public var title: String?
        public var text: String?
        public var facts: [Fact] = []
        /// Where the player stands in what is shown, 0 = at its left edge, 1 = at its right one: words belong on the other side.
        public var place: Double?

        public var isStill: Bool { to <= from }
        public var end: Double { start + length }
        /// What is marked on the body at a moment of the film: everything there is to be seen in this picture, one after the other.
        public func mark(at t: Double) -> MetricKey? {
            let all = facts.compactMap(\.mark)
            return all.isEmpty ? nil : all[Int((t - start) / max(1e-9, length) * Double(all.count)).clamped(to: 0...(all.count - 1))]
        }
        /// The moment of the video that is shown at a moment of the film.
        public func videoTime(at t: Double) -> Double { from + (to - from) * ((t - start) / max(1e-9, length)).clamped(to: 0...1) }
    }
    public struct Chapter: Sendable, Identifiable, Hashable {
        public var id: Int
        public var title: String
        public var type: StrokeType?
        public var start: Double
    }

    public private(set) var parts: [Part] = []
    public private(set) var chapters: [Chapter] = []
    public var duration: Double { parts.last?.end ?? 0 }

    public init() {}

    public func part(at t: Double) -> Part? { parts.last { $0.start <= t + 1e-9 } ?? parts.first }
    public func chapter(at t: Double) -> Chapter? { chapters.last { $0.start <= t + 1e-9 } }

    public mutating func begin(chapter title: String, type: StrokeType? = nil) {
        chapters.append(Chapter(id: chapters.count, title: title, type: type, start: duration))
    }

    /// Adds a part of a video. Parts of no length are left out; for a still picture `from` and `to` are the same.
    public mutating func add(clip: Int, from: Double, to: Double, length: Double, crop: CGRect? = nil, stroke: Int? = nil,
                             moment: KeyMoment.Kind? = nil, title: String? = nil, text: String? = nil, facts: [Fact] = [], place: Double? = nil) {
        guard length > 0.02, to >= from, to == from || to - from > 0.02 else { return }
        parts.append(Part(id: parts.count, clip: clip, from: from, to: to, start: duration, length: length, chapter: max(0, chapters.count - 1),
                          crop: crop, stroke: stroke, moment: moment, title: title, text: text, facts: facts, place: place))
    }

    // MARK: A lesson

    /// First the videos as they are, then the clearest strokes of every kind in slow motion, stopping at their key moments to
    /// say what they look like and what was measured.
    /// - Parameters:
    ///   - limit: how many strokes of a kind are shown.
    ///   - rate: how slow, 1 = normal speed.
    public static func lesson(_ clips: [AnalysisReport], strokesOfAKind limit: Int = 4, rate: Double = 0.25, speed: SpeedUnit = .kmh) -> Film {
        var film = Film()
        let shown = clips.indices.filter { !clips[$0].strokes.isEmpty }
        if !shown.isEmpty { film.begin(chapter: "At full speed") }
        for i in shown {
            let r = clips[i], from = max(0, (r.strokes.map(\.startTime).min() ?? 0) - 1.2), to = min(r.video.duration, (r.strokes.map(\.endTime).max() ?? 0) + 1)
            film.add(clip: i, from: from, to: to, length: (to - from) / max(1, r.settings.slowMotionFactor))
        }
        for type in [StrokeType.serve, .forehand, .backhand, .forehandVolley, .backhandVolley, .overhead] {
            var all: [(clip: Int, stroke: StrokeResult, clarity: Double)] = []
            for i in shown {
                for s in clips[i].strokes where s.type == type { all.append((i, s, ModelComparison.clarity(of: s, in: clips[i]))) }
            }
            guard !all.isEmpty else { continue }
            film.begin(chapter: type.displayName, type: type)
            all.sort { $0.clarity > $1.clarity }
            for x in all.prefix(limit) { film.add(x.stroke, of: clips[x.clip], clip: x.clip, rate: rate, speed: speed) }
        }
        return film
    }

    /// One stroke in slow motion, standing still at each of its key moments.
    public mutating func add(_ stroke: StrokeResult, of report: AnalysisReport, clip: Int, rate: Double, speed: SpeedUnit) {
        let size = report.video.displaySize, slow = rate * max(1, report.settings.slowMotionFactor)
        let crop = report.closeUp(of: stroke, aspect: Double(size.width / max(1, size.height)))
        let first = max(0, stroke.startTime - 0.25), last = min(report.video.duration - 0.05, stroke.endTime + 0.35)
        var at = first
        for moment in stroke.keyMoments.sorted(by: { $0.time < $1.time }) where moment.kind != .start {
            let time = Self.picture(of: moment, stroke, in: report)
            guard time > at - 1e-6, time < last else { continue }
            add(clip: clip, from: at, to: time, length: (time - at) / slow, crop: crop, stroke: stroke.id, title: stroke.type.displayName)
            let text = Coaching.cue(for: moment.kind, type: stroke.type), facts = Self.facts(stroke, moment.kind, of: report, at: time, speed: speed)
            let letters = facts.reduce(text.count) { $0 + $1.text.count }, marks = facts.filter { $0.mark != nil }.count
            let shown = crop ?? CGRect(origin: .zero, size: size), body = report.timelineIndex(at: time).flatMap { report.timeline[$0].skeleton?.rootPoint }
            add(clip: clip, from: time, to: time, length: max((2.4 + 0.016 * Double(letters)).clamped(to: 2.4...5), 1.8 * Double(marks)), crop: crop, stroke: stroke.id, moment: moment.kind,
                title: stroke.type == .serve && moment.kind == .trophy ? "Trophy position" : moment.title, text: text, facts: facts,
                place: body.map { ($0.x - shown.minX) / max(1, shown.width) })
            at = time
        }
        add(clip: clip, from: at, to: last, length: (last - at) / slow, crop: crop, stroke: stroke.id, title: stroke.type.displayName)
    }

    /// Which picture to stop at (one that exists, not between two): the key moment itself, or one right next to it in which
    /// more of what was measured can be marked on the body. The hit is the hit.
    private static func picture(of moment: KeyMoment, _ stroke: StrokeResult, in report: AnalysisReport) -> Double {
        let near = 0.09 * max(1, report.settings.slowMotionFactor)
        guard let exact = report.timelineIndex(at: moment.time) else { return moment.time }
        guard moment.kind != .contact else { return report.timeline[exact].t }
        func worth(_ t: Double) -> Double {
            Double(facts(stroke, moment.kind, of: report, at: t, speed: .kmh).filter { $0.mark != nil }.count) - 0.6 * abs(t - moment.time) / near
        }
        let all = report.timeline.lazy.map(\.t).filter { abs($0 - moment.time) <= near }.map { (time: $0, worth: worth($0)) }
        return all.max { $0.worth < $1.worth }?.time ?? report.timeline[exact].t
    }

    /// The two most important things that were measured at a key moment, preferably what can be seen in the picture, and the
    /// speed of the ball.
    static func facts(_ stroke: StrokeResult, _ kind: KeyMoment.Kind, of report: AnalysisReport, at time: Double, speed: SpeedUnit) -> [Fact] {
        var measured: [(weight: Double, fact: Fact)] = []
        for m in stroke.metrics where m.reliability >= 0.5 && m.key.unit != .boolean && m.key.moment(in: stroke.type) == kind {
            guard let score = m.score, score >= 50, let rubric = QualityScorer.rubric(m.key, for: stroke.type) else { continue }
            let canBeSeen = report.highlight(m.key, of: stroke, at: time) != nil
            measured.append((rubric.weight * m.reliability * (canBeSeen ? 1.5 : 1), Fact("\(m.name) \(m.text(height: report.heightMeters, speed: speed))", mark: canBeSeen ? m.key : nil)))
        }
        measured.sort { $0.weight > $1.weight }
        return measured.prefix(2).map(\.fact) + (kind == .contact ? stroke.ballSpeedText(speed).map { [Fact("Ball \($0)")] } ?? [] : [])
    }

    // MARK: Showing it

    /// The film as something a player can play. There is no sound: most of it runs slower than it was filmed.
    /// - Parameter videos: the files, in the order in which the parts refer to them. They have to have the same size.
    public func composition(of videos: [URL]) async throws -> AVMutableComposition {
        let out = AVMutableComposition()
        guard let track = out.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.fileReadCorruptFile) }
        var sources: [(asset: AVURLAsset, track: AVAssetTrack, frame: Double, range: CMTimeRange)] = []
        for url in videos {
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
            let rate = try await video.load(.nominalFrameRate), range = try await video.load(.timeRange)
            sources.append((asset, video, 1 / Double(max(1, rate)), range))
        }
        if let first = sources.first { track.preferredTransform = try await first.track.load(.preferredTransform) }
        var at = CMTime.zero
        for p in parts {
            let s = sources[p.clip], from = CMTime(seconds: p.from + 0.0004, preferredTimescale: 60_000)
            // A still picture is a little less than one frame, stretched.
            let wanted = CMTimeRange(start: from, duration: CMTime(seconds: p.isStill ? 0.6 * s.frame : p.to - p.from, preferredTimescale: 60_000))
            let range = wanted.intersection(s.range)
            guard range.duration.seconds > 0.001 else { continue }
            try track.insertTimeRange(range, of: s.track, at: at)
            let length = CMTime(seconds: p.end, preferredTimescale: 60_000) - at
            track.scaleTimeRange(CMTimeRange(start: at, duration: range.duration), toDuration: length)
            at = at + length
        }
        return out
    }
}
