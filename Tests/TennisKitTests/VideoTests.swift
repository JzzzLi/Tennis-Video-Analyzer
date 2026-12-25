import Testing
import Foundation
@testable import TennisKit

/// Writes a real H.264 file with the procedural player, reads it back, and runs the full scan
/// (the real ball detector on decoded pixels; poses come from the synthetic model because Vision
/// does not recognise drawn stick figures).
@Suite("Video pipeline", .serialized)
struct VideoTests {
    static func shortScenario(view: CameraView) -> SyntheticScenario {
        var s = SyntheticScenario(strokes: [SyntheticStroke(type: .forehand, contactTime: 1.8, quality: 0.8, ballSpeed: 26)],
                                  duration: 3.0, fps: 60, view: view)
        s.imageWidth = 960; s.imageHeight = 540
        return s
    }

    @Test func renderReadAndScan() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tenniskit-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("clip.mov")
        let player = SyntheticPlayer(scenario: Self.shortScenario(view: .side))
        try await DemoSession.renderVideo(player: player, to: url)

        let info = try await VideoFrameReader.info(for: url)
        #expect(abs(info.duration - 3.0) < 0.1)
        #expect(abs(info.frameRate - 60) < 1)
        #expect(info.displayWidth == 960 && info.displayHeight == 540)

        let reader = try await VideoFrameReader.open(url: url)
        var frames = 0
        while reader.nextFrame() != nil { frames += 1 }
        #expect(abs(frames - 180) <= 2)

        var settings = AnalysisSettings()
        settings.playerHeightCm = 180
        settings.lensFieldOfViewDegrees = player.camera.fieldOfViewDegrees
        let scan = try await AnalysisPipeline.scan(url: url, settings: settings, poseProvider: SyntheticPoseProvider(player: player))
        #expect(abs(scan.times.count - 180) <= 2)

        // The ball is found on the decoded frames while it flies through the picture.
        let ball = SyntheticBall(player: player)
        var visible = 0, hits = 0
        for (i, t) in scan.times.enumerated() {
            guard let p = ball.position(at: t), let q = player.camera.project(p),
                  q.x > 10, q.y > 10, q.x < 950, q.y < 530 else { continue }
            visible += 1
            if scan.ballCandidates[i].contains(where: { $0.position.distance(to: q) < 8 }) { hits += 1 }
        }
        #expect(visible > 12)
        #expect(Double(hits) / Double(visible) > 0.6, "ball found in \(hits) of \(visible) frames")

        let report = try AnalysisPipeline.analyze(scan: scan, settings: settings)
        #expect(report.strokes.count == 1)
        #expect(report.strokes.first?.type == .forehand)

        // Overlay export produces a playable file of the same length.
        let overlay = dir.appendingPathComponent("overlay.mov")
        try await OverlayVideoExporter.export(videoURL: url, report: report, to: overlay)
        let overlayInfo = try await VideoFrameReader.info(for: overlay)
        #expect(abs(overlayInfo.duration - info.duration) < 0.15)

        // One stroke in slow motion, close up: upright, half speed, only the stroke.
        let stroke = try #require(report.strokes.first), clip = dir.appendingPathComponent("stroke.mov")
        var options = OverlayVideoExporter.Options.clip(of: stroke, in: report)
        #expect(options.slowdown == 2)
        for end in [options.parts[0].upperBound, stroke.contactTime + 10.0 / 60] {       // the second one ends right on a frame
            options.parts = [options.parts[0].lowerBound...end]
            try await OverlayVideoExporter.export(videoURL: url, report: report, to: clip, options: options)
            let clipInfo = try await VideoFrameReader.info(for: clip)
            #expect(abs(clipInfo.duration - 2 * (end - options.parts[0].lowerBound)) < 0.08)
            #expect(clipInfo.displayHeight > clipInfo.displayWidth)
        }
        // Two parts, one after the other.
        var parts = OverlayVideoExporter.Options()
        parts.parts = [0.2...0.7, 1.5...2.25]
        try await OverlayVideoExporter.export(videoURL: url, report: report, to: clip, options: parts)
        #expect(abs(try await VideoFrameReader.info(for: clip).duration - 1.25) < 0.08)
        // The recording itself is never written over.
        await #expect(throws: TennisKitError.self) { try await OverlayVideoExporter.export(videoURL: url, report: report, to: url) }
        // Nothing but the videos is left in the folder.
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { !$0.hasSuffix(".mov") } == [])
        #expect(abs(try await VideoFrameReader.info(for: url).duration - info.duration) < 0.01)
    }
}
