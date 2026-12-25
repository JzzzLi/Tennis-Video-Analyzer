import Testing
import Foundation
import AVFoundation
@testable import TennisKit

/// The ball's real speed and direction from its path in the picture.
@Suite("Ball flight")
struct BallFlightTests {
    /// Flies a ball with gravity and drag in small steps, independently of the fitter's formula.
    private static func path(from p0: Vec3, velocity: Vec3, times: [Double], focal: Double, center: Vec2) -> [Vec2] {
        var p = p0, v = velocity, t = 0.0, out: [Vec2] = []
        let dt = 0.0005
        for want in times {
            while t < want - 1e-9 {
                v = v + (Vec3(0, BallPhysics.gravity, 0) - v * (BallPhysics.drag * v.length)) * dt
                p = p + v * dt
                t += dt
            }
            out.append(Vec2(center.x + focal * p.x / p.z, center.y + focal * p.y / p.z))
        }
        return out
    }

    @Test("Velocity is recovered in every direction", arguments: [0.0, 25, 50, 75, 90, 120, 150], [18.0, 32, 50])
    func recovered(angle: Double, speed: Double) throws {
        let focal = 1400.0, center = Vec2(960, 540), distance = 11.0
        var rng = SeededRandom(seed: UInt64(angle * 10 + speed))
        let a = Angle.radians(angle)
        let v = Vec3(speed * sin(a) * 0.995, -0.1 * speed, speed * cos(a) * 0.995)
        let p0 = Vec3(-1.5, -0.4, distance)
        let times = (0..<18).map { Double($0) / 60 }
        let clean = Self.path(from: p0, velocity: v, times: times, focal: focal, center: center)
        // Keep what is inside the picture, with a pixel of noise.
        var samples: [(time: Double, point: Vec2)] = []
        for (t, p) in zip(times, clean) {
            guard p.x > 0, p.x < 1920, p.y > 0, p.y < 1080 else { break }
            samples.append((t, p + Vec2(Double.random(in: -1.2...1.2, using: &rng), Double.random(in: -1.2...1.2, using: &rng))))
        }
        guard samples.count >= 6 else { return }          // gone too soon to say anything
        let fit = try #require(BallFlightFitter.fit(samples: samples, start: clean[0], distance: distance, focal: focal, center: center, noise: 1.5))
        #expect(abs(fit.speed - v.length) < max(0.1 * v.length, 2.5 * fit.speedError), "\(fit.speed) ± \(fit.speedError) instead of \(v.length)")
        let trueAngle = Angle.degrees(atan2(abs(v.x), v.z))
        #expect(abs(fit.angleFromCamera - trueAngle) < 8, "\(fit.angleFromCamera)° instead of \(trueAngle)°")
    }

    @Test("A path no ball would fly is not explained away")
    func refused() {
        let center = Vec2(960, 540)
        // A hand moving in a circle.
        let circle = (0..<20).map { i -> (time: Double, point: Vec2) in
            let t = Double(i) / 60
            return (t, Vec2(700 + 150 * cos(14 * t), 500 + 150 * sin(14 * t)))
        }
        #expect(BallFlightFitter.fit(samples: circle, start: circle[0].point, distance: 10, focal: 1400, center: center, noise: 1.5) == nil)
        #expect(BallFlightFitter.fit(samples: Array(circle.prefix(3)), start: circle[0].point, distance: 10, focal: 1400, center: center, noise: 1.5) == nil)
    }

    @Test("Air drag: speed off the racket from the average speed")
    func drag() {
        // 50 m/s over 18 m: about 0.44 s.
        var x = 0.0, v = 50.0, t = 0.0
        while x < 18 { v -= BallPhysics.drag * v * v * 1e-4; x += v * 1e-4; t += 1e-4 }
        #expect(abs(BallPhysics.launchSpeed(distance: 18, time: t) - 50) < 0.3)
        #expect(18 / t < 45)              // the average speed is a good deal lower
    }

    @Test("Ball speed from every camera position without court calibration", arguments: [CameraView.back, .sideBack, .side, .sideFront], [60.0, 120])
    func speeds(view: CameraView, fps: Double) throws {
        var scenario = SyntheticScenario.demoRally(view: view)
        scenario.fps = fps
        let player = SyntheticPlayer(scenario: scenario)
        var settings = AnalysisSettings()
        settings.playerHeightCm = scenario.heightMeters * 100
        settings.lensFieldOfViewDegrees = player.camera.fieldOfViewDegrees
        let report = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player), settings: settings)
        #expect(report.cameraView == view)
        var measured = 0
        for s in scenario.strokes {
            guard let found = report.strokes.first(where: { abs($0.contactTime - s.contactTime) < 0.1 }), let v = found.ballSpeed else { continue }
            measured += 1
            #expect(abs(v - s.ballSpeed) / s.ballSpeed < 0.12, "\(s.type) at \(s.contactTime): \(v) instead of \(s.ballSpeed) m/s")
        }
        #expect(measured >= 5)
    }

    @Test("A single serve filmed from side-back while the server looks at the camera")
    func serveWithFace() throws {
        var scenario = SyntheticScenario(strokes: [SyntheticStroke(type: .serve, contactTime: 3.2, quality: 0.8, splitStep: false, ballSpeed: 46)],
                                         duration: 5, fps: 60, view: .sideBack)
        scenario.includeOpponent = false
        let player = SyntheticPlayer(scenario: scenario)
        var scan = SyntheticScan.make(player: player)
        // Waiting to serve, the player stands sideways and the face is in view.
        for i in scan.people.indices where !scan.people[i].isEmpty {
            guard let neck = scan.people[i][0][.neck], let root = scan.people[i][0][.root] else { continue }
            let up = (neck - root) / 3
            for (k, j) in [Joint.nose, .leftEye, .rightEye].enumerated() {
                scan.people[i][0].set(j, neck + up + Vec2(4 + 3 * Double(k), -3), confidence: 0.9)
            }
        }
        var settings = AnalysisSettings()
        settings.playerHeightCm = 180
        settings.lensFieldOfViewDegrees = player.camera.fieldOfViewDegrees
        let report = try AnalysisPipeline.analyze(scan: scan, settings: settings)
        #expect(report.cameraView == .sideBack)
        let serve = try #require(report.strokes.first)
        #expect(report.strokes.count == 1)
        #expect(serve.type == .serve)
        let v = try #require(serve.ballSpeed)
        #expect(abs(v - 46) < 5.5, "\(v) instead of 46 m/s")
    }

    @Test("The lens is read from the file")
    func lensFromFile() async throws {
        #expect(abs((LensAngle.fieldOfView(focalLength35mm: 26) ?? 0) - 57) < 1)
        #expect(abs((LensAngle.fieldOfView(focalLength35mm: 24) ?? 0) - 61) < 1)
        #expect(LensAngle.fieldOfView(focalLength35mm: 0) == nil)

        // A tiny video that carries the same note an iPhone writes.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lens-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let note = AVMutableMetadataItem()
        note.identifier = AVMetadataIdentifier("mdta/com.apple.quicktime.camera.focal_length.35mm_equivalent")
        note.dataType = kCMMetadataBaseDataType_SInt32 as String
        note.value = 24 as NSNumber
        input.metadata = [note]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for i in 0..<3 {
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &pb)
            try await writer.waitUntilReady(input)
            adaptor.append(try #require(pb), withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        let info = try await VideoFrameReader.info(for: url)
        #expect(info.focalLength35mm == 24)
        #expect(abs((info.fieldOfViewDegrees ?? 0) - 61) < 1)
    }
}
