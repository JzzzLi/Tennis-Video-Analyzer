import Foundation

/// An editable list in the clock of the original movie. Dissolves belong to the final
/// cut only, so each edit can recover frames from the full scan, including gaps.
public struct RallyTimeline: Sendable, Codable, Equatable {
    public struct Clip: Sendable, Codable, Equatable {
        public fileprivate(set) var range: ClosedRange<Double>
        public fileprivate(set) var included = true
    }

    public private(set) var clips: [Clip]
    public let duration: Double

    public init(detected: PlayCut, duration: Double) {
        self.duration = duration
        clips = detected.parts.map { Clip(range: $0) }
    }

    public func cut(smooth: Bool) -> PlayCut {
        PlayCut(ranges: clips.map(\.range), smooth: smooth)
            .excluding(Set(clips.indices.filter { !clips[$0].included }))
    }

    public mutating func toggle(_ index: Int) {
        guard clips.indices.contains(index) else { return }
        clips[index].included.toggle()
    }

    /// Include the entire gap, with no internal crossfade or break in the analysis.
    public mutating func mergeWithNext(_ index: Int) {
        guard clips.indices.contains(index), index < clips.count - 1,
              clips[index].included, clips[index + 1].included else { return }
        clips[index].range = clips[index].range.lowerBound...clips[index + 1].range.upperBound
        clips.remove(at: index + 1)
    }

    /// A missing rally can go anywhere, including before the first detection.
    /// Coalesce touching or overlapping intervals so the same frames never play twice.
    public func editing(_ index: Int?, start: Double, end: Double) -> RallyTimeline? {
        guard start.isFinite, end.isFinite, start >= 0, end <= duration, end - start >= 0.25 else { return nil }
        var result = self
        if let index {
            guard clips.indices.contains(index) else { return nil }
            result.clips.remove(at: index)
        }
        var range = start...end
        result.clips.removeAll { clip in
            guard clip.range.overlaps(range) else { return false }
            if clip.included {
                range = min(range.lowerBound, clip.range.lowerBound)...max(range.upperBound, clip.range.upperBound)
            }
            return true
        }
        let position = result.clips.firstIndex { $0.range.lowerBound > range.lowerBound } ?? result.clips.count
        result.clips.insert(Clip(range: range), at: position)
        return result
    }

    /// Start in an unselected part of the video. The editor can still scrub the entire recording.
    public var firstGap: ClosedRange<Double>? {
        var cursor = 0.0
        for clip in clips where clip.included {
            if clip.range.lowerBound - cursor >= 0.25 { return cursor...clip.range.lowerBound }
            cursor = clip.range.upperBound
        }
        return duration - cursor >= 0.25 ? cursor...duration : nil
    }

    /// Accept plain seconds, m:ss or h:mm:ss, including fractional seconds.
    public static func seconds(_ input: String) -> Double? {
        let pieces = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".").components(separatedBy: ":")
        guard pieces.count <= 3 else { return nil }
        var total = 0.0
        for (i, part) in pieces.enumerated() {
            let last = i == pieces.count - 1
            guard part.allSatisfy({ $0.isNumber || (last && $0 == ".") }),
                  let value = Double(part), value.isFinite, i == 0 || value < 60 else { return nil }
            total = total * 60 + value
        }
        return total.isFinite ? total : nil
    }

    public static func timestamp(_ seconds: Double) -> String {
        let ms = Int((seconds * 1000).rounded())
        return String(format: "%d:%02d.%03d", ms / 60000, ms / 1000 % 60, ms % 1000)
    }
}
