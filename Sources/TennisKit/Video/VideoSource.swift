import Foundation
import AVFoundation
import CoreVideo
import CoreGraphics
import ImageIO

/// Basic facts about a video file.
public struct VideoInfo: Codable, Sendable, Equatable {
    public var fileName: String
    public var duration: Double
    public var frameRate: Double
    public var naturalWidth: Double
    public var naturalHeight: Double
    /// Size after applying the track's preferred transform (what the viewer sees).
    public var displayWidth: Double
    public var displayHeight: Double
    /// `CGImagePropertyOrientation` raw value describing how stored frames map to the display.
    public var orientationRaw: UInt32
    /// When the video was filmed, if the file says so.
    public var recordedAt: Date? = nil
    /// The lens it was filmed with, as its 35 mm equivalent focal length, if the file says so (iPhones do).
    public var focalLength35mm: Double? = nil
    /// Filmed in HDR (nil in reports made before this was recorded).
    public var isHDR: Bool? = nil

    /// Field of view across the long side of the picture, degrees, if the lens is known.
    public var fieldOfViewDegrees: Double? { focalLength35mm.flatMap(LensAngle.fieldOfView(focalLength35mm:)) }

    public init(fileName: String, duration: Double, frameRate: Double, naturalWidth: Double, naturalHeight: Double,
                displayWidth: Double, displayHeight: Double, orientationRaw: UInt32) {
        self.fileName = fileName
        self.duration = duration
        self.frameRate = frameRate
        self.naturalWidth = naturalWidth
        self.naturalHeight = naturalHeight
        self.displayWidth = displayWidth
        self.displayHeight = displayHeight
        self.orientationRaw = orientationRaw
    }

    public var displaySize: CGSize { CGSize(width: displayWidth, height: displayHeight) }
    public var orientation: CGImagePropertyOrientation { CGImagePropertyOrientation(rawValue: orientationRaw) ?? .up }
    public var estimatedFrameCount: Int { max(1, Int((duration * frameRate).rounded())) }
}

public enum TennisKitError: LocalizedError {
    case noVideoTrack
    case cannotRead(String)
    case cannotWrite(String)
    case cancelled
    case noPlayerFound
    case invalidInput(String)

    public var errorDescription: String? {
        switch self {
        case .noVideoTrack: return "The file does not contain a video track."
        case .cannotRead(let m): return "Could not read the video: \(m)"
        case .cannotWrite(let m): return "Could not write the video: \(m)"
        case .cancelled: return "The analysis was cancelled."
        case .noPlayerFound: return "No player could be detected in this video. Make sure your whole body is visible."
        case .invalidInput(let m): return m
        }
    }
}

/// A decoded video frame.
public struct VideoFrame {
    public let index: Int
    /// Presentation time in seconds on the asset's timeline.
    public let time: Double
    public let pixelBuffer: CVPixelBuffer
}

/// Sequential frame reader built on AVAssetReader (BGRA output).
///
/// iOS takes the video decoder away from an app that isn't on screen, which ends an AVAssetReader for
/// good. This reader then waits and goes on after the last frame it delivered.
public final class VideoFrameReader {
    public let info: VideoInfo
    public let preferredTransform: CGAffineTransform
    /// How to turn the frames' colours into ordinary ones; nil if they already are.
    public let hdrColors: HDRColors?
    private let track: AVAssetTrack
    private let changingFrames: Bool
    /// The part of the video to read; nil = all of it.
    private let range: ClosedRange<Double>?
    private var reader: AVAssetReader
    private var output: AVAssetReaderTrackOutput
    private var index = 0
    /// The last frame delivered, and how often reading was taken up again since.
    private var last: CMTime?
    private var resumed = 0
    private var interruptedByTest = false

    private init(info: VideoInfo, transform: CGAffineTransform, hdrColors: HDRColors?, track: AVAssetTrack, changingFrames: Bool, range: ClosedRange<Double>?) throws {
        self.info = info
        self.preferredTransform = transform
        self.hdrColors = hdrColors
        self.track = track
        self.changingFrames = changingFrames
        self.range = range
        (reader, output) = try Self.makeReader(track, changingFrames: changingFrames, from: nil, range: range)
    }

    private static func makeReader(_ track: AVAssetTrack, changingFrames: Bool, from start: CMTime?, range: ClosedRange<Double>?) throws -> (AVAssetReader, AVAssetReaderTrackOutput) {
        guard let asset = track.asset else { throw TennisKitError.noVideoTrack }
        let reader: AVAssetReader
        do { reader = try AVAssetReader(asset: asset) } catch { throw TennisKitError.cannotRead(error.localizedDescription) }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        output.alwaysCopiesSampleData = changingFrames
        guard reader.canAdd(output) else { throw TennisKitError.cannotRead("unsupported track format") }
        reader.add(output)
        if let range {
            let first = start ?? CMTime(seconds: max(0, range.lowerBound), preferredTimescale: 6000)
            reader.timeRange = CMTimeRange(start: first, end: max(first, CMTime(seconds: range.upperBound, preferredTimescale: 6000)))
        } else if let start { reader.timeRange = CMTimeRange(start: start, duration: .positiveInfinity) }
        return (reader, output)
    }

    static let focalLengthKey = AVMetadataIdentifier("mdta/com.apple.quicktime.camera.focal_length.35mm_equivalent")

    /// Reads only the metadata of a video.
    public static func info(for url: URL) async throws -> VideoInfo {
        try await load(url: url, startReading: false).info
    }

    /// - Parameters:
    ///   - changingFrames: the caller draws into the frames, so each must be its own copy.
    ///   - range: read only this part of the video.
    public static func open(url: URL, changingFrames: Bool = false, range: ClosedRange<Double>? = nil) async throws -> VideoFrameReader {
        try await load(url: url, startReading: true, changingFrames: changingFrames, range: range)
    }

    private static func load(url: URL, startReading: Bool, changingFrames: Bool = false, range: ClosedRange<Double>? = nil) async throws -> VideoFrameReader {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first else { throw TennisKitError.noVideoTrack }
        let (size, transform, fps, formats) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate, .formatDescriptions)
        let hdrColors = formats.first.flatMap { HDRColors(format: $0) }
        let duration = try await asset.load(.duration)

        let orientation = Self.orientation(for: transform)
        let rotated = orientation == .left || orientation == .right
        var info = VideoInfo(
            fileName: url.lastPathComponent,
            duration: duration.seconds.isFinite ? duration.seconds : 0,
            frameRate: fps > 0 ? Double(fps) : 30,
            naturalWidth: Double(size.width),
            naturalHeight: Double(size.height),
            displayWidth: Double(rotated ? size.height : size.width),
            displayHeight: Double(rotated ? size.width : size.height),
            orientationRaw: orientation.rawValue)
        info.isHDR = hdrColors != nil
        if let item = try? await asset.load(.creationDate) { info.recordedAt = try? await item.load(.dateValue) }
        let metadata = ((try? await track.load(.metadata)) ?? []) + ((try? await asset.load(.metadata)) ?? [])
        for item in AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: Self.focalLengthKey) {
            if let f = try? await item.load(.numberValue)?.doubleValue { info.focalLength35mm = f; break }
            if let s = try? await item.load(.stringValue), let f = Double(s) { info.focalLength35mm = f; break }
        }

        let reader = try VideoFrameReader(info: info, transform: transform, hdrColors: hdrColors, track: track, changingFrames: changingFrames, range: range)
        if startReading, !reader.reader.startReading() {
            throw TennisKitError.cannotRead(reader.reader.error?.localizedDescription ?? "unknown error")
        }
        return reader
    }

    /// The next decoded frame, or nil at the end of the stream (or if reading failed: see `failed`).
    public func nextFrame() -> VideoFrame? {
        repeat {
            while let sample = output.copyNextSampleBuffer() {
                guard let pb = CMSampleBufferGetImageBuffer(sample) else { continue }
                let stamp = CMSampleBufferGetPresentationTimeStamp(sample)
                if stamp.isNumeric {
                    if let last, stamp <= last { continue }      // delivered before an interruption
                    if let range, stamp.seconds < range.lowerBound - 0.5 / info.frameRate { continue }
                    last = stamp
                }
                let frame = VideoFrame(index: index, time: stamp.isNumeric ? stamp.seconds : Double(index) / info.frameRate, pixelBuffer: pb)
                index += 1
                resumed = 0
                return frame
            }
        } while isInterrupted && resume()
        return nil
    }

    private var isInterrupted: Bool {
        interruptedByTest || (reader.status == .failed && reader.error?.isInterruption == true)
    }

    /// Takes up reading again after the last frame. While the app is off screen iOS stops it altogether, so
    /// the attempts (up to a minute's worth) only count time in which the decoder should come back.
    private func resume() -> Bool {
        while resumed < 120 {
            resumed += 1
            Thread.sleep(forTimeInterval: interruptedByTest ? 0.01 : 0.5)
            guard let (reader, output) = try? Self.makeReader(track, changingFrames: changingFrames, from: last, range: range), reader.startReading() else { continue }
            (self.reader, self.output, interruptedByTest) = (reader, output, false)
            return true
        }
        return false
    }

    /// For tests: ends reading the way iOS does.
    func interrupt() { reader.cancelReading(); interruptedByTest = true }

    public var failed: Error? { reader.status == .failed ? reader.error : nil }
    public func cancel() { reader.cancelReading() }

    /// Maps a track's preferred transform to the EXIF-style orientation Vision expects.
    public static func orientation(for t: CGAffineTransform) -> CGImagePropertyOrientation {
        let angle = atan2(Double(t.b), Double(t.a))
        switch Int((angle / (Double.pi / 2)).rounded()) {
        case 1: return .right
        case -1: return .left
        case 2, -2: return .down
        default: return .up
        }
    }
}

/// Maps between raw (stored) buffer coordinates and upright display coordinates.
public struct OrientationMapper: Sendable {
    public let orientation: CGImagePropertyOrientation
    public let rawWidth: Double
    public let rawHeight: Double

    public init(orientation: CGImagePropertyOrientation, rawWidth: Double, rawHeight: Double) {
        self.orientation = orientation
        self.rawWidth = rawWidth
        self.rawHeight = rawHeight
    }

    public var displayWidth: Double { (orientation == .left || orientation == .right) ? rawHeight : rawWidth }
    public var displayHeight: Double { (orientation == .left || orientation == .right) ? rawWidth : rawHeight }

    /// Display point -> raw buffer point.
    @inlinable public func rawPoint(displayX dx: Double, displayY dy: Double) -> (Double, Double) {
        switch orientation {
        case .right: return (dy, rawHeight - dx)
        case .left: return (rawWidth - dy, dx)
        case .down: return (rawWidth - dx, rawHeight - dy)
        default: return (dx, dy)
        }
    }

    /// Affine transform that maps display coordinates to raw buffer coordinates (both y-down).
    public var displayToRaw: CGAffineTransform {
        switch orientation {
        case .right: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: rawHeight)
        case .left: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: rawWidth, ty: 0)
        case .down: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: rawWidth, ty: rawHeight)
        default: return .identity
        }
    }
}
