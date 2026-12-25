import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import Testing
import VideoToolbox
@testable import TennisKit

/// Phones store portrait and upside-down recordings turned, with a note how to turn them back, and film
/// in HDR by default. None of that may change what the analysis sees.
@Suite("Phone recordings") struct PhoneRecordingTests {

    enum Storage: String, CaseIterable, Sendable {
        case turnedRight, turnedLeft, upsideDown, hdr

        /// The note in the file (`preferredTransform`), as cameras write it, for stored frames of w × h pixels.
        func transform(_ w: Double, _ h: Double) -> CGAffineTransform {
            switch self {
            case .turnedRight: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0)
            case .turnedLeft: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)
            case .upsideDown: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
            case .hdr: return .identity
            }
        }
    }

    /// Rewrites an ordinary clip the way a phone would have stored it.
    static func restore(_ source: URL, as storage: Storage, to out: URL) async throws {
        let reader = try await VideoFrameReader.open(url: source)
        let turned = storage == .turnedRight || storage == .turnedLeft
        let dw = Int(reader.info.displayWidth), dh = Int(reader.info.displayHeight)
        let w = turned ? dh : dw, h = turned ? dw : dh
        let back = storage.transform(Double(w), Double(h))
        let hdr = storage == .hdr
        let writer = try AVAssetWriter(outputURL: out, fileType: .mov)
        var compression: [String: Any] = [AVVideoAverageBitRateKey: 12_000_000]
        if hdr { compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: hdr ? AVVideoColorPrimaries_ITU_R_2020 : AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: hdr ? AVVideoTransferFunction_ITU_R_2100_HLG : AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: hdr ? AVVideoYCbCrMatrix_ITU_R_2020 : AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        input.expectsMediaDataInRealTime = false
        input.transform = back
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        while let frame = reader.nextFrame() {
            try await writer.waitUntilReady(input)
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &made)
            let pb = try #require(made), src = frame.pixelBuffer
            CVPixelBufferLockBaseAddress(pb, []); CVPixelBufferLockBaseAddress(src, .readOnly)
            let to = CVPixelBufferGetBaseAddress(pb)!, from = CVPixelBufferGetBaseAddress(src)!
            let toRow = CVPixelBufferGetBytesPerRow(pb), fromRow = CVPixelBufferGetBytesPerRow(src)
            for y in 0..<h {
                let row = (to + y * toRow).assumingMemoryBound(to: UInt32.self)
                for x in 0..<w {
                    // Where this stored pixel belongs in the upright picture.
                    let p = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5).applying(back)
                    row[x] = (from + Int(p.y) * fromRow).assumingMemoryBound(to: UInt32.self)[Int(p.x)]
                }
            }
            CVPixelBufferUnlockBaseAddress(pb, []); CVPixelBufferUnlockBaseAddress(src, .readOnly)
            for (key, value) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2),
                                 (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2),
                                 (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)] {
                CVBufferSetAttachment(pb, key, value, .shouldPropagate)
            }
            try #require(adaptor.append(pb, withPresentationTime: CMTime(seconds: frame.time, preferredTimescale: 6000)), "\(String(describing: writer.error))")
        }
        input.markAsFinished()
        await writer.finishWriting()
        try #require(writer.status == .completed)
    }

    /// What the system's own player shows at a moment, as RGB bytes.
    static func shown(_ url: URL, at time: Double) async throws -> (pixels: [UInt8], width: Int, height: Int) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 6000)).image
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        data.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpace(name: CGColorSpace.itur_709)!,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return (data, w, h)
    }

    /// Mean difference between two pictures, of 255.
    static func difference(_ a: (pixels: [UInt8], width: Int, height: Int), _ b: (pixels: [UInt8], width: Int, height: Int)) -> Double {
        guard a.width == b.width, a.height == b.height else { return .infinity }
        var sum = 0
        for i in a.pixels.indices where i % 4 != 3 { sum += abs(Int(a.pixels[i]) - Int(b.pixels[i])) }
        return Double(sum) / Double(a.width * a.height * 3)
    }

    /// The frame at a moment as the analysis sees it, in ordinary colours (upright clips only).
    static func decoded(_ url: URL, at time: Double) async throws -> (pixels: [UInt8], width: Int, height: Int) {
        let reader = try await VideoFrameReader.open(url: url, changingFrames: true)
        while let frame = reader.nextFrame() {
            guard frame.time > time - 0.001 else { continue }
            reader.hdrColors?.convert(frame.pixelBuffer)
            let pb = frame.pixelBuffer, w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
            var data = [UInt8](repeating: 255, count: w * h * 4)
            for y in 0..<h {
                let row = (CVPixelBufferGetBaseAddress(pb)! + y * CVPixelBufferGetBytesPerRow(pb)).assumingMemoryBound(to: UInt8.self)
                for x in 0..<w { for c in 0..<3 { data[(y * w + x) * 4 + c] = row[x * 4 + 2 - c] } }
            }
            return (data, w, h)
        }
        return ([], 0, 0)
    }

    private var verbose: Bool { ProcessInfo.processInfo.environment["TENNIS_DIAG"] != nil }

    static func makeClip(in dir: URL) async throws -> (url: URL, player: SyntheticPlayer) {
        var s = SyntheticScenario(strokes: [SyntheticStroke(type: .forehand, contactTime: 1.5, quality: 0.8, ballSpeed: 26)],
                                  duration: 2.3, fps: 60, view: .back)
        s.imageWidth = 720; s.imageHeight = 1280; s.playerFill = 0.26       // held upright
        let player = SyntheticPlayer(scenario: s), url = dir.appendingPathComponent("clip.mov")
        try await DemoSession.renderVideo(player: player, to: url)
        return (url, player)
    }

    @Test(arguments: Storage.allCases)
    func looksTheSame(_ storage: Storage) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tenniskit-phone-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let (plain, player) = try await Self.makeClip(in: dir)
        let stored = dir.appendingPathComponent("\(storage.rawValue).mov")
        try await Self.restore(plain, as: storage, to: stored)

        // The system shows both clips alike, so the stored one is what a phone would have written. (HDR it
        // shows darker: there the frames as the analysis sees them are compared.)
        let plainShown = try await Self.shown(plain, at: 1.4)
        let shownDifference = storage == .hdr
            ? Self.difference(try await Self.decoded(plain, at: 1.4), try await Self.decoded(stored, at: 1.4))
            : Self.difference(plainShown, try await Self.shown(stored, at: 1.4))
        #expect(shownDifference < (storage == .hdr ? 8 : 3))
        let info = try await VideoFrameReader.info(for: stored)
        #expect(info.displayWidth == 720 && info.displayHeight == 1280)
        #expect(info.isHDR == (storage == .hdr))

        var settings = AnalysisSettings()
        settings.playerHeightCm = 180
        settings.lensFieldOfViewDegrees = player.camera.fieldOfViewDegrees
        func ballHits(_ scan: ScanResult) -> Int {
            let ball = SyntheticBall(player: player)
            return zip(scan.times, scan.ballCandidates).filter { t, found in
                guard let p = ball.position(at: t), let q = player.camera.project(p) else { return false }
                return found.contains { $0.position.distance(to: q) < 8 }
            }.count
        }
        let first = try await AnalysisPipeline.scan(url: plain, settings: settings, poseProvider: SyntheticPoseProvider(player: player))
        let second = try await AnalysisPipeline.scan(url: stored, settings: settings, poseProvider: SyntheticPoseProvider(player: player))
        if verbose { print("\(storage.rawValue): shown difference \(shownDifference), ball in \(ballHits(first)) frames plain, \(ballHits(second)) stored") }
        #expect(ballHits(first) > 12)
        #expect(Double(ballHits(second)) > 0.85 * Double(ballHits(first)))

        // The body-pose detector finds people in the same places. (It recognises the drawn opponent across the
        // net, small as that is, but rarely the player, who has no face from behind.)
        let a = try await VideoFrameReader.open(url: plain), b = try await VideoFrameReader.open(url: stored)
        let zoomA = VisionPoseProvider(), zoomB = VisionPoseProvider()
        var distances: [Double] = [], seen = 0, matched = 0
        while let fa = a.nextFrame(), let fb = b.nextFrame(), fa.index < 40 {
            guard fa.index % 2 == 0 else { continue }
            let inA = try zoomA.poses(for: fa, displaySize: a.info.displaySize, orientation: a.info.orientation)
            let inB = try zoomB.poses(for: fb, displaySize: b.info.displaySize, orientation: b.info.orientation)
            for pa in inA {
                guard let box = pa.boundingBox, let neck = pa[.neck], let root = pa[.root] else { continue }
                seen += 1
                let h = Double(box.height)
                let nearest = inB.compactMap { q -> Double? in
                    guard let n = q[.neck], let r = q[.root] else { return nil }
                    return (n.distance(to: neck) + r.distance(to: root)) / 2 / h
                }.min()
                if let nearest, nearest < 0.3 { matched += 1; distances.append(nearest) }
            }
        }
        if verbose { print("  pose: \(seen) seen, \(matched) also in the stored clip, median distance \(Stats.median(distances) ?? .nan) of body height") }
        #expect(seen >= 12)
        #expect(Double(matched) > 0.6 * Double(seen))         // at 80 px tall it is at the detector's limit
        #expect((Stats.median(distances) ?? 1) < 0.05)

        // The overlay lands on the player in the exported copy.
        let report = try AnalysisPipeline.analyze(scan: second, settings: settings)
        #expect(report.strokes.map(\.type) == [.forehand])
        let plainOut = dir.appendingPathComponent("plain-out.mov"), storedOut = dir.appendingPathComponent("stored-out.mov")
        try await OverlayVideoExporter.export(videoURL: plain, report: report, to: plainOut)
        try await OverlayVideoExporter.export(videoURL: stored, report: report, to: storedOut)
        let one = try await Self.shown(plainOut, at: 1.4), two = try await Self.shown(storedOut, at: 1.4)
        if verbose { print("  overlay difference \(Self.difference(one, two)); overlay changes the picture by \(Self.difference(one, plainShown))") }
        #expect(Self.difference(one, two) < (storage == .hdr ? 8 : 3))
        #expect(Self.difference(one, plainShown) > 0.3)
    }

    /// Colours measured from an HLG and a PQ file made from known ones: they come back within a few percent.
    @Test func hdrColors() {
        let hlg = HDRColors(.hlg), pq = HDRColors(.pq)
        // Original, as stored in HLG, as stored in PQ.
        for (true_, h, p) in [((215, 235, 60), (175, 182, 77), (138, 143, 94)), ((130, 150, 45), (119, 132, 52), (109, 115, 73)),
                              ((224, 172, 140), (170, 152, 126), (135, 125, 113)), ((190, 100, 60), (145, 95, 57), (121, 98, 75)),
                              ((128, 128, 128), (114, 114, 114), (106, 106, 106)), ((32, 32, 32), (29, 29, 29), (43, 43, 43))] {
            for got in [hlg.convert(r: h.0, g: h.1, b: h.2), pq.convert(r: p.0, g: p.1, b: p.2)] {
                #expect(abs(got.r - true_.0) <= 16 && abs(got.g - true_.1) <= 16 && abs(got.b - true_.2) <= 16, "\(true_) came back as \(got)")
            }
        }
        // Skin is not taken for a ball, highlights stay in order, black stays black.
        let skin = hlg.convert(r: 170, g: 152, b: 126)
        #expect(FramePlanes.yellowness(r: skin.r, g: skin.g, b: skin.b) == 0)
        let grays = stride(from: 0, through: 255, by: 5).map { hlg.convert(r: $0, g: $0, b: $0).g }
        #expect(grays == grays.sorted() && grays.first == 0 && grays.last! > 250)
    }

    /// The exported copy keeps the sound of the original.
    @Test func exportKeepsSound() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tenniskit-sound-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let (silent, player) = try await Self.makeClip(in: dir)
        let clip = dir.appendingPathComponent("sound.mov"), out = dir.appendingPathComponent("out.mov")
        try await Self.addTone(to: silent, seconds: 2.3, as: clip)

        let scan = try await AnalysisPipeline.scan(url: clip, settings: AnalysisSettings(), poseProvider: SyntheticPoseProvider(player: player))
        let report = try AnalysisPipeline.analyze(scan: scan, settings: AnalysisSettings())
        try await OverlayVideoExporter.export(videoURL: clip, report: report, to: out)
        let result = AVURLAsset(url: out)
        let sound = try #require(try await result.loadTracks(withMediaType: .audio).first)
        let length = try await sound.load(.timeRange).duration.seconds
        #expect(abs(length - 2.3) < 0.15)
        #expect(try await result.loadTracks(withMediaType: .video).count == 1)

        // Not just any sound: the tone, as loud as it was.
        let reader = try AVAssetReader(asset: result)
        let output = AVAssetReaderTrackOutput(track: sound, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                                                                            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        reader.add(output)
        try #require(reader.startReading())
        var energy = 0.0, count = 0.0
        while let sample = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
            var bytes = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(block) / 2)
            _ = bytes.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            for v in bytes { energy += Double(v) * Double(v); count += 1 }
        }
        let level = (energy / max(1, count)).squareRoot()
        #expect(abs(level - 8000 / 2.0.squareRoot()) < 800)
    }

    /// Sound that stops long before the picture, or starts long after it, must not hold up the export.
    @Test(.timeLimit(.minutes(1)), arguments: [(0.0, 0.5), (6.0, 1.0)])
    func exportWithPatchySound(start: Double, seconds: Double) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tenniskit-patchy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var s = SyntheticScenario(strokes: [SyntheticStroke(type: .forehand, contactTime: 2, quality: 0.8, ballSpeed: 26)], duration: 8, fps: 60, view: .back)
        s.imageWidth = 640; s.imageHeight = 360
        let player = SyntheticPlayer(scenario: s)
        let silent = dir.appendingPathComponent("silent.mov"), clip = dir.appendingPathComponent("clip.mov"), out = dir.appendingPathComponent("out.mov")
        try await DemoSession.renderVideo(player: player, to: silent)
        try await Self.addTone(to: silent, seconds: seconds, at: start, as: clip)
        let scan = try await AnalysisPipeline.scan(url: clip, settings: AnalysisSettings(), poseProvider: SyntheticPoseProvider(player: player))
        let report = try AnalysisPipeline.analyze(scan: scan, settings: AnalysisSettings())
        try await OverlayVideoExporter.export(videoURL: clip, report: report, to: out)
        let result = AVURLAsset(url: out)
        #expect(abs(try await result.load(.duration).seconds - 8) < 0.1)
        #expect(try await result.loadTracks(withMediaType: .audio).count == 1)
    }

    /// A copy of a clip with a tone in it.
    static func addTone(to clip: URL, seconds: Double, at start: Double = 0, as out: URL) async throws {
        let wav = out.deletingPathExtension().appendingPathExtension("wav")
        try tone(seconds: seconds).write(to: wav)
        let mix = AVMutableComposition()
        for (url, kind, at) in [(clip, AVMediaType.video, 0), (wav, .audio, start)] {
            let asset = AVURLAsset(url: url), source = try #require(try await asset.loadTracks(withMediaType: kind).first)
            let track = try #require(mix.addMutableTrack(withMediaType: kind, preferredTrackID: kCMPersistentTrackID_Invalid))
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: try await asset.load(.duration)), of: source, at: CMTime(seconds: at, preferredTimescale: 600))
        }
        let session = try #require(AVAssetExportSession(asset: mix, presetName: AVAssetExportPresetHighestQuality))
        session.outputURL = out; session.outputFileType = .mov
        await session.export()
        try #require(session.status == .completed)
    }

    /// A 440 Hz tone as a WAV file (mono, 16 bit).
    static func tone(seconds: Double) -> Data {
        let rate = 44_100, n = Int(seconds * Double(rate))
        func little<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        var d = Data("RIFF".utf8) + little(UInt32(36 + 2 * n)) + Data("WAVEfmt ".utf8) + little(UInt32(16)) + little(UInt16(1)) + little(UInt16(1))
        d += little(UInt32(rate)) + little(UInt32(2 * rate)) + little(UInt16(2)) + little(UInt16(16)) + Data("data".utf8) + little(UInt32(2 * n))
        for i in 0..<n { d += little(Int16(8000 * sin(2 * .pi * 440 * Double(i) / Double(rate)))) }
        return d
    }
}

extension PhoneRecordingTests {
    /// How long reading a video takes, with the real detector: TENNIS_DIAG=1 … --filter debugReadingTime
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] != nil))
    func debugReadingTime() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tenniskit-time-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for (w, h) in [(1920.0, 1080.0), (3840, 2160)] {
            var s = SyntheticScenario(strokes: [SyntheticStroke(type: .forehand, contactTime: 1.0, quality: 0.8, ballSpeed: 26)], duration: 1.6, fps: 60, view: .back)
            s.imageWidth = w; s.imageHeight = h
            let player = SyntheticPlayer(scenario: s), plain = dir.appendingPathComponent("plain\(Int(w)).mov"), hdr = dir.appendingPathComponent("hdr\(Int(w)).mov")
            try await DemoSession.renderVideo(player: player, to: plain)
            try await Self.restore(plain, as: .hdr, to: hdr)
            for (name, url) in [("ordinary", plain), ("HDR", hdr)] {
                for ball in [true, false] {
                    var settings = AnalysisSettings(); settings.trackBall = ball
                    let start = Date()
                    let scan = try await AnalysisPipeline.scan(url: url, settings: settings)
                    let seconds = Date().timeIntervalSince(start)
                    print(String(format: "TIME %.0fx%.0f %@ ball %@: %.0f ms per frame, %.1fx the length of a 60 fps video", w, h, name as NSString, (ball ? "on" : "off") as NSString,
                                 1000 * seconds / Double(scan.times.count), seconds / s.duration))
                }
            }
            let report = try AnalysisPipeline.analyze(scan: try await AnalysisPipeline.scan(url: hdr, settings: AnalysisSettings(), poseProvider: SyntheticPoseProvider(player: player)), settings: AnalysisSettings())
            let start = Date()
            try await OverlayVideoExporter.export(videoURL: hdr, report: report, to: dir.appendingPathComponent("out\(Int(w)).mov"))
            print(String(format: "TIME export %.0fx%.0f HDR: %.0f ms per frame", w, h, 1000 * Date().timeIntervalSince(start) / (s.duration * 60)))
        }
    }
}
