import Foundation
import AVFoundation
import CoreGraphics

extension CourtFinder {

    /// What a few pictures from all over a video tell about the camera and the court.
    public struct Survey: Sendable {
        /// Where the camera stands, in display pixels, if the court has been found.
        public var camera: CourtCamera?
        /// The camera turned or zoomed while it filmed.
        public var moves = false
        /// Then `camera` belongs to the picture at this moment.
        public var time: Double?
        /// The pictures looked at, and what was found in them, if the camera moves.
        var stills: [(time: Double, picture: Picture)] = []
        var seen: [(still: Int, camera: CourtCamera)] = []
    }

    /// Looks for the court in a video. People walk through and hide lines, so as long as the camera stands still, it takes
    /// what most of a few pictures from all over the video show. If it moves, each of them is looked at for itself.
    public static func survey(_ url: URL, info: VideoInfo) async -> Survey {
        let stills = await stills(from: url, info: info), pictures = stills.map(\.picture)
        guard CameraTracker.moves(pictures.map { ($0.pixels, $0.width, $0.height) }) else {
            guard let middle = typical(of: pictures), var found = find(in: middle, fieldOfView: info.fieldOfViewDegrees), found.isCertain else { return Survey() }
            // Do the lines stay where they are?
            let steady = pictures.filter { p in (judge(found.camera, bars: Bars(p))?.support ?? 0) > 0.55 * found.support }.count
            guard 2 * steady > pictures.count else { return Survey() }
            found.camera = found.camera.scaled(to: info.displayWidth)
            return Survey(camera: found.camera)
        }
        var out = Survey(moves: true, stills: stills), best = 0.0
        for (i, still) in stills.enumerated() where !Task.isCancelled {
            // A lens that zooms isn't the one the file tells about.
            guard let f = find(in: still.picture), f.isCertain, let c = refine(f.camera, bars: Bars(still.picture), isStraight: true) else { continue }
            out.seen.append((i, c))
            if rank(f) > best { best = rank(f); out.camera = c.scaled(to: info.displayWidth); out.time = still.time }
        }
        return out
    }

    /// The court for the whole of a video with a moving camera: what was found in one picture has to be there in the others,
    /// too, once it is known how the camera turned.
    /// - Returns: the camera at the fixed picture of `motion`, in display pixels.
    static func agree(_ survey: Survey, motion: CameraMotion, times: [Double], info: VideoInfo) -> CourtCamera? {
        guard let width = survey.stills.first?.picture.width, !times.isEmpty else { return nil }
        let frames = survey.stills.map { still in times.indices.min { abs(times[$0] - still.time) < abs(times[$1] - still.time) }! }
        let bars = survey.stills.map { Bars($0.picture) }, k = info.displayWidth / Double(width)
        let grow = Homography([k, 0, 0, 0, k, 0, 0, 0, 1]), shrink = Homography([1 / k, 0, 0, 0, 1 / k, 0, 0, 0, 1])
        func support(_ c: CourtCamera, from i: Int) -> [Double] {
            survey.stills.indices.compactMap { j in
                guard let there = i == j ? c : c.turned(by: shrink * motion.map(from: frames[i], to: frames[j]) * grow) else { return nil }
                return judge(there, bars: bars[j])?.support
            }
        }
        let all = survey.seen.map { s in (seen: s, support: support(s.camera, from: s.still)) }
        guard let best = all.max(by: { $0.support.reduce(0, +) < $1.support.reduce(0, +) }), let own = best.support.max(),
              2 * best.support.filter({ $0 > 0.55 * own }).count > best.support.count
        else { return nil }
        return best.seen.camera.scaled(to: info.displayWidth).turned(by: motion.toFixed(frames[best.seen.still]))
    }

    /// The camera of a video in which it stands still, in display pixels; nil if it moves or the court can't be found.
    public static func find(in url: URL, info: VideoInfo) async -> CourtCamera? {
        let s = await survey(url, info: info)
        return s.moves ? nil : s.camera
    }

    /// Grey pictures from all over the video, upright.
    static func stills(from url: URL, info: VideoInfo, count: Int = 9, width: Int = 1920) async -> [(time: Double, picture: Picture)] {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        // Any picture nearby will do: that is much faster than decoding up to an exact one.
        let near = CMTime(seconds: info.duration / Double(2 * count), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = near
        generator.requestedTimeToleranceAfter = near
        generator.maximumSize = CGSize(width: width, height: width)
        var out: [(time: Double, picture: Picture)] = []
        var times = (0..<count).map { CMTime(seconds: info.duration * (Double($0) + 0.5) / Double(count), preferredTimescale: 600) }
        // While the video is read elsewhere too, the decoder sometimes refuses for a moment: try again.
        for pause in [0, 100, 300] where !times.isEmpty {
            if pause > 0 { try? await Task.sleep(nanoseconds: UInt64(pause) * 1_000_000) }
            var failed: [CMTime] = []
            for await result in generator.images(for: times) {
                if Task.isCancelled { return [] }
                if let image = try? result.image, let p = Picture(image) {
                    out.append((((try? result.actualTime) ?? result.requestedTime).seconds, p))
                } else { failed.append(result.requestedTime) }
            }
            times = failed
        }
        return out.filter { $0.picture.width == out[0].picture.width && $0.picture.height == out[0].picture.height }.sorted { $0.time < $1.time }
    }

    /// Every pixel as it is in the middle of the pictures.
    static func typical(of pictures: [Picture]) -> Picture? {
        guard let first = pictures.first else { return nil }
        guard pictures.count > 2 else { return first }
        let n = pictures.count, all = first.pixels.count, bands = 16
        var out = first
        out.pixels.withUnsafeMutableBufferPointer { dst in
            nonisolated(unsafe) let dst = dst
            DispatchQueue.concurrentPerform(iterations: bands) { band in
                var values = [UInt8](repeating: 0, count: n)
                for i in (all * band / bands)..<(all * (band + 1) / bands) {
                    // Insertion sort: there are only a few.
                    for k in 0..<n {
                        let v = pictures[k].pixels[i]
                        var j = k
                        while j > 0, values[j - 1] > v { values[j] = values[j - 1]; j -= 1 }
                        values[j] = v
                    }
                    dst[i] = values[n / 2]
                }
            }
        }
        return out
    }
}

extension CourtFinder.Picture {
    public init?(_ image: CGImage) {
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h)
        let isDrawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let ctx = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard isDrawn else { return nil }
        self.init(width: w, height: h, pixels: pixels)
    }
}
