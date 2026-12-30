import Testing
import Foundation
@testable import TennisKit

/// How far the body turns before the swing, when the ball was hit going by the sound, and what is said about things that can't be
/// measured.
@Suite("Body turn, sound of the hit, and what is missing")
struct TurnTests {

    /// Forehands and backhands of a player who turns as far as good players do: sideways, and beyond that.
    static func scenario(forehand: Double = 105, backhand: Double = 130, fps: Double = 30, hand: Side = .right) -> SyntheticScenario {
        let strokes = (0..<6).map { i in
            let type: StrokeType = i % 2 == 0 ? .forehand : .backhand
            return SyntheticStroke(type: type, contactTime: 3 + 3.2 * Double(i), quality: 0.9, splitStep: i < 3, turn: type == .forehand ? forehand : backhand)
        }
        var out = SyntheticScenario(strokes: strokes, duration: 21.5)
        out.fps = fps; out.handedness = hand; out.imageWidth = 1920; out.imageHeight = 1080
        return out
    }

    static func player(_ scenario: SyntheticScenario, from place: Vec3) -> SyntheticPlayer {
        SyntheticPlayer(scenario: scenario, camera: FilmingTests.simulated(place.x, place.y, place.z), baseYaw: 0, basePosition: .zero, isOpponent: false)
    }

    static func settings(_ player: SyntheticPlayer) -> AnalysisSettings { PlayerReturnTests.settings(player) }

    static func stroke(_ id: Int, _ type: StrokeType, _ metrics: [Metric]) -> StrokeResult {
        StrokeResult(id: id, type: type, typeConfidence: 1, startTime: 0, backswingEndTime: 0.5, contactTime: 1, endTime: 1.4, contactFrame: 30, peakHandSpeed: 9,
                     metrics: metrics, score: 90, categoryScores: [], tips: [])
    }

    /// The largest turn before a hit, degrees.
    static func most(_ player: SyntheticPlayer, _ s: SyntheticStroke, _ left: Joint = .leftShoulder, _ right: Joint = .rightShoulder) -> Double {
        let way = (s.type == .backhand ? -1.0 : 1) * (player.scenario.handedness == .right ? 1 : -1)
        return stride(from: s.contactTime - 1, through: s.contactTime, by: 0.01).map { way * FilmingTests.turn(player, left, right, $0) }.max() ?? 0
    }

    // MARK: The turn

    /// From the side 40° and 140° look equally wide: this is where the advice to turn more came from although the back faced the camera.
    @Test("A back turned past the camera is measured as such", arguments: [Vec3(9, 1.5, 0.3), Vec3(-9, 1.5, 0.3), Vec3(8, 1.6, -3), Vec3(6, 1.8, -6), Vec3(0, 1.8, -6.5)], [Side.right, .left])
    func beyondTheCamera(place: Vec3, hand: Side) throws {
        let player = Self.player(Self.scenario(hand: hand), from: place)
        let report = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player, court: true), settings: Self.settings(player))
        for s in player.scenario.strokes {
            let found = try #require(SyntheticAnalysisTests.match(s, in: report)), truth = Self.most(player, s)
            let shoulders = try #require(found.metric(.shoulderTurn), "\(s.type) at \(s.contactTime): \(found.unmeasured ?? [])")
            #expect(abs(shoulders.value - truth) < 20, "\(s.type) at \(s.contactTime): \(shoulders.value)° instead of \(truth)°")
            #expect(shoulders.tip == nil, "nobody who turns this far is told to turn more")
            #expect(found.metric(.hipTurn) != nil)
        }
    }

    /// Without close looks (no video any more) very different turns may be possible. Then the value says how uncertain it is, or
    /// there is none.
    @Test("Without close looks nobody is told to turn more by mistake", arguments: [Vec3(9, 1.5, 0.3), Vec3(-9, 1.5, 0.3), Vec3(8, 1.6, -3)])
    func withoutLooks(place: Vec3) throws {
        let player = Self.player(Self.scenario(), from: place)
        let report = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player, court: true, looks: false), settings: Self.settings(player))
        for s in player.scenario.strokes {
            let found = try #require(SyntheticAnalysisTests.match(s, in: report))
            guard let m = found.metric(.shoulderTurn) else {
                #expect(found.unmeasured?.contains { $0.key == .shoulderTurn && $0.reason == .unsure } == true)
                continue
            }
            #expect(m.tip == nil, "\(s.type) at \(s.contactTime): \(m.value)°")
            #expect(abs(m.value - Self.most(player, s)) < max(25, 2.5 * (m.sight?.error ?? 0)), "\(s.type) at \(s.contactTime): \(m.value)° ± \(m.sight?.error ?? 0)")
        }
    }

    @Test("Who hardly turns is told so", arguments: [Vec3(9, 1.5, 0.3), Vec3(6, 1.8, -6), Vec3(0, 1.8, -6.5)])
    func tooLittle(place: Vec3) throws {
        let player = Self.player(Self.scenario(forehand: 40, backhand: 40), from: place)
        let report = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player, court: true), settings: Self.settings(player))
        let points = QualityScorer.focusPoints(report.strokes, limit: 10)
        #expect(points.contains { $0.key == .shoulderTurn }, "\(points.map(\.key)), measured \(report.strokes.map { $0.metric(.shoulderTurn)?.value ?? .nan })")
    }

    /// Averages hide it when a few strokes are far off among many good ones.
    @Test("What goes wrong in some strokes only is told, with how often")
    func lapses() throws {
        func strokes(_ leans: [Double], type: StrokeType = .backhand, from id: Int = 1) -> [StrokeResult] {
            leans.enumerated().map { i, lean in Self.stroke(id + i, type, QualityScorer.assess(type: type, values: [.trunkTilt: lean, .kneeFlexion: 125], view: .side).metrics) }
        }
        let good = [Double](repeating: 8, count: 16)
        let found = QualityScorer.workPoints(strokes(good + [36, 33, 40, 35]), limit: 4), lean = try #require(found.first)
        #expect(found.count == 1 && lean.key == .trunkTilt && lean.times == 4 && lean.measured == 20 && lean.scope == "In 4 of 20 backhands")
        #expect(abs(lean.average - 35.5) < 1e-9 && lean.example == 19 && lean.score < 70, "it is about the strokes that are off")
        #expect(QualityScorer.focusPoints(strokes(good + [36, 33, 40, 35]), limit: 4).isEmpty)
        // One in twenty can happen to anybody.
        #expect(QualityScorer.workPoints(strokes(good + [8, 8, 8, 40]), limit: 4).isEmpty)
        // What is off on the whole isn't told a second time.
        let always = QualityScorer.workPoints(strokes([36, 33, 40, 35, 8]), limit: 4)
        #expect(always.count == 1 && always[0].times == nil && always[0].scope == "Backhands, on average")
        // The same advice for two kinds of strokes is said once, for the one that needs it more.
        let both = QualityScorer.workPoints(strokes(good + [36, 33, 40, 35]) + strokes(good + [36, 33], type: .forehand, from: 30), limit: 4)
        #expect(both.count == 1 && both[0].type == .backhand)
    }

    /// What was measured on professionals and good players in studies has to be on target here.
    @Test("The targets of the turn agree with studies", arguments: [
        (StrokeType.forehand, 106.0, 83.0), (.forehand, 96, 73), (.backhand, 79.5, 58), (.backhand, 87.2, 68.8), (.backhand, 117.2, 90.1), (.backhand, 120.9, 88.5)])
    func studies(type: StrokeType, shoulders: Double, hips: Double) {
        let found = QualityScorer.assess(type: type, values: [.shoulderTurn: shoulders, .hipTurn: hips, .hipShoulderSeparation: shoulders - hips], view: .side)
        #expect(found.metrics.count == 3 && found.score > 95)
        for m in found.metrics where m.key != .hipShoulderSeparation { #expect(m.isOnTarget(height: 1.8) == true, "\(m.key) \(m.value)") }
    }

    @Test("The angle between shoulders and hips is shown, but doesn't count")
    func separation() throws {
        let values: [MetricKey: Double] = [.shoulderTurn: 100, .hipTurn: 98]
        var more = values
        more[.hipShoulderSeparation] = 2
        let without = QualityScorer.assess(type: .forehand, values: values, view: .side), with = QualityScorer.assess(type: .forehand, values: more, view: .side)
        #expect(without.score == with.score && with.tips.isEmpty)
        #expect(try #require(with.metrics.first { $0.key == .hipShoulderSeparation }).score == nil)
        #expect(without.unmeasured.contains { $0.key == .hipShoulderSeparation }, "it is said when it couldn't be measured")
        // The average of several strokes is told in comparisons.
        let strokes = (1...3).map { Self.stroke($0, .forehand, with.metrics) }
        #expect(ModelComparison.average(.hipShoulderSeparation, of: strokes)?.value == 2)
    }

    @Test("Close looks are wanted before every hit once, and kept")
    func subjects() throws {
        let player = Self.player(Self.scenario(), from: Vec3(9, 1.5, 0.3))
        let report = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player, court: true, looks: false), settings: Self.settings(player))
        let jobs = AnalysisPipeline.subjects(report, seen: [])
        #expect(jobs.count == 6)
        for (job, stroke) in zip(jobs, report.strokes) {
            #expect((11...15).contains(job.count), "\(job.count)")
            #expect(job.allSatisfy { $0.time > stroke.contactTime - 1.05 && $0.time < stroke.contactTime + 0.1 })
            #expect(job.contains { $0.isMirrored } && job.contains { !$0.isMirrored })
        }
        #expect(AnalysisPipeline.subjects(report, seen: Set(jobs.flatMap { $0.map(\.frame) })).isEmpty)
        // The same with the hits found a picture later.
        var later = report
        for i in later.strokes.indices { later.strokes[i].contactTime += 0.02 }
        #expect(AnalysisPipeline.subjects(later, seen: Set(jobs.flatMap { $0.map(\.frame) })).flatMap { $0 }.count <= 6)
    }

    /// Both hands are on one racket. In the fast part of the swing only one of them is told apart.
    @Test("A hand lost on a two-handed stroke stays beside the other one", arguments: [true, false])
    func joinedHands(together: Bool) {
        let left = Joint.leftWrist.rawValue, right = Joint.rightWrist.rawValue, n = 30, swing = 12...17
        var x = [[Double]](repeating: [Double](repeating: .nan, count: n), count: Joint.count), y = x
        var confidence = [[Float]](repeating: [Float](repeating: 0, count: n), count: Joint.count)
        // Taken back, fast through the hit, and on; the other hand is beside it, or goes its own way afterwards.
        func hand(_ f: Int) -> Double { f < 12 ? 100 : f > 17 ? 400 : 100 + 300 * pow(Double(f - 11) / 7, 2) }
        for f in 0..<n {
            x[left][f] = hand(f); y[left][f] = 200; confidence[left][f] = 0.9
            guard !swing.contains(f) else { continue }
            x[right][f] = hand(f) + (together || f < 12 ? 10 : 150); y[right][f] = 206; confidence[right][f] = 0.9
        }
        PoseSeries.joinHands(&x, &y, &confidence, parts: [0..<n], longest: 12, near: 60)
        for f in swing {
            if together { #expect(abs(x[right][f] - hand(f) - 10) < 1e-6 && abs(y[right][f] - 206) < 1e-6 && confidence[right][f] > 0.4) } else { #expect(x[right][f].isNaN) }
        }
    }

    /// A back seems to be turned further from the camera than it is, a chest doesn't.
    @Test("What close looks usually show")
    func usualLooks() {
        #expect(BodyLook.seen(20) > 35 && BodyLook.seen(20) < 40 && BodyLook.seen(-20) == -BodyLook.seen(20))
        #expect(BodyLook.seen(150) == 150 && abs(BodyLook.seen(89.9) - 89.9) < 0.1)
    }

    @Test("Without the video there is a result all the same")
    func noVideo() async throws {
        let player = Self.player(Self.scenario(), from: Vec3(6, 1.8, -6)), scan = SyntheticScan.make(player: player, court: true, looks: false)
        let done = try await AnalysisPipeline.complete(scan, url: URL(fileURLWithPath: "/nowhere/video.mov"), settings: Self.settings(player))
        #expect(done.report.strokes.count == 6)
        #expect(done.scan.sounds == nil && done.scan.looks == nil, "to be tried again once the video is back")
    }

    // MARK: The sound of the hit

    /// Quiet noise with cracks in it, as a microphone records them.
    static func recording(_ cracks: [(time: Double, loudness: Double)], length: Double, rate: Double = 48_000, hum: Double = 0) -> [Float] {
        var rng = SeededRandom(seed: 5)
        var samples = (0..<Int(length * rate)).map { i in Float(0.002 * rng.gaussian() + hum * sin(2 * .pi * 180 * Double(i) / rate)) }
        for c in cracks {
            let first = Int(c.time * rate)
            for k in 0..<Int(0.012 * rate) where samples.indices.contains(first + k) {
                let t = Double(k) / rate
                samples[first + k] += Float(c.loudness * exp(-t / 0.003) * sin(2 * .pi * 3200 * t + 0.4))
            }
        }
        return samples
    }

    @Test("Cracks are heard to the hundredth of a second, voices and wind are not")
    func peaks() {
        let cracks = [(time: 1.234, loudness: 0.2), (time: 2.5, loudness: 0.05), (time: 4.02, loudness: 0.4)]
        let found = HitSound.peaks(in: Self.recording(cracks, length: 6, hum: 0.1), rate: 48_000).filter { $0.strength >= 1.4 }
        #expect(found.count == 3, "\(found)")
        for (a, b) in zip(found, cracks) { #expect(abs(a.time - b.time) < 0.006) }
        #expect(HitSound.peaks(in: Self.recording([], length: 5, hum: 0.2), rate: 48_000).allSatisfy { $0.strength < 1.4 })
        #expect(HitSound.peaks(in: [Float](repeating: 0, count: 200_000), rate: 48_000).isEmpty)
        #expect(HitSound.peaks(in: [], rate: 48_000).isEmpty)
    }

    @Test("The crack that belongs to a swing")
    func whichSound() {
        func hit(_ peaks: [(Double, Double)], near guess: Double = 10) -> Double? { HitSound.contact(near: guess, delay: 0.05, in: peaks.map { SoundPeak(time: $0.0, strength: $0.1) }) }
        #expect(hit([]) == nil)
        #expect(hit([(10.07, 1.2)]) == nil, "too faint")
        #expect(hit([(9.7, 4), (10.6, 4)]) == nil, "too far away")
        #expect(abs((hit([(10.17, 3), (10.02, 1.5)]) ?? 0) - 10.12) < 1e-9, "the loud one")
        // Taken just as it bounced: first the ground, then the racket.
        #expect(abs((hit([(10.05, 3), (10.12, 2.9)]) ?? 0) - 10.07) < 1e-9)
        #expect(abs((hit([(10.05, 3), (10.12, 1.6)]) ?? 0) - 10) < 1e-9, "an echo is fainter")
    }

    /// Blurred hands around the hit, no ball, few pictures: only the sound tells the moment.
    @Test("The sound tells when the ball was hit")
    func contactBySound() throws {
        let place = Vec3(9, 1.5, 0.3), player = Self.player(Self.scenario(fps: 24), from: place)
        var scan = SyntheticScan.make(player: player, ballCandidates: false, court: true)
        for (i, t) in scan.times.enumerated() where player.scenario.strokes.contains(where: { abs(t - $0.contactTime) < 0.13 }) {
            for p in scan.people[i].indices { for j in [Joint.leftWrist, .rightWrist] { scan.people[i][p].confidences[j.rawValue] = 0 } }
        }
        func off(_ scan: ScanResult) throws -> [Double] {
            let report = try AnalysisPipeline.analyze(scan: scan, settings: Self.settings(player))
            return try player.scenario.strokes.map { s in abs(try #require(SyntheticAnalysisTests.match(s, in: report, tolerance: 0.3)).contactTime - s.contactTime) }
        }
        let distance = (place - Vec3(0, 1, 0)).length
        scan.sounds = player.scenario.strokes.flatMap { s in
            [SoundPeak(time: s.contactTime - 0.9, strength: 2.5), SoundPeak(time: s.contactTime + HitSound.delay(distance: distance), strength: 3)]
        }
        let with = try off(scan)
        #expect(with.allSatisfy { $0 < 0.03 }, "\(with)")
        scan.sounds = nil
        let without = try off(scan)
        #expect((Stats.mean(with) ?? 1) < (Stats.mean(without) ?? 0), "\(with) with, \(without) without the sound")
    }

    // MARK: Split step

    @Test("A hop is seen, and steps are not taken for one", arguments: [Vec3(9, 1.5, 0.3), Vec3(0, 1.8, -6.5)])
    func splitStep(place: Vec3) throws {
        let player = Self.player(Self.scenario(fps: 60), from: place)
        let report = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player, court: true), settings: Self.settings(player))
        for s in player.scenario.strokes {
            let found = try #require(SyntheticAnalysisTests.match(s, in: report)), hop = found.metric(.splitStep)?.value
            if s.splitStep { #expect(hop == 1, "at \(s.contactTime)") } else { #expect(hop != 1, "at \(s.contactTime)") }
            #expect(hop != nil || found.unmeasured?.contains { $0.key == .splitStep } == true, "it is said that it isn't clear")
        }
    }

    // MARK: What is missing

    @Test("Everything that is checked is there, or the reason why not", arguments: [CameraView.back, .sideBack, .side, .front], [false, true])
    func nothingIsLeftOutSilently(view: CameraView, serves: Bool) throws {
        let (_, report) = try SyntheticAnalysisTests.analyze(serves ? .servePractice(view: view) : .demoRally(view: view))
        #expect(!report.strokes.isEmpty)
        for s in report.strokes {
            let there = Set(s.metrics.map(\.key)), missing = Set((s.unmeasured ?? []).map(\.key))
            #expect(there.isDisjoint(with: missing))
            for key in MetricKey.allCases where QualityScorer.belongs(key, to: s.type) && !there.contains(key) && !missing.contains(key) {
                // The ball's height stands for the hand's.
                #expect(s.type == .serve && (key == .contactHeight || key == .ballContactHeight), "\(s.type) \(s.id): \(key)")
            }
        }
        let text = ReportFormatter.text(report)
        #expect(text.contains("not measured: ") == report.strokes.contains { !($0.unmeasured ?? []).isEmpty })
    }

    @Test("Reasons are the right ones")
    func reasons() throws {
        let behind = QualityScorer.assess(type: .forehand, values: [.shoulderTurn: 100], view: .back, missing: [.kneeFlexion: .tooShort]).unmeasured
        func why(_ key: MetricKey, _ list: [Unmeasured]) -> Unmeasured.Reason? { list.first { $0.key == key }?.reason }
        #expect(why(.contactInFront, behind) == .view && why(.kneeFlexion, behind) == .tooShort && why(.finishHeight, behind) == .hidden)
        #expect(why(.shoulderTurn, behind) == nil && why(.tossPeak, behind) == nil)
        let side = QualityScorer.assess(type: .backhand, values: [:], view: .side).unmeasured
        #expect(why(.followThroughAcross, side) == .view && why(.stanceWidth, side) == .view && why(.hipTurn, side) == .hidden)
        #expect(side.allSatisfy { !$0.text.isEmpty && !$0.text.contains("your") }, "it is also said about others")
        let serve = QualityScorer.assess(type: .serve, values: [.contactHeight: 1.3], view: .side).unmeasured
        #expect(why(.tossInFront, serve) == .ball && why(.contactHeight, serve) == nil && why(.ballContactHeight, serve) == nil)
    }

    @Test("The average of a check says how often it was seen, and why not")
    func averages() throws {
        func stroke(_ id: Int, _ values: [MetricKey: Double], _ missing: [MetricKey: Unmeasured.Reason]) -> StrokeResult {
            let a = QualityScorer.assess(type: .backhand, values: values, view: .side, missing: missing)
            var s = Self.stroke(id, .backhand, a.metrics)
            s.unmeasured = a.unmeasured
            return s
        }
        let strokes = [stroke(1, [.shoulderTurn: 130, .splitStep: 1], [.armExtension: .unsure]), stroke(2, [.shoulderTurn: 134, .splitStep: 1, .armExtension: 0.9], [:]),
                       stroke(3, [.shoulderTurn: 180, .splitStep: 0], [.armExtension: .unsure]), stroke(4, [.shoulderTurn: 132], [.splitStep: .unsure, .armExtension: .hidden])]
        let all = CheckAverage.all(.backhand, of: strokes)
        func row(_ k: MetricKey) throws -> CheckAverage { try #require(all.first { $0.key == k }) }
        let turn = try row(.shoulderTurn), arm = try row(.armExtension), hop = try row(.splitStep), across = try row(.followThroughAcross)
        #expect(turn.metric?.value == 133 && turn.measured == 4 && turn.reason == nil)
        #expect(arm.measured == 1 && arm.strokes == 4 && arm.reason?.reason == .unsure)
        #expect(hop.times == 2 && hop.measured == 3 && hop.metric?.score == 100)
        #expect(across.metric == nil && across.measured == 0 && across.reason?.reason == .view)
        #expect(all.map(\.key).firstIndex(of: .splitStep)! < all.map(\.key).firstIndex(of: .shoulderTurn)! && all.map(\.key).firstIndex(of: .shoulderTurn)! < all.map(\.key).firstIndex(of: .armExtension)!)
        #expect(CheckAverage.all(.forehand, of: strokes).isEmpty)
        #expect(CheckAverage.all(.backhand, of: strokes.map { var s = $0; s.unmeasured = nil; return s }).allSatisfy { $0.metric != nil }, "reports of earlier versions have no reasons")
    }

    // MARK: Files

    @Test("What is new is kept in the files, and older files are still read")
    func files() throws {
        let player = Self.player(Self.scenario(), from: Vec3(9, 1.5, 0.3))
        var scan = SyntheticScan.make(player: player, court: true)
        scan.sounds = [SoundPeak(time: 3.1, strength: 2)]
        scan.looks = [BodyLook(frame: 60, shoulders: 40, hips: nil), BodyLook(frame: 62, shoulders: nil, hips: nil)]
        let read = try JSONDecoder().decode(ScanResult.self, from: JSONEncoder().encode(scan))
        #expect(read.sounds == scan.sounds && read.looks == scan.looks)
        var old = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(scan)) as? [String: Any])
        old["sounds"] = nil; old["looks"] = nil
        let earlier = try JSONDecoder().decode(ScanResult.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(earlier.sounds == nil && earlier.looks == nil && earlier.times.count == scan.times.count)

        let report = try AnalysisPipeline.analyze(scan: scan, settings: Self.settings(player)), encoder = JSONEncoder(), decoder = JSONDecoder()
        let stroke = try #require(report.strokes.first { !($0.unmeasured ?? []).isEmpty })
        var plain = try #require(try JSONSerialization.jsonObject(with: encoder.encode(stroke)) as? [String: Any])
        #expect(try decoder.decode(StrokeResult.self, from: encoder.encode(stroke)).unmeasured == stroke.unmeasured)
        plain["unmeasured"] = nil
        #expect(try decoder.decode(StrokeResult.self, from: JSONSerialization.data(withJSONObject: plain)).unmeasured == nil)
    }
}
