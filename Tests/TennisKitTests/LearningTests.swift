import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import TennisKit

/// Learning from somebody who plays well: what they do differently, and the film that is cut from their videos.
@Suite("Learning from others") struct LearningTests {

    // MARK: What they do differently

    /// Strokes that all have the same quality, seen from behind.
    static func strokes(quality: Double, height: Double = 1.8) throws -> [StrokeResult] {
        var s = SyntheticScenario(strokes: [SyntheticStroke(type: .forehand, contactTime: 2, quality: quality), SyntheticStroke(type: .backhand, contactTime: 5, quality: quality),
                                            SyntheticStroke(type: .forehand, contactTime: 8, quality: quality), SyntheticStroke(type: .forehand, contactTime: 11, quality: quality)],
                                  duration: 13, fps: 60, view: .back)
        s.heightMeters = height
        let (_, report) = try SyntheticAnalysisTests.analyze(s)
        #expect(report.strokes.map(\.type) == [.forehand, .backhand, .forehand, .forehand])
        return report.strokes
    }

    @Test func differences() throws {
        let mine = try Self.strokes(quality: 0.25), theirs = try Self.strokes(quality: 1, height: 1.95)
        let c = ModelComparison(.forehand, mine: mine, theirs: theirs)
        let turn = try #require(c.rows.first { $0.key == .shoulderTurn }), gap = try #require(turn.gap)
        #expect(gap < -0.35, "the shoulders turn by \(turn.mine?.value ?? .nan)° and by \(turn.theirs?.value ?? .nan)°")
        #expect(turn.advice?.contains("shoulders") == true)
        // The averages leave out the backhand.
        let own = mine.filter { $0.type == .forehand }.compactMap { $0.metric(.shoulderTurn)?.value }.sorted()
        #expect(turn.mine?.value == own[1])
        // In the order in which it happens: nothing about the finish before the contact.
        let order = c.rows.map { KeyMoment.Kind.allCases.firstIndex(of: $0.key.moment(in: .forehand))! }
        #expect(order == order.sorted())
        #expect(!c.rows.contains { $0.key == .handSpeed || $0.key == .ballSpeed })
        let lessons = c.lessons(limit: 3)
        #expect((1...3).contains(lessons.count) && lessons.allSatisfy { $0.advice != nil && $0.gap != nil })
        #expect(Set(lessons.map(\.advice)).count == lessons.count)
        #expect(lessons == Array(c.lessons(limit: 99).prefix(3)))
    }

    /// Off target there is always something to copy from whoever meets it, however wide the target is; on target only
    /// a big difference is worth a word, and the smaller ones are told without advice.
    @Test func whatToCopy() throws {
        func stroke(_ id: Int, _ values: [MetricKey: Double]) -> StrokeResult {
            let a = QualityScorer.assess(type: .backhand, values: values, view: .back)
            return StrokeResult(id: id, type: .backhand, typeConfidence: 1, startTime: 0, backswingEndTime: 0.5, contactTime: 1, endTime: 1.4, contactFrame: 30, detectedTime: 1,
                                peakHandSpeed: 9, metrics: a.metrics, score: a.score, categoryScores: a.categories, tips: a.tips, measuredShare: a.measuredShare)
        }
        let mine = [stroke(1, [.swingLowToHigh: 0.16, .shoulderTurn: 95, .contactHeight: 0.72, .headStability: 0.03])]
        let theirs = [stroke(1, [.swingLowToHigh: 0.35, .shoulderTurn: 105, .contactHeight: 0.55, .headStability: 0.03])]
        let c = ModelComparison(.backhand, mine: mine, theirs: theirs)
        #expect(c.lessons(limit: 3).map(\.key) == [.swingLowToHigh], "\(c.rows.map { "\($0.key) \($0.gap ?? 0) \($0.advice ?? "-")" })")
        #expect(c.differences(limit: 3).map(\.key) == [.contactHeight])
        // The other way round they have nothing to learn, but the difference is the same.
        let other = ModelComparison(.backhand, mine: theirs, theirs: mine)
        #expect(other.lessons(limit: 3).isEmpty && other.differences(limit: 3).map(\.key) == [.contactHeight])
    }

    /// Next to oneself there is nothing to copy, and somebody taller who moves the same way isn't different either.
    @Test func noDifference() throws {
        let mine = try Self.strokes(quality: 0.7)
        #expect(ModelComparison(.forehand, mine: mine, theirs: mine).lessons(limit: 9).isEmpty)
        let tall = ModelComparison(.forehand, mine: mine, theirs: try Self.strokes(quality: 0.7, height: 1.95))
        #expect(tall.lessons(limit: 9).isEmpty, "\(tall.lessons(limit: 9).map { "\($0.key) \($0.gap ?? 0)" })")
    }

    @Test func onlyOneOfThem() throws {
        let theirs = try Self.strokes(quality: 0.9)
        let c = ModelComparison(.forehand, mine: [], theirs: theirs)
        #expect(!c.rows.isEmpty && c.rows.allSatisfy { $0.mine == nil && $0.theirs != nil && $0.gap == nil && $0.advice == nil })
        #expect(c.lessons(limit: 3).isEmpty)
        #expect(ModelComparison(.serve, mine: theirs, theirs: theirs).rows.isEmpty)
    }

    @Test func averages() throws {
        var strokes = try Self.strokes(quality: 0.8).filter { $0.type == .forehand }
        let turns = [80.0, 90, 20]
        for i in strokes.indices {
            // (The turn is not told in every stroke.)
            if strokes[i].metric(.shoulderTurn) == nil { strokes[i].metrics.append(Metric(key: .shoulderTurn, value: 0)) }
            let k = try #require(strokes[i].metrics.firstIndex { $0.key == .shoulderTurn })
            strokes[i].metrics[k].value = turns[i]
            strokes[i].metrics[k].reliability = 0.8
        }
        // One wrong measurement of three doesn't count, and a value that could hardly be seen is left out.
        #expect(ModelComparison.average(.shoulderTurn, of: strokes)?.value == 80)
        let two = try #require(ModelComparison.average(.shoulderTurn, of: Array(strokes.prefix(2))))
        #expect(abs(two.value - 85) < 1e-9 && (two.score ?? 0) > 95)
        let k = try #require(strokes[2].metrics.firstIndex { $0.key == .shoulderTurn })
        strokes[2].metrics[k].reliability = 0.2
        #expect(ModelComparison.average(.shoulderTurn, of: Array(strokes.suffix(1))) == nil)
        #expect(ModelComparison.average(.shoulderTurn, of: []) == nil)
    }

    // MARK: The film

    @Test func lesson() throws {
        let (_, rally) = try SyntheticAnalysisTests.analyze(.demoRally(view: .sideBack)), (_, serves) = try SyntheticAnalysisTests.analyze(.servePractice(view: .side))
        let clips = [rally, serves], film = Film.lesson(clips, strokesOfAKind: 2)
        #expect(film.chapters.first?.title == "At full speed" && film.chapters.first?.type == nil)
        let kinds = Set((rally.strokes + serves.strokes).map(\.type))
        #expect(Set(film.chapters.compactMap(\.type)) == kinds && film.chapters.count == kinds.count + 1)
        // One part after the other, without gaps.
        var at = 0.0
        for (i, p) in film.parts.enumerated() {
            #expect(p.id == i && abs(p.start - at) < 1e-9 && p.length > 0)
            #expect(p.from >= 0 && p.to <= clips[p.clip].video.duration)
            at = p.end
        }
        #expect(abs(film.duration - at) < 1e-9)
        for c in film.chapters { #expect(film.chapter(at: c.start)?.id == c.id && film.part(at: c.start)?.chapter == c.id) }
        #expect(film.chapter(at: film.duration + 5)?.id == film.chapters.last?.id && film.part(at: film.duration + 5)?.id == film.parts.last?.id)

        for c in film.chapters {
            let parts = film.parts.filter { $0.chapter == c.id }
            guard let type = c.type else {
                // Both videos, as fast as they were filmed.
                #expect(parts.map(\.clip) == [0, 1] && parts.allSatisfy { abs($0.length - ($0.to - $0.from)) < 1e-9 && $0.crop == nil })
                continue
            }
            struct Key: Hashable { var clip: Int, stroke: Int }
            let shown = Dictionary(grouping: parts) { Key(clip: $0.clip, stroke: $0.stroke ?? -1) }
            #expect(shown.count == min(2, (rally.strokes + serves.strokes).filter { $0.type == type }.count))
            for (key, parts) in shown {
                let stroke = try #require(clips[key.clip].strokes.first { $0.id == key.stroke })
                #expect(stroke.type == type)
                // Every key moment stands still once, long enough to read, on the picture that belongs to it.
                // Except for the hit, that may be one right next to it that shows more of what was measured.
                let stills = parts.filter(\.isStill)
                #expect(stills.compactMap(\.moment) == stroke.keyMoments.sorted { $0.time < $1.time }.map(\.kind).filter { $0 != .start })
                for p in stills {
                    let time = try #require(stroke.keyMoments.first { $0.kind == p.moment }?.time)
                    #expect(abs(p.from - time) < (p.moment == .contact ? 0.02 : 0.095) && p.length >= 2.4 && p.text?.isEmpty == false)
                    #expect(p.videoTime(at: p.start + 0.7 * p.length) == p.from)
                    // What is said is shown on the body as far as this picture can show it, one after the other.
                    let marks = p.facts.compactMap(\.mark), report = clips[key.clip]
                    let there = try #require(report.timeline.first { $0.t == p.from }), root = try #require(there.skeleton?.rootPoint), shown = p.crop ?? CGRect(origin: .zero, size: report.video.displaySize)
                    #expect(marks.count >= Film.facts(stroke, p.moment!, of: report, at: time, speed: .kmh).filter { $0.mark != nil }.count)
                    // The words go where the player isn't.
                    let place = try #require(p.place)
                    #expect(abs(shown.minX + place * shown.width - root.x) < 0.01 && (0...1).contains(place))
                    #expect(marks.allSatisfy { k in report.highlight(k, of: stroke, at: p.from) != nil && p.facts.contains { $0.text.hasPrefix(stroke.metric(k)?.name ?? "?") } })
                    #expect(p.mark(at: p.start) == marks.first && p.mark(at: p.end - 0.01) == marks.last && p.length >= 1.8 * Double(marks.count))
                }
                #expect(parts.allSatisfy { $0.isStill || $0.facts.isEmpty && $0.mark(at: $0.start) == nil })
                // In between it runs four times slower, and nothing is shown twice or left out.
                for p in parts where !p.isStill { #expect(abs(p.length - 4 * (p.to - p.from)) < 1e-6) }
                for (a, b) in zip(parts, parts.dropFirst()) { #expect(b.from == a.to) }
                // Close up, in the shape of the whole picture and inside of it.
                let size = clips[key.clip].video.displaySize
                for p in parts {
                    guard let crop = p.crop else { continue }
                    #expect(CGRect(origin: .zero, size: size).insetBy(dx: -0.5, dy: -0.5).contains(crop))
                    #expect(abs(crop.width / crop.height - size.width / size.height) < 0.01)
                }
            }
        }
        let contact = try #require(film.parts.first { $0.moment == .contact })
        #expect(film.parts.contains { !$0.facts.compactMap(\.mark).isEmpty })
        #expect(contact.facts.contains { $0.text.hasPrefix("Ball ") } || clips[contact.clip].strokes.first { $0.id == contact.stroke }?.ballSpeedText(.kmh) == nil)
        #expect(Film.lesson([]).parts.isEmpty && Film.lesson([]).duration == 0 && Film.lesson([]).part(at: 0) == nil)
    }

    /// A video that is slow motion already: at full speed it is played faster, and it isn't slowed down twice.
    @Test func slowMotionVideos() throws {
        var (_, report) = try SyntheticAnalysisTests.analyze(.demoRally(view: .side))
        report.settings.slowMotionFactor = 4
        let film = Film.lesson([report])
        let whole = try #require(film.parts.first), slow = try #require(film.parts.first { $0.stroke != nil && !$0.isStill })
        #expect(abs(whole.length - (whole.to - whole.from) / 4) < 1e-9)
        #expect(abs(slow.length - (slow.to - slow.from)) < 1e-9)
    }

    /// Ten bars, black or white, say which picture of the video it is.
    static func numberedVideo(_ count: Int, rate: Int32, first: Int = 0, to url: URL) async throws {
        let w = 320, h = 180, writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes:
            [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        writer.add(input)
        guard writer.startWriting() else { throw try #require(writer.error) }
        writer.startSession(atSourceTime: .zero)
        for i in 0..<count {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
            let pb = try #require(made)
            CVPixelBufferLockBaseAddress(pb, [])
            let base = try #require(CVPixelBufferGetBaseAddress(pb)), row = CVPixelBufferGetBytesPerRow(pb)
            for y in 0..<h {
                let line = (base + y * row).assumingMemoryBound(to: UInt8.self)
                for x in 0..<w {
                    let v: UInt8 = (first + i) >> (x / 32) & 1 == 1 ? 235 : 20
                    line[4 * x] = v; line[4 * x + 1] = v; line[4 * x + 2] = v; line[4 * x + 3] = 255
                }
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            #expect(adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: rate)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
    }

    static func number(in image: CGImage) -> Int {
        var grey = [UInt8](repeating: 0, count: 320 * 180)
        let ctx = CGContext(data: &grey, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 320, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 320, height: 180))
        return (0..<10).reduce(0) { $0 | (grey[90 * 320 + 32 * $1 + 16] > 128 ? 1 << $1 : 0) }
    }

    /// What the player shows at a moment of the film is the picture that the analysis is drawn for.
    @Test(.timeLimit(.minutes(1))) func showsTheRightPictures() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tenniskit-film-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.mov"), b = dir.appendingPathComponent("b.mov")
        try await Self.numberedVideo(120, rate: 30, to: a)
        try await Self.numberedVideo(150, rate: 60, first: 512, to: b)

        var film = Film()
        film.begin(chapter: "All")
        film.add(clip: 0, from: 0.2, to: 3.2, length: 3)                              // As fast as filmed,
        film.add(clip: 1, from: 0.5, to: 1.0, length: 2)                              // four times slower,
        film.add(clip: 1, from: 1.0, to: 1.0, length: 2.5)                            // standing still,
        film.add(clip: 1, from: 1.0, to: 1.0 + 7.0 / 60, length: 4 * 7.0 / 60)        // going on,
        film.add(clip: 0, from: 2.0, to: 2.0, length: 3)                              // the last picture of a stroke in another video,
        film.add(clip: 0, from: 3.0, to: 3.99, length: 0.5)                           // and faster than filmed, up to the end.
        film.add(clip: 0, from: 1, to: 1, length: 0)                                  // Nothing at all.
        #expect(film.parts.count == 6)
        let composition = try await film.composition(of: [a, b])
        let length = try await composition.load(.duration)
        #expect(abs(length.seconds - film.duration) < 0.02, "\(length.seconds) s instead of \(film.duration) s")

        let pictures = AVAssetImageGenerator(asset: composition)
        pictures.requestedTimeToleranceBefore = .zero
        pictures.requestedTimeToleranceAfter = .zero
        for p in film.parts {
            for share in [0.03, 0.3, 0.52, 0.8, 0.97] {
                let t = p.start + share * p.length, rate = p.clip == 0 ? 30.0 : 60, wanted = p.videoTime(at: t) * rate
                let (image, _) = try await pictures.image(at: CMTime(seconds: t, preferredTimescale: 60_000))
                let shown = Self.number(in: image) - (p.clip == 0 ? 0 : 512)
                if p.isStill {
                    #expect(shown == Int(wanted.rounded()), "part \(p.id) at \(share)")
                } else {
                    #expect(abs(Double(shown) + 0.5 - wanted) < 1.1, "part \(p.id) at \(share): picture \(shown) instead of \(wanted)")
                }
            }
        }
    }

    // MARK: The videos that come with the app

    /// Somebody looked up every stroke in them, picture by picture: exactly these count, at exactly these moments.
    @Test func knownStrokes() throws {
        let player = SyntheticPlayer(scenario: .demoRally(view: .side, handedness: .right)), scan = SyntheticScan.make(player: player)
        let truth = player.scenario.strokes
        var settings = AnalysisSettings()
        settings.knownStrokes = [.init(time: truth[0].contactTime + 0.05, type: .forehand), .init(time: truth[1].contactTime - 0.1, type: .backhandVolley),
                                 .init(time: truth[3].contactTime, type: .backhand), .init(time: truth[4].contactTime + 1.5, type: .forehand)]
        let report = try AnalysisPipeline.analyze(scan: scan, settings: settings)
        #expect(report.strokes.map(\.type) == [.forehand, .backhandVolley, .backhand])
        for (found, known) in zip(report.strokes, settings.knownStrokes!) {
            #expect(abs(found.contactTime - known.time) <= 0.5 / 60 + 1e-6, "\(found.contactTime) instead of \(known.time)")
            #expect(found.typeConfidence == 1 && !found.typeEditedByUser)
            #expect(found.startTime <= found.backswingEndTime && found.backswingEndTime < found.contactTime && found.contactTime < found.endTime)
        }
        #expect(!report.settings.hasReadTurns && report.strokes.allSatisfy { $0.metrics.allSatisfy { $0.sight?.isRead == nil } })

        // How far the body turns, as read from the pictures, counts more than what is measured in them; the rest stays as it was.
        let hit = truth[0].contactTime + 0.05
        settings.knownStrokes![0].turn = .init(time: hit - 0.4, shoulders: 117, hips: 88)
        let read = try AnalysisPipeline.analyze(scan: scan, settings: settings)
        #expect(read.settings.hasReadTurns && read.strokes.map(\.type) == report.strokes.map(\.type))
        for (key, value) in [(MetricKey.shoulderTurn, 117.0), (.hipTurn, 88), (.hipShoulderSeparation, 29)] {
            let m = try #require(read.strokes[0].metric(key)), s = try #require(m.sight)
            #expect(m.value == value && s.isRead == true && abs(s.time - (hit - 0.4)) < 0.02 && (10...15).contains(s.error ?? 0))
        }
        let others: (StrokeResult) -> [Metric] = { $0.metrics.filter { ![.shoulderTurn, .hipTurn, .hipShoulderSeparation].contains($0.key) } }
        #expect(others(read.strokes[0]) == others(report.strokes[0]) && read.strokes[1].metrics == report.strokes[1].metrics && read.strokes[2].metrics == report.strokes[2].metrics)
    }

    @Test func descriptionOfAClip() throws {
        let json = """
        {"id": "6F1B2C3D-0000-4000-8000-0000000000AB", "title": "A practice point", "player": "Novak Djokovic", "date": "2012-09-04",
         "video": "video.mp4", "heightCm": 188, "hand": "right", "view": "sideBack", "content": "rally", "playerPlace": [640.5, 300], "playerTime": 1.5,
         "strokes": [{"time": 3.21, "type": "backhand", "turn": {"time": 2.9, "shoulders": 105, "hips": 80}}, {"time": 6.5, "type": "forehand", "isUnclear": true}], "ball": false,
         "fieldOfView": 15.9,
         "credit": {"title": "Point", "author": "Somebody", "license": "CC BY-SA 2.0", "licenseURL": "https://creativecommons.org/licenses/by-sa/2.0/", "changes": "Converted."}}
        """
        let clip = try JSONDecoder().decode(ReferenceClip.self, from: Data(json.utf8)), s = clip.settings
        #expect(s.playerHeightCm == 188 && s.handedness == .right && s.cameraView == .sideBack && s.content == .rally)
        #expect(s.playerHint == Vec2(640.5, 300) && s.playerHintTime == 1.5)
        #expect(s.knownStrokes == [.init(time: 3.21, type: .backhand, turn: .init(time: 2.9, shoulders: 105, hips: 80)), .init(time: 6.5, type: .forehand, isUnclear: true)] && s.strokeTypeOverrides.isEmpty)
        #expect(!s.trackBall && s.lensFieldOfViewDegrees == 15.9 && s.hasReadTurns)
        let day = try #require(clip.recordedAt)
        #expect(Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: day) == DateComponents(year: 2012, month: 9, day: 4))
        #expect(clip.credit?.source == nil && clip.credit?.license == "CC BY-SA 2.0")
        #expect(try JSONDecoder().decode(ReferenceClip.self, from: JSONEncoder().encode(clip)) == clip)

        // Every folder with such a file, in the order of the names; anything else is skipped.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tenniskit-clips-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["2-second", "1-first", "0-empty"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try Data(json.utf8).write(to: root.appendingPathComponent("2-second/clip.json"))
        try Data(json.replacingOccurrences(of: "A practice point", with: "Earlier").utf8).write(to: root.appendingPathComponent("1-first/clip.json"))
        try Data("not a clip".utf8).write(to: root.appendingPathComponent("0-empty/clip.json"))
        #expect(ReferenceClip.all(in: root).map(\.clip.title) == ["Earlier", "A practice point"])
        #expect(ReferenceClip.all(in: root.appendingPathComponent("missing")).isEmpty)
    }
}
