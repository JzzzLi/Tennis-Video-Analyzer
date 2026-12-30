import AVFoundation

/// Source times stay in movie seconds, including on recordings saved in slow motion.
public struct PlayCut: Sendable {
    public enum Mode: String, Codable, Sendable, CaseIterable {
        case game = "Game", training = "Training"
    }

    public enum Pacing: String, Codable, Sendable, CaseIterable {
        case tight = "Tight", balanced = "Balanced", relaxed = "Relaxed"

        // Seconds of preparation, follow-through and uninterrupted play between contacts.
        var timing: (before: Double, after: Double, gap: Double) {
            switch self {
            case .tight: return (1.0, 1.3, 4)
            case .balanced: return (1.8, 2.2, 6)
            case .relaxed: return (3, 3, 9)
            }
        }
    }

    public let parts: [ClosedRange<Double>]
    /// An explicitly removed clip breaks the evidence for consecutive serves.
    private(set) var skippedBefore: Set<Int> = []
    public let overlap: Double
    public var duration: Double {
        parts.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) } - Double(max(0, parts.count - 1)) * overlap
    }

    public init(report: AnalysisReport, mode: Mode = .training, pacing: Pacing = .balanced, smooth: Bool = true) {
        self.init(ranges: RallyDetector(report).ranges(mode: mode, pacing: pacing), smooth: smooth)
    }

    /// Allow a point to be omitted after inspecting the original footage.
    public func excluding(_ omitted: Set<Int>) -> PlayCut {
        if omitted.isEmpty { return self }
        let kept = parts.indices.filter { !omitted.contains($0) }
        var cut = PlayCut(ranges: kept.map { parts[$0] }, smooth: overlap > 0)
        for i in kept.indices.dropFirst() where kept[i] != kept[i - 1] + 1 || skippedBefore.contains(kept[i]) {
            cut.skippedBefore.insert(i)
        }
        return cut
    }

    init(ranges: [ClosedRange<Double>], smooth: Bool) {
        parts = ranges
        overlap = smooth && ranges.count > 1 ? ranges.reduce(0.3) { min($0, ($1.upperBound - $1.lowerBound) / 3) } : 0
    }

    public func export(from url: URL, to output: URL, progress: ((Double) -> Void)? = nil) async throws {
        guard !parts.isEmpty else { throw TennisKitError.cannotWrite("No strokes were detected.") }
        guard !FileManager.default.fileExists(atPath: output.path) else { throw TennisKitError.cannotWrite("Choose a new file.") }
        let asset = AVURLAsset(url: url)
        guard let source = try await asset.loadTracks(withMediaType: .video).first else {
            throw TennisKitError.cannotWrite("Missing video track.")
        }
        let sound = try await asset.loadTracks(withMediaType: .audio).first
        let audioRange = try await sound?.load(.timeRange)
        let videoRange = try await source.load(.timeRange)
        let size = try await source.load(.naturalSize)
        let orientation = try await source.load(.preferredTransform)
        let bounds = CGRect(origin: .zero, size: size).applying(orientation)
        let transform = orientation.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
        let rate = Double(try await source.load(.nominalFrameRate))
        let movie = AVMutableComposition()
        func track(_ type: AVMediaType) throws -> AVMutableCompositionTrack {
            guard let result = movie.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw TennisKitError.cannotWrite("Could not create a movie track.") }
            return result
        }
        // Alternate tracks so both pictures and both sounds are available during a dissolve.
        let count = overlap > 0 ? 2 : 1
        let videos = try (0..<count).map { _ in try track(.video) }
        let audios = try (0..<(sound == nil ? 0 : count)).map { _ in try track(.audio) }
        let volumes = audios.map { AVMutableAudioMixInputParameters(track: $0) }
        var instructions: [AVMutableVideoCompositionInstruction] = []
        func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 60000) }
        let fade = time(overlap)
        var cursor = CMTime.zero
        func layer(_ index: Int, at start: CMTime) -> AVMutableVideoCompositionLayerInstruction {
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: videos[index])
            layer.setTransform(transform, at: start)
            return layer
        }
        for (i, part) in parts.enumerated() {
            try Task.checkCancellation()
            let index = i % count
            let range = CMTimeRange(start: time(part.lowerBound), end: time(part.upperBound)).intersection(videoRange)
            guard range.duration > fade + fade else { throw TennisKitError.cannotWrite("The video no longer matches its analysis.") }
            let incoming = i == 0 ? CMTime.zero : fade
            let outgoing = i == parts.count - 1 ? CMTime.zero : fade
            let start = cursor - incoming, end = start + range.duration
            try videos[index].insertTimeRange(range, of: source, at: start)
            if let sound, let audioRange {
                let audio = range.intersection(audioRange)
                if audio.duration > .zero {
                    try audios[index].insertTimeRange(audio, of: sound, at: start + (audio.start - range.start))
                }
                let volume = volumes[index]
                if incoming > .zero {
                    volume.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1, timeRange: CMTimeRange(start: start, duration: incoming))
                } else { volume.setVolume(1, at: start) }
                if outgoing > .zero {
                    volume.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: CMTimeRange(start: end - outgoing, duration: outgoing))
                }
            }
            if incoming > .zero {
                let blend = AVMutableVideoCompositionInstruction()
                blend.timeRange = CMTimeRange(start: start, duration: incoming)
                // Fade only the foreground. The new picture underneath stays opaque.
                let front = layer(1 - index, at: start)
                front.setOpacityRamp(fromStartOpacity: 1, toEndOpacity: 0, timeRange: blend.timeRange)
                blend.layerInstructions = [front, layer(index, at: start)]
                instructions.append(blend)
            }
            let body = AVMutableVideoCompositionInstruction()
            body.timeRange = CMTimeRange(start: cursor, end: end - outgoing)
            body.layerInstructions = [layer(index, at: cursor)]
            instructions.append(body)
            cursor = end
        }
        let picture = AVMutableVideoComposition()
        picture.instructions = instructions
        picture.renderSize = bounds.size
        picture.frameDuration = time(1 / (rate > 0 ? min(60, rate) : 30))
        guard let session = AVAssetExportSession(asset: movie, presetName: AVAssetExportPresetHighestQuality)
        else { throw TennisKitError.cannotWrite("Could not start the export.") }
        session.videoComposition = picture
        if !volumes.isEmpty {
            let mix = AVMutableAudioMix()
            mix.inputParameters = volumes
            session.audioMix = mix
        }
        session.outputFileType = .mov
        session.outputURL = output
        let monitor = Task {
            while !Task.isCancelled {
                progress?(Double(session.progress))
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        defer { monitor.cancel() }
        try Task.checkCancellation()
        // After configuration, the cancellation handler only signals AVFoundation to stop.
        nonisolated(unsafe) let cancellationTarget = session
        await withTaskCancellationHandler(operation: { await session.export() }, onCancel: { cancellationTarget.cancelExport() })
        try Task.checkCancellation()
        guard session.status == .completed else {
            throw TennisKitError.cannotWrite(session.error?.localizedDescription ?? "Video export failed.")
        }
    }
}

extension PlayCut {
    /// During a dissolve take measurements from whichever image is more visible.
    var segments: [(start: Double, end: Double, offset: Double)] {
        var cursor = 0.0
        return parts.enumerated().map { i, part in
            let offset = cursor - part.lowerBound
            cursor += part.upperBound - part.lowerBound - overlap
            return (part.lowerBound + (i == 0 ? 0 : overlap / 2),
                    part.upperBound - (i == parts.count - 1 ? 0 : overlap / 2), offset)
        }
    }

    /// Rally boundaries on the joined movie's clock, including the half-dissolves.
    var breaks: [Double] { segments.dropFirst().map { $0.start + $0.offset } }

    /// Keep the original high-rate measurements even if the playback copy has fewer frames.
    public func analysisInput(scan: ScanResult, settings: AnalysisSettings, video: VideoInfo) throws -> (ScanResult, AnalysisSettings) {
        let spans = segments
        var indices: [Int] = [], times: [Double] = [], index = 0
        var newFrame = [Int](repeating: -1, count: scan.times.count)
        for span in spans {
            while index < scan.times.count, scan.times[index] < span.start { index += 1 }
            while index < scan.times.count, scan.times[index] < span.end {
                let time = scan.times[index] + span.offset
                if time < video.duration {
                    newFrame[index] = times.count
                    indices.append(index)
                    times.append(time)
                }
                index += 1
            }
        }
        guard indices.count >= 5, scan.people.count == scan.times.count else {
            throw TennisKitError.invalidInput("Too few pictures to analyze. Try reading the full video again.")
        }
        var result = scan
        result.video = video
        result.video.recordedAt = scan.video.recordedAt
        result.video.focalLength35mm = scan.video.focalLength35mm
        result.times = times
        result.people = indices.map { scan.people[$0] }
        result.ballCandidates = indices.map { scan.ballCandidates.indices.contains($0) ? scan.ballCandidates[$0] : [] }
        result.faintBalls = scan.faintBalls.map { balls in indices.map { balls.indices.contains($0) ? balls[$0] : [] } }
        result.looks = scan.looks?.compactMap { look in
            guard newFrame.indices.contains(look.frame), newFrame[look.frame] >= 0 else { return nil }
            return BodyLook(frame: newFrame[look.frame], shoulders: look.shoulders, hips: look.hips)
        }
        result.sounds = scan.sounds.map { peaks in
            var i = 0
            return peaks.compactMap { peak in
                while i < spans.count, peak.time >= spans[i].end { i += 1 }
                guard i < spans.count, peak.time >= spans[i].start else { return nil }
                return SoundPeak(time: peak.time + spans[i].offset, strength: peak.strength)
            }
        }
        if let motion = scan.motion {
            let fixed = indices.indices.min { abs(indices[$0] - motion.frame) < abs(indices[$1] - motion.frame) } ?? 0
            let reference = indices[fixed]
            result.motion = CameraMotion(indices.map { motion.map(from: $0, to: reference) }, fixed: fixed)
            result.court = scan.court?.turned(by: motion.fromFixed(reference))
        }
        func mapped(_ t: Double) -> Double? {
            spans.first { t >= $0.start && t < $0.end }.map { t + $0.offset }
        }
        var chosen = settings
        chosen.playBreaks = spans.dropFirst().map { $0.start + $0.offset }
        chosen.strokeTypeOverrides = [:]
        for (ms, type) in settings.strokeTypeOverrides {
            if let time = mapped(Double(ms) / 1000) { chosen.correctType(at: time, to: type) }
        }
        if let hint = settings.playerHint {
            let t = settings.playerHintTime ?? 0
            if let time = mapped(t) { chosen.playerHintTime = time }
            else {
                // A tap in a removed pause must not select a different player on the new first frame.
                let old = scan.times.indices.min { abs(scan.times[$0] - t) < abs(scan.times[$1] - t) } ?? 0
                let f = indices.indices.min { abs(indices[$0] - old) < abs(indices[$1] - old) } ?? 0
                chosen.playerHint = scan.motion?.map(from: old, to: indices[f]).apply(hint) ?? hint
                chosen.playerHintTime = times[f]
            }
        }
        if var court = settings.court {
            let t = court.time ?? 0
            if let time = mapped(t) { court.time = time }
            else {
                if let motion = scan.motion {
                    let old = scan.times.indices.min { abs(scan.times[$0] - t) < abs(scan.times[$1] - t) } ?? 0
                    let h = motion.map(from: old, to: indices[0])
                    court.imagePoints = court.imagePoints.map { h.apply($0) ?? $0 }
                    court.fitted = court.fitted?.turned(by: h)
                }
                court.time = times[0]
            }
            chosen.court = court
        }
        chosen.knownStrokes = settings.knownStrokes?.compactMap { shot in
            guard let t = mapped(shot.time) else { return nil }
            var copy = shot
            copy.time = t
            if let turn = shot.turn {
                if let time = mapped(turn.time) { copy.turn?.time = time } else { copy.turn = nil }
            }
            return copy
        }
        return (result, chosen)
    }
}
