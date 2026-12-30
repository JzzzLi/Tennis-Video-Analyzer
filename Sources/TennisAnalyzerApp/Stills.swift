import SwiftUI
import AVFoundation
import TennisKit

/// Single pictures from videos: fetched once, cut out, and kept while there is room.
actor Stills {
    static let shared = Stills()

    private struct Key: Hashable { var url: URL, time: Int, crop: CGRect?, longSide: Int }
    private var generators: [URL: AVAssetImageGenerator] = [:]
    private var pictures: [Key: CGImage] = [:]
    private var order: [Key] = []
    private var running: [Key: Task<CGImage?, Never>] = [:]

    /// - Parameters:
    ///   - crop: the part to keep, in display pixels of a video of `size`; nil = all of it.
    ///   - longSide: how large the result may be, px.
    func image(_ url: URL, at time: Double, crop: CGRect? = nil, size: CGSize? = nil, longSide: Int = 480) async -> CGImage? {
        let key = Key(url: url, time: Int((time * 1000).rounded()), crop: crop?.integral, longSide: longSide)
        if let known = pictures[key] { return known }
        if let task = running[key] { return await task.value }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let generator = generators[url] ?? {
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            g.appliesPreferredTrackTransform = true
            g.requestedTimeToleranceBefore = .zero
            g.requestedTimeToleranceAfter = .zero
            if generators.count >= 6 { generators.removeAll() }
            generators[url] = g
            return g
        }()
        let task = Task { () -> CGImage? in
            // While the video is read elsewhere too, the decoder sometimes refuses for a moment.
            var whole = try? await generator.image(at: .video(time)).image
            for pause in [100, 300, 900] where whole == nil {
                try? await Task.sleep(nanoseconds: UInt64(pause) * 1_000_000)
                whole = try? await generator.image(at: .video(time)).image
            }
            guard let whole else { return nil }
            return Self.cut(whole, crop: crop, size: size, longSide: longSide)
        }
        running[key] = task
        let image = await task.value
        running[key] = nil
        if let image {
            pictures[key] = image
            order.append(key)
            if order.count > 160 { for old in order.prefix(40) { pictures[old] = nil }; order.removeFirst(40) }
        }
        return image
    }

    /// Lets go of a video that is deleted or replaced.
    func forget(_ url: URL) {
        generators[url] = nil
        pictures = pictures.filter { $0.key.url != url }
        order.removeAll { $0.url == url }
    }

    /// Copies a part of a picture, so that the whole frame need not stay in memory.
    private static func cut(_ whole: CGImage, crop: CGRect?, size: CGSize?, longSide: Int) -> CGImage? {
        let w = CGFloat(whole.width), h = CGFloat(whole.height)
        let k = size.map { w / max(1, $0.width) } ?? 1
        let part = crop.map { CGRect(x: $0.minX * k, y: $0.minY * k, width: $0.width * k, height: $0.height * k) } ?? CGRect(x: 0, y: 0, width: w, height: h)
        let scale = min(2, CGFloat(longSide) / max(1, max(part.width, part.height)))
        let outW = max(1, Int((part.width * scale).rounded())), outH = max(1, Int((part.height * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(whole, in: CGRect(x: -part.minX * scale, y: CGFloat(outH) - (h - part.minY) * scale, width: w * scale, height: h * scale))
        return ctx.makeImage()
    }
}

/// The player at one moment of a stroke, cut out of the video, with the body drawn on top.
struct StrokeStill: View {
    let report: AnalysisReport
    let videoURL: URL
    let stroke: StrokeResult
    let time: Double
    var aspect: Double = 3.0 / 4
    var layers: OverlayRenderer.Layers = [.body, .ball, .swing]
    /// A measurement to show on the body. The picture is then the one in which it was made, whatever `time` says.
    var mark: MetricKey?
    @State private var picture: (id: StillID, image: CGImage)?
    /// The video was removed: then the body is drawn by itself.
    @State private var isGone = false
    @Environment(\.speedUnit) private var unit

    var body: some View {
        let video = report.video.displaySize, speed = unit
        let highlight = mark.flatMap { report.highlight($0, of: stroke) }, time = highlight?.time ?? time
        let value = highlight.flatMap { stroke.metric($0.key) }?.text(height: report.heightMeters, speed: speed)
        let crop = highlight.flatMap { report.closeUp(of: stroke, showing: $0, aspect: aspect) } ?? report.closeUp(of: stroke, at: time, aspect: aspect) ?? CGRect(origin: .zero, size: video)
        let id = StillID(time: time, crop: crop, url: videoURL)
        ZStack {
            Theme.stage
            if let picture {
                Image(decorative: picture.image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else if !isGone {
                ProgressView().controlSize(.small)
            }
            Canvas { ctx, size in
                // Not over the picture of another moment, while the right one is on its way.
                guard picture?.id == id || isGone else { return }
                let k = min(size.width / crop.width, size.height / crop.height)
                ctx.withCGContext { cg in
                    cg.translateBy(x: (size.width - crop.width * k) / 2, y: (size.height - crop.height * k) / 2)
                    cg.scaleBy(x: k, y: k)
                    cg.translateBy(x: -crop.minX, y: -crop.minY)
                    // Lines about as thick as on the full picture, however small the part.
                    let unit = max(1, min(video.width, video.height) / 540)
                    let style = OverlayRenderer.MarkStyle(point: 1 / k, visible: crop, size: OverlayRenderer.MarkStyle.size(for: size))
                    OverlayRenderer.draw(cg, report: report, time: time, videoSize: video, layers: layers, scale: 0.62 / (k * unit), speed: speed,
                                         mark: highlight.map { ($0, value, style) })
                }
            }
            .allowsHitTesting(false)
        }
        .aspectRatio(aspect, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .environment(\.colorScheme, .dark)
        .task(id: id) {
            let new = await Stills.shared.image(videoURL, at: time, crop: crop, size: video, longSide: 560)
            // Something else is wanted by now, and its picture may already be here.
            guard !Task.isCancelled else { return }
            picture = new.map { (id, $0) }
            isGone = new == nil && !FileManager.default.fileExists(atPath: videoURL.path)
        }
    }
}

private struct StillID: Hashable { var time: Double, crop: CGRect, url: URL }

/// The picture on a session's card.
struct SessionThumbnail: View {
    let record: SessionRecord
    @Environment(SessionStore.self) private var store
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Theme.hero
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: record.demoKind == .serves ? "figure.tennis" : "tennisball").font(.title2).foregroundStyle(.white.opacity(0.5))
            }
        }
        .task(id: "\(record.id)\(record.status)\(store.reportRevision[record.id] ?? 0)") {
            // While a video is being analyzed nothing else should read it.
            guard record.status == .ready || !record.isDemo else { return }
            if let new = await store.thumbnail(for: record.id) { image = new }
        }
        // A picture of another shape reaches beyond its frame, although that can't be seen.
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
