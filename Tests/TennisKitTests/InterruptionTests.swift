import CoreVideo
import Foundation
import Testing
@testable import TennisKit

/// Slow work has to survive what happens on a phone, and stop when it is told to.
@Suite(.timeLimit(.minutes(1))) struct InterruptionTests {
    static func withClip(seconds: Double = 2.3, _ body: (URL, SyntheticPlayer) async throws -> Void) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tenniskit-interrupt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var s = SyntheticScenario(strokes: [SyntheticStroke(type: .forehand, contactTime: 1.5, quality: 0.8, ballSpeed: 26)], duration: seconds, fps: 60, view: .back)
        s.imageWidth = 640; s.imageHeight = 360
        let player = SyntheticPlayer(scenario: s), url = dir.appendingPathComponent("clip.mov")
        try await DemoSession.renderVideo(player: player, to: url)
        try await body(url, player)
    }

    /// A number that changes with every pixel.
    static func fingerprint(_ pb: CVPixelBuffer) -> UInt64 {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(pb)!, row = CVPixelBufferGetBytesPerRow(pb)
        var h: UInt64 = 14_695_981_039_346_656_037
        for y in 0..<CVPixelBufferGetHeight(pb) {
            let line = (base + y * row).assumingMemoryBound(to: UInt32.self)
            for x in 0..<CVPixelBufferGetWidth(pb) { h = (h ^ UInt64(line[x])) &* 1_099_511_628_211 }
        }
        return h
    }

    /// The app leaves the screen in the middle of reading (also twice in a row, and right at the start and end):
    /// no frame may be missing, doubled or different.
    @Test func readingGoesOnAfterInterruptions() async throws {
        try await Self.withClip { url, _ in
            func read(interruptedAfter: Set<Int>) async throws -> [(Int, Double, UInt64)] {
                let reader = try await VideoFrameReader.open(url: url)
                if interruptedAfter.contains(-1) { reader.interrupt() }
                var out: [(Int, Double, UInt64)] = []
                while let f = reader.nextFrame() {
                    out.append((f.index, f.time, Self.fingerprint(f.pixelBuffer)))
                    if interruptedAfter.contains(f.index) { reader.interrupt() }
                }
                #expect(reader.failed == nil)
                return out
            }
            let whole = try await read(interruptedAfter: [])
            #expect(whole.count == 138)
            let pieces = try await read(interruptedAfter: [-1, 0, 1, 40, 41, 97, 137])
            #expect(pieces.map(\.0) == whole.map(\.0))
            #expect(pieces.map(\.1) == whole.map(\.1))
            #expect(pieces.map(\.2) == whole.map(\.2))
        }
    }

    private final class MoodyProvider: PoseProvider {
        let inner: SyntheticPoseProvider
        var failures = 0
        init(_ inner: SyntheticPoseProvider) { self.inner = inner }
        func poses(for frame: VideoFrame, displaySize: CGSize, orientation: CGImagePropertyOrientation) throws -> [Skeleton] {
            if frame.index == 30, failures < 2 { failures += 1; throw TennisKitError.cannotRead("not now") }
            return try inner.poses(for: frame, displaySize: displaySize, orientation: orientation)
        }
    }

    /// The body detector fails for a moment.
    @Test func analysisSurvivesDetectorHiccup() async throws {
        try await Self.withClip { url, player in
            let moody = MoodyProvider(SyntheticPoseProvider(player: player))
            let scan = try await AnalysisPipeline.scan(url: url, settings: AnalysisSettings(), poseProvider: moody)
            #expect(moody.failures == 2)
            #expect(scan.times.count == 138 && scan.people.allSatisfy { !$0.isEmpty })
            #expect(try AnalysisPipeline.analyze(scan: scan, settings: AnalysisSettings()).strokes.count == 1)
        }
    }

    /// Parts of a video begin and end anywhere: at a picture, a rounding error beside it, or in between.
    @Test func partsBeginAnywhere() async throws {
        try await Self.withClip { url, player in
            let scan = try await AnalysisPipeline.scan(url: url, settings: AnalysisSettings(), poseProvider: SyntheticPoseProvider(player: player))
            let report = try AnalysisPipeline.analyze(scan: scan, settings: AnalysisSettings())
            let picture = scan.times[40], next = scan.times[41], out = url.deletingLastPathComponent().appendingPathComponent("parts.mov")
            #expect(abs(next - picture - 1.0 / 60) < 1e-6)
            for start in [picture.nextDown, picture, picture.nextUp, picture - 0.0004, picture + 0.0004, picture - 0.0006, 0.5 * (picture + next), next - 0.001] {
                for slow in [1.0, 4] {
                    var o = OverlayVideoExporter.Options()
                    o.parts = [start...(start + 0.25), (start + 0.5)...(start + 0.7)]
                    o.slowdown = slow
                    try await OverlayVideoExporter.export(videoURL: url, report: report, to: out, options: o)
                    let reader = try await VideoFrameReader.open(url: out)
                    var times: [Double] = []
                    while let f = reader.nextFrame() { times.append(f.time) }
                    #expect((26...31).contains(times.count), "\(times.count) pictures from \(start)")
                    #expect(zip(times, times.dropFirst()).allSatisfy { $0 < $1 } && (times.first ?? 1) < 0.02 * slow)
                    let duration = try await VideoFrameReader.info(for: out).duration
                    #expect(abs(duration - 0.45 * slow) < 0.02 * slow, "\(duration) s from \(start)")
                }
            }
        }
    }

    /// Cancelling stops reading and exporting at once.
    @Test func cancelStopsAtOnce() async throws {
        try await Self.withClip(seconds: 12) { url, player in
            let scanning = Task.detached { try await AnalysisPipeline.scan(url: url, settings: AnalysisSettings()) }
            try await Task.sleep(nanoseconds: 300_000_000)
            var start = Date()
            scanning.cancel()
            await #expect(throws: TennisKitError.self) { try await scanning.value }
            #expect(Date().timeIntervalSince(start) < 1)

            let scan = try await AnalysisPipeline.scan(url: url, settings: AnalysisSettings(), poseProvider: SyntheticPoseProvider(player: player))
            let report = try AnalysisPipeline.analyze(scan: scan, settings: AnalysisSettings())
            let out = url.deletingLastPathComponent().appendingPathComponent("out.mov")
            let exporting = Task.detached { try await OverlayVideoExporter.export(videoURL: url, report: report, to: out) }
            try await Task.sleep(nanoseconds: 200_000_000)
            start = Date()
            exporting.cancel()
            await #expect(throws: TennisKitError.self) { try await exporting.value }
            #expect(Date().timeIntervalSince(start) < 1)
        }
    }
}
