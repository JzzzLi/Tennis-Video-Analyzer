import AVFoundation
import CoreGraphics
import Foundation

/// A film cut from analysed videos: parts at normal speed, in slow motion, or standing still, each with a caption. It is put
/// together while it is shown, so nothing has to be written to disk, and the analysis can be drawn over it like over any video.
public struct Film: Sendable {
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

        public var isStill: Bool { to <= from }
        public var end: Double { start + length }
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
                             moment: KeyMoment.Kind? = nil, title: String? = nil, text: String? = nil) {
        guard length > 0.02, to >= from, to == from || to - from > 0.02 else { return }
        parts.append(Part(id: parts.count, clip: clip, from: from, to: to, start: duration, length: length, chapter: max(0, chapters.count - 1),
                          crop: crop, stroke: stroke, moment: moment, title: title, text: text))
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
            // Stop on a picture that exists, not between two.
            let time = report.timeline.min { abs($0.t - moment.time) < abs($1.t - moment.time) }?.t ?? moment.time
            guard time > at - 1e-6, time < last else { continue }
            add(clip: clip, from: at, to: time, length: (time - at) / slow, crop: crop, stroke: stroke.id, title: stroke.type.displayName)
            let text = Self.caption(stroke, moment.kind, height: report.heightMeters, speed: speed)
            add(clip: clip, from: time, to: time, length: (2.4 + 0.016 * Double(text.count)).clamped(to: 2.4...5), crop: crop, stroke: stroke.id, moment: moment.kind,
                title: stroke.type == .serve && moment.kind == .trophy ? "Trophy position" : moment.title, text: text)
            at = time
        }
        add(clip: clip, from: at, to: last, length: (last - at) / slow, crop: crop, stroke: stroke.id, title: stroke.type.displayName)
    }

    /// What can be seen at a key moment: how it should look, and the two most important measurements.
    static func caption(_ stroke: StrokeResult, _ kind: KeyMoment.Kind, height: Double, speed: SpeedUnit) -> String {
        var measured: [(weight: Double, text: String)] = []
        for m in stroke.metrics where m.reliability >= 0.5 && m.key.unit != .boolean && m.key.moment(in: stroke.type) == kind {
            guard let score = m.score, score >= 50, let rubric = QualityScorer.rubric(m.key, for: stroke.type) else { continue }
            measured.append((rubric.weight * m.reliability, "\(m.name) \(m.text(height: height, speed: speed))"))
        }
        measured.sort { $0.weight > $1.weight }
        var facts = measured.prefix(2).map(\.text)
        if kind == .contact, let ball = stroke.ballSpeedText(speed) { facts.append("Ball \(ball)") }
        return ([Coaching.cue(for: kind, type: stroke.type)] + (facts.isEmpty ? [] : [facts.joined(separator: " · ")])).joined(separator: "\n")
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
