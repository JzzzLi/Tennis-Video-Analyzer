import AVFoundation

/// A sudden, bright sound in a video: perhaps a racket hitting a ball.
public struct SoundPeak: Codable, Sendable, Hashable {
    /// When it is heard, in the video's time.
    public var time: Double
    /// How far it stands out from what was heard just before (the natural logarithm of how many times as loud it is).
    public var strength: Double

    public init(time: Double, strength: Double) { self.time = time; self.strength = strength }
}

/// Listens for the hits. A racket hitting a ball is a short crack that the microphone catches to within a few milliseconds,
/// even where the swing itself is over in three or four blurred pictures.
public enum HitSound {
    /// The cracks lie mostly between these frequencies; voices, wind and traffic below them.
    private static let band = (low: 1500.0, high: 9000.0)
    /// How finely loudness is followed, s.
    private static let hop = 0.002
    /// Anything that stands out less than this is not worth keeping.
    private static let least = 1.0

    /// The sudden sounds of a video in order of time; nil if it has no sound.
    public static func peaks(in url: URL) async -> [SoundPeak]? {
        let asset = AVURLAsset(url: url), rate = 48_000.0
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first, let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: 1, AVSampleRateKey: rate,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        var listener = Listener(rate: rate), values: [Float] = []
        while let sample = autoreleasepool(invoking: { output.copyNextSampleBuffer() }) {
            if Task.isCancelled { reader.cancelReading(); return nil }
            let count = CMSampleBufferGetNumSamples(sample), start = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard count > 0, start.isFinite, let block = CMSampleBufferGetDataBuffer(sample), CMBlockBufferGetDataLength(block) >= count * 4 else { continue }
            if values.count < count { values = [Float](repeating: 0, count: count) }
            guard values.withUnsafeMutableBytes({ CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * 4, destination: $0.baseAddress!) }) == noErr else { continue }
            listener.hear(values[..<count], from: start)
        }
        // A file that breaks off somewhere has still been heard up to there.
        return listener.peaks()
    }

    /// The same for sound that is already there (`rate` = samples per second).
    static func peaks(in samples: [Float], rate: Double) -> [SoundPeak] {
        var listener = Listener(rate: rate)
        listener.hear(samples[...], from: 0)
        return listener.peaks()
    }

    // MARK: Which sound belongs to a stroke

    /// How long after a picture of it a hit is heard, s: the way through the air, and what cameras let sound lag behind. (That is
    /// between nothing and 0.045 s in the recordings looked at. Hits by a ball that is seen tell it exactly.)
    static func delay(distance: Double) -> Double { 0.02 + (distance.isFinite ? distance.clamped(to: 0...60) : 8) / 343 }

    /// When the ball was hit, going by what was heard around the moment the swing suggests; nil if nothing stands out there.
    /// - Parameters:
    ///   - guess: when the swing seems to have met the ball. A blurred swing gives that rather too early than too late.
    ///   - delay: how much later than seen a hit is heard.
    static func contact(near guess: Double, delay: Double, in peaks: [SoundPeak]) -> Double? {
        // Loud, and close to when it is expected: a tenth of a second weighs as much as being a third as loud again.
        let choices = peaks.compactMap { p -> (time: Double, strength: Double, worth: Double)? in
            let time = p.time - delay, off = time - guess
            guard off > -0.16, off < 0.3, p.strength >= 1.4 else { return nil }
            return (time, p.strength, p.strength - abs(off) / 0.1 * (off < 0 ? 0.5 : 0.3))
        }
        guard let best = choices.max(by: { $0.worth < $1.worth }) else { return nil }
        // A ball taken just as it bounces makes two cracks close together. The second one is the racket.
        return choices.last { $0.time > best.time && $0.time - best.time < 0.1 && $0.strength > 0.85 * best.strength }?.time ?? best.time
    }

    /// Follows how loud the bright part of a sound is.
    private struct Listener {
        private let samplesPerHop: Int, rate: Double
        private var highPass: Filter, lowPass: Filter
        private var sum = 0.0, filled = 0
        /// Loudness (mean square) of each hop since the beginning of the video.
        private var energy: [Double] = []

        init(rate: Double) {
            self.rate = rate
            samplesPerHop = max(1, Int((rate * HitSound.hop).rounded()))
            highPass = Filter(highPass: HitSound.band.low, rate: rate)
            lowPass = Filter(lowPass: min(HitSound.band.high, 0.45 * rate), rate: rate)
        }

        mutating func hear(_ samples: ArraySlice<Float>, from start: Double) {
            // The sound may begin later than the picture, or have holes.
            let due = Int((start * rate).rounded()), heard = energy.count * samplesPerHop + filled
            if due - heard > samplesPerHop {
                let missing = due / samplesPerHop - energy.count
                if missing > 0, missing < 50_000_000 / samplesPerHop { energy.append(contentsOf: repeatElement(0, count: missing)) }
                (sum, filled) = (0, 0)
            }
            for x in samples {
                let y = lowPass.next(highPass.next(Double(x)))
                sum += y * y
                filled += 1
                if filled == samplesPerHop { energy.append(sum / Double(filled)); (sum, filled) = (0, 0) }
            }
        }

        func peaks() -> [SoundPeak] {
            let n = energy.count
            guard n > 10 else { return [] }
            // Over 6 ms, as a logarithm. The floor is what a quiet recording has as noise: below it nothing counts as a sound.
            let level = (0..<n).map { i -> Double in
                let around = energy[max(0, i - 1)] + energy[i] + energy[min(n - 1, i + 1)]
                return 0.5 * log(around / 3 + 1e-9)
            }
            let before = Int(0.25 / HitSound.hop), gap = 3, near = Int(0.03 / HitSound.hop)
            var found: [SoundPeak] = []
            for i in 5..<n where level[i] >= level[i - 1] && level[i] > level[min(n - 1, i + 1)] {
                guard let usual = Stats.median(Array(level[max(0, i - before)..<(i - gap)])), level[i] - usual >= HitSound.least else { continue }
                let loudest = level[max(0, i - near)...min(n - 1, i + near)].max() ?? level[i]
                guard level[i] >= loudest else { continue }
                found.append(SoundPeak(time: (Double(i) + 0.5) * HitSound.hop, strength: level[i] - usual))
            }
            return found
        }
    }

    /// A second-order Butterworth filter that takes one sample after the other.
    private struct Filter {
        private let b0: Double, b1: Double, b2: Double, a1: Double, a2: Double
        private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

        init(lowPass cutoff: Double, rate: Double) {
            let k = tan(.pi * cutoff / rate), norm = 1 / (1 + 2.0.squareRoot() * k + k * k)
            (b0, b1, b2) = (k * k * norm, 2 * k * k * norm, k * k * norm)
            (a1, a2) = (2 * (k * k - 1) * norm, (1 - 2.0.squareRoot() * k + k * k) * norm)
        }

        init(highPass cutoff: Double, rate: Double) {
            let k = tan(.pi * cutoff / rate), norm = 1 / (1 + 2.0.squareRoot() * k + k * k)
            (b0, b1, b2) = (norm, -2 * norm, norm)
            (a1, a2) = (2 * (k * k - 1) * norm, (1 - 2.0.squareRoot() * k + k * k) * norm)
        }

        mutating func next(_ x: Double) -> Double {
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            (x2, x1, y2, y1) = (x1, x, y1, y)
            return y
        }
    }
}
