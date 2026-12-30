import AVFoundation
import Testing
@testable import TennisKit

@Suite("Play only") struct PlayCutTests {
    private func report(_ times: [Double], duration: Double) throws -> AnalysisReport {
        let player = SyntheticPlayer(scenario: VideoTests.shortScenario(view: .side))
        var report = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player), settings: AnalysisSettings())
        let sample = try #require(report.strokes.first)
        report.video.duration = duration
        report.strokes = times.map { t in
            var shot = sample
            shot.startTime = t - 0.5
            shot.contactTime = t
            shot.endTime = t + 0.4
            return shot
        }
        return report
    }

    @Test func groupsExchangesAndClampsEnds() throws {
        var r = try report([19, 1, 6], duration: 20)
        let cut = PlayCut(report: r)
        #expect(cut.parts == [0...8.2, 17.2...20])
        #expect(abs(cut.duration - 10.7) < 0.001)
        #expect(PlayCut(report: r, pacing: .tight).parts.count == 3)
        #expect(PlayCut(report: r, smooth: false).overlap == 0)
        r.settings.slowMotionFactor = 4
        #expect(PlayCut(report: r).parts == [0...20])
        r.strokes = []
        #expect(PlayCut(report: r).parts.isEmpty)
    }

    @Test(arguments: [true, false])
    func rebuildsSessionOnKeptFrames(smooth: Bool) throws {
        let shots = [3.0, 5.5, 15, 17.5, 28, 30.5].enumerated().map { i, t in
            SyntheticStroke(type: i % 2 == 0 ? .forehand : .backhand, contactTime: t, quality: 0.8)
        }
        let scenario = SyntheticScenario(strokes: shots, duration: 34, fps: 30, view: .side)
        var scan = SyntheticScan.make(player: SyntheticPlayer(scenario: scenario))
        scan.sounds = [3.0, 10, 15, 24, 28].map { SoundPeak(time: $0, strength: 2) }
        let full = try AnalysisPipeline.analyze(scan: scan, settings: AnalysisSettings())
        let cut = PlayCut(report: full, smooth: smooth)
        try #require(cut.parts.count == 3)
        var video = full.video
        video.duration = cut.duration
        var settings = full.settings
        settings.correctType(at: 15, to: .forehand)
        let (trimmed, adjusted) = try cut.analysisInput(scan: scan, settings: settings, video: video)
        let report = try AnalysisPipeline.analyze(scan: trimmed, settings: adjusted)
        #expect(report.strokes.count == 6)
        #expect(report.video.duration < 21)
        #expect(report.timeline.count == trimmed.times.count)
        #expect(trimmed.times.count < scan.times.count)
        #expect(zip(trimmed.times, trimmed.times.dropFirst()).allSatisfy { $0 < $1 })
        #expect(trimmed.times.allSatisfy { $0 >= 0 && $0 < video.duration })
        #expect(trimmed.sounds?.count == 3)
        #expect(adjusted.playBreaks?.count == 2)
        let second = cut.parts[0].upperBound - cut.parts[0].lowerBound - cut.overlap + 15 - cut.parts[1].lowerBound
        #expect(adjusted.correctedType(at: second) == .forehand)
        #expect(report.strokes.contains { abs($0.contactTime - second) < 0.1 })
        #expect(scan.video.duration == 34)
    }

    @Test func keepsPhoneOrientation() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let (plain, _) = try await PhoneRecordingTests.makeClip(in: dir)
        let stored = dir.appendingPathComponent("phone.mov"), out = dir.appendingPathComponent("play.mov")
        try await PhoneRecordingTests.restore(plain, as: .turnedRight, to: stored)
        let cut = PlayCut(report: try report([1.5], duration: 2.3))
        try await cut.export(from: stored, to: out)
        let info = try await VideoFrameReader.info(for: out)
        #expect(info.displayWidth == 720 && info.displayHeight == 1280)
        let original = try await PhoneRecordingTests.shown(plain, at: 1.4)
        let exported = try await PhoneRecordingTests.shown(out, at: 1.4)
        #expect(PhoneRecordingTests.difference(original, exported) < 5)
    }

    /// A colored panel makes the exact score on a decoded frame observable
    /// without relying on fonts or text recognition in the test runner.
    @MainActor private final class Board {
        var scores: [String] = []
        func image(_ score: MatchScore) -> CGImage? {
            scores.append(score.pointText(.first) + "-" + score.pointText(.second))
            let hasFirst = score.points[.first] > 0
            let hasSecond = score.points[.second] > 0
            let ctx = CGContext(data: nil, width: 80, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.setFillColor(red: hasSecond ? 0 : 1, green: hasSecond && !hasFirst ? 1 : 0, blue: hasFirst ? 1 : 0, alpha: 1)
            ctx?.fill(CGRect(x: 0, y: 0, width: 80, height: 40))
            return ctx?.makeImage()
        }
    }

    @Test func savedAndQuickExportsKeepScoreAndAnalysisOnTheirOwnClocks() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func file(_ name: String) -> URL { dir.appendingPathComponent(name + ".mov") }
        var scenario = VideoTests.shortScenario(view: .side)
        scenario.imageWidth = 640
        scenario.imageHeight = 360
        let player = SyntheticPlayer(scenario: scenario)
        try await DemoSession.renderVideo(player: player, to: file("plain"))
        try await PhoneRecordingTests.addTone(to: file("plain"), seconds: 3, as: file("full"))
        var r = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player), settings: AnalysisSettings())
        // Two manually retained rallies with no classified strokes.
        r.strokes = []
        var body = Skeleton()
        body.set(.rightWrist, Vec2(540, 84), confidence: 1)
        r.timeline = [TimelineFrame(t: 2.7, skeleton: body)]
        let cut = PlayCut(ranges: [0...1, 2...3], smooth: true)
        try await OverlayVideoExporter.export(videoURL: file("full"), report: r, to: file("saved"), options: .playOnly(cut: cut))
        var saved = r
        saved.video.duration = cut.duration
        saved.settings.playBreaks = cut.breaks
        saved.timeline[0].t = 1.4
        try await OverlayVideoExporter.export(videoURL: file("saved"), report: saved, to: file("clean"), options: .playOnly())
        #expect(FileManager.default.contentsEqual(atPath: file("saved").path, andPath: file("clean").path))

        var card = MatchCard()
        card.record(.second, for: 0, position: 0.5)
        card.record(.first, for: 1, position: 0.5)
        let calls = [0: RallyCall(reason: .unreturned, time: 0.2)]
        for quick in [false, true] {
            let movie = file(quick ? "both" : "score")
            let report = quick ? r : saved
            let edit = quick ? cut : nil
            let match = MatchTimeline(card: card, report: report, cut: edit, calls: calls)
            let board = await Board()
            let overlay = OverlayVideoExporter.Scoreboard(match: match) { _, score, _ in board.image(score) }
            let options = OverlayVideoExporter.Options.playOnly(cut: edit, scoreboard: overlay, layers: quick ? [.body] : [])
            try await OverlayVideoExporter.export(videoURL: file(quick ? "full" : "saved"), report: report, to: movie, options: options)
            let scores = await board.scores
            #expect(scores == ["0-0", "0-15", "15-15"])
            let asset = AVURLAsset(url: movie)
            #expect(abs(try await asset.load(.duration).seconds - 1.7) < 0.08)
            let sound = try #require(try await asset.loadTracks(withMediaType: .audio).first)
            #expect(abs(try await sound.load(.timeRange).duration.seconds - 1.7) < 0.1)
            for (time, color) in [(0.3, 0), (0.85, 1), (1.4, 2)] {
                let frame = try await PhoneRecordingTests.shown(movie, at: time)
                try #require(frame.width == 640 && frame.height == 360)
                let at = (330 * frame.width + 40) * 4
                #expect(frame.pixels[at + color] > 190)
                #expect(frame.pixels[at + (color + 1) % 3] < 65)
                if time == 1.4 {
                    let wrist = (84 * frame.width + 540) * 4
                    let orange = Int(frame.pixels[wrist]) - Int(frame.pixels[wrist + 2]) > 100
                    #expect(orange == quick)
                }
            }
        }
        // Neither the intermediate joined movie nor a sidecar should remain.
        let movies = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".mov") }
        #expect(movies.count == 6)
    }

    @Test(arguments: [true, false])
    func joinsThreePoints(withSound: Bool) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let silent = dir.appendingPathComponent("silent.mov"), sound = dir.appendingPathComponent("sound.mov")
        let out = dir.appendingPathComponent("play.mov")
        let times = [1.5, 9.0, 16.5]
        var scenario = SyntheticScenario(strokes: times.map { SyntheticStroke(type: .forehand, contactTime: $0, quality: 0.8, ballSpeed: 26) },
                                         duration: 18, fps: 24, view: .side)
        scenario.imageWidth = 640
        scenario.imageHeight = 360
        try await DemoSession.renderVideo(player: SyntheticPlayer(scenario: scenario), to: silent)
        if withSound { try await PhoneRecordingTests.addTone(to: silent, seconds: 18, as: sound) }
        let cut = PlayCut(report: try report(times, duration: 18), smooth: withSound)
        #expect(cut.parts.count == 3)
        let source = withSound ? sound : silent
        try await cut.export(from: source, to: out)
        let movie = AVURLAsset(url: out)
        #expect(abs(try await movie.load(.duration).seconds - cut.duration) < 0.1)
        #expect(try await movie.loadTracks(withMediaType: .audio).count == (withSound ? 1 : 0))
        #expect(try await movie.loadTracks(withMediaType: .video).count == 1)
        #expect(abs(try await AVURLAsset(url: source).load(.duration).seconds - 18) < 0.1)
    }
}

extension PlayCutTests {
    @Test func gameRequiresServeAndStopsAtRest() throws {
        var r = try report([3, 12, 15, 29, 40], duration: 45)
        r.timeline = []
        for i in r.strokes.indices { r.strokes[i].ballSpeed = 22 }
        r.strokes[1].type = .serve
        r.strokes[4].type = .serve
        let game = PlayCut(report: r, mode: .game)
        try #require(game.parts.count == 2)
        #expect(game.parts[0].contains(12) && game.parts[0].contains(15))
        #expect(!game.parts.contains { $0.contains(3) || $0.contains(29) })
        #expect(game.excluding([0]).parts == [game.parts[1]])
        #expect(game.excluding([0]).overlap == 0)
        #expect(PlayCut(report: r, mode: .training).parts.count == 4)
        r.receiverServes = [27.5]
        let returned = PlayCut(report: r, mode: .game)
        #expect(returned.parts.contains { $0.lowerBound < 27 && $0.contains(29) })
        #expect(!returned.parts.contains { $0.contains(3) })
    }

    @Test func flightBridgesMissedHitsAndKeepsLastReturn() throws {
        var r = try report([3, 12], duration: 22)
        r.strokes[0].type = .serve
        r.strokes[1].ballSpeed = 20
        r.timeline = (0..<660).map { i in
            let t = Double(i) / 30
            let ball = (3...16).contains(t) ? Vec2(300 + 175 * sin(t * 3), 120) : nil
            return TimelineFrame(t: t, skeleton: nil, ball: ball)
        }
        for mode in PlayCut.Mode.allCases {
            let cut = PlayCut(report: r, mode: mode, pacing: .tight)
            try #require(cut.parts.count == 1)
            #expect(cut.parts[0].contains(8) && cut.parts[0].contains(16))
            #expect(cut.parts[0].upperBound < 18)
        }
        r.timeline = []
        let stopped = PlayCut(report: r, mode: .game)
        #expect(!stopped.parts.contains { $0.contains(12) })
    }

    @Test func distinguishesBallCollectionFromAnActiveReturn() throws {
        var r = try report([3], duration: 6)
        r.cameraView = .back
        r.settings.trackBall = true
        r.strokes[0].type = .forehand
        r.strokes[0].metrics = [Metric(key: .legLoad, value: 0.06)]
        r.strokes[0].ballSpeed = nil
        r.strokes[0].peakHandSpeed = 5.9
        r.strokes[0].splitStep = false
        r.strokes[0].shot = nil
        var body = Skeleton()
        body.set(.root, Vec2(300, 330), confidence: 1)
        body.set(.neck, Vec2(300, 230), confidence: 1)
        body.set(.leftAnkle, Vec2(280, 500), confidence: 1)
        body.set(.rightAnkle, Vec2(320, 500), confidence: 1)
        func approach(_ player: Skeleton) -> [TimelineFrame] {
            (0..<180).map { i in
                let t = Double(i) / 30
                let ball = (1.5...3).contains(t) ? Vec2(300 + 220 * (3 - t), 120) : nil
                return TimelineFrame(t: t, skeleton: player, ball: ball)
            }
        }
        r.timeline = approach(body)
        #expect(PlayCut(report: r, mode: .training).parts.isEmpty)
        body.set(.rightAnkle, Vec2(400, 500), confidence: 1)
        r.timeline = approach(body)
        #expect(PlayCut(report: r, mode: .training).parts.count == 1)
    }

    @Test func ignoresSlowBallHandling() throws {
        var r = try report([4, 10, 25], duration: 30)
        r.timeline = []
        r.cameraView = .back
        for i in r.strokes.indices {
            r.strokes[i].ballSpeed = 5
            r.strokes[i].peakHandSpeed = 2
            r.strokes[i].splitStep = false
            r.strokes[i].shot = nil
        }
        #expect(PlayCut(report: r, mode: .training).parts.isEmpty)
        r.strokes[1].type = .serve
        #expect(PlayCut(report: r, mode: .game).parts.count == 1)
    }
}

extension PlayCutTests {
    @Test func detectsOpponentLaunchAndRejectsStaticClutter() throws {
        let player = SyntheticPlayer(scenario: VideoTests.shortScenario(view: .side))
        var scan = SyntheticScan.make(player: player)
        let camera = CourtCamera(position: Vec3(0, 2, -6), yaw: 0, pitch: 0.13, roll: 0, focal: 700, width: 960, height: 540)
        let r = try report([2.3], duration: 3)
        let trajectory = scan.times.map { t -> [BallCandidate] in
            guard (0.92...1.3).contains(t) else { return [] }
            let q = camera.project(Vec3(-1.5 + (t - 1) * 4, 2.7 - (t - 1) * 4, CourtModel.length))!
            return [BallCandidate(position: q, radius: 2, score: 0.6)]
        }
        let timeline = scan.times.map { t in TimelineFrame(t: t, skeleton: nil, ball: t > 1.8 ? camera.project(Vec3(2, 0, 4)) : nil) }
        scan.ballCandidates = trajectory
        func launches(_ shots: [StrokeResult]) -> [Double] {
            RallyDetector.receiverServes(scan: scan, court: camera, strokes: shots, timeline: timeline, factor: 1)
        }
        #expect(launches(r.strokes).count == 1)
        scan.sounds = []
        #expect(launches([]).isEmpty)
        let bounce = BallEvent(kind: .bounce, time: 1.7, position: .zero, courtPosition: Vec2(2, 7))
        let silent = RallyDetector.receiverServes(scan: scan, court: camera, strokes: [], timeline: timeline,
                                                   factor: 1, events: [bounce])
        #expect(silent.count == 1)
        // Evidence from different clips must not form a serve.
        #expect(RallyDetector.receiverServes(scan: scan, court: camera, strokes: [], timeline: timeline,
                                             factor: 1, events: [bounce], breaks: [1.4]).isEmpty)
        var game = r
        game.receiverServes = silent
        game.strokes = []
        game.timeline = []
        game.ballEvents = [bounce]
        #expect(PlayCut(report: game, mode: .game).parts.count == 1)
        scan.sounds = [SoundPeak(time: 1, strength: 3)]
        #expect(launches([]).count == 1)
        scan.ballCandidates = Array(repeating: trajectory.first { !$0.isEmpty }!, count: trajectory.count)
        #expect(launches(r.strokes).isEmpty && launches([]).isEmpty)
    }
}
