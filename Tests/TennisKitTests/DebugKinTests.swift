import Testing
import Foundation
@testable import TennisKit

func debugKinematics(view: CameraView) -> (Kinematics, SyntheticPlayer) {
    let net = ProcessInfo.processInfo.environment["TENNIS_SCENARIO"] == "net"
    let hand: Side = ProcessInfo.processInfo.environment["TENNIS_LEFTY"] != nil ? .left : .right
    let player = SyntheticPlayer(scenario: net ? .netDrill(view: view, handedness: hand) : .demoRally(view: view, handedness: hand))
    let scan = SyntheticScan.make(player: player)
    let fs = player.scenario.fps
    let tracker = PlayerTracker(frameRate: fs)
    for (f, c) in scan.people.enumerated() { tracker.add(frame: f, candidates: c) }
    let main = tracker.mainPlayer(hint: nil)
    var frames = (0..<scan.times.count).map { main[$0] }
    LeftRightRepair.repair(&frames, maxGapFrames: 6)
    LimbTracker.clean(&frames, times: scan.times, bodyHeight: BodyScale.estimate(frames, sampleRate: 60))
    let series = PoseSeries(frames: frames, times: scan.times, sampleRate: fs)
    return (Kinematics(series: series), player)
}

@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] == nil))
func debugSwingSpeeds() {
    for view in [CameraView.back, .side, .sideBack] {
        let (kin, player) = debugKinematics(view: view)
        let fs = kin.sampleRate
        let lefty = ProcessInfo.processInfo.environment["TENNIS_LEFTY"] != nil
        let r = kin.wristSpeed(lefty ? .left : .right), l = kin.wristSpeed(lefty ? .right : .left)
        let peaks = Signal.findPeaks(r, minHeight: 2.2, minDistance: Int(0.6 * fs))
        print("=== \(view) raw peaks (right): " + peaks.map { String(format: "%.2f:%.1f(p%.1f)", Double($0) / fs, r[$0], Signal.prominence(r, peak: $0, window: Int(fs))) }.joined(separator: " "))
        for s in player.scenario.strokes {
            let c = Int((s.contactTime * fs).rounded())
            let rng = max(0, c - Int(0.3 * fs))...min(kin.frameCount - 1, c + Int(0.3 * fs))
            let rmax = rng.map { r[$0] }.filter(\.isFinite).max() ?? .nan
            let lmax = rng.map { l[$0] }.filter(\.isFinite).max() ?? .nan
            let am = rng.max { (r[$0].isFinite ? r[$0] : 0) < (r[$1].isFinite ? r[$1] : 0) } ?? c
            print(String(format: "  %@ t=%.2f  right max %.2f at %.2f, left max %.2f", s.type.rawValue as NSString, s.contactTime, rmax, Double(am) / fs, lmax))
            // speed profile
            let prof = stride(from: c - Int(1.0 * fs), through: c + Int(0.5 * fs), by: 3).map { $0 >= 0 && $0 < kin.frameCount ? String(format: "%.1f", r[$0]) : "-" }
            print("    profile[-1.0..+0.5 step 0.05]: " + prof.joined(separator: " "))
            let body = stride(from: c - Int(1.0 * fs), through: c + Int(0.5 * fs), by: 3).map { $0 >= 0 && $0 < kin.frameCount ? String(format: "%.1f", kin.rootSpeed[$0]) : "-" }
            print("    body   [-1.0..+0.5 step 0.05]: " + body.joined(separator: " "))
        }
    }
}

@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] == nil))
func debugReach() {
    let player = SyntheticPlayer(scenario: .demoRally(view: .back))
    let H = player.scenario.heightMeters
    let reach = (0.186 + 0.146) * H
    for s in player.scenario.strokes {
        var clampedD = 0, clampedN = 0, total = 0
        var maxSpeed = 0.0, tMax = 0.0
        var prev: Vec3? = nil
        for k in stride(from: s.contactTime - 1.0, through: s.contactTime + 0.6, by: 1.0 / 240) {
            let p = player.pose(at: k)
            total += 1
            if (p[.rightWrist] - p[.rightShoulder]).length >= 0.997 * reach { clampedD += 1 }
            if (p[.leftWrist] - p[.leftShoulder]).length >= 0.997 * reach { clampedN += 1 }
            if let prev { let v = (p[.rightWrist] - prev).length * 240; if v > maxSpeed { maxSpeed = v; tMax = k - s.contactTime } }
            prev = p[.rightWrist]
        }
        print(String(format: "%@ q=%.2f clamped D %d/%d N %d/%d  max 3D hand speed %.1f m/s at %+.3f s", s.type.rawValue as NSString, s.quality, clampedD, total, clampedN, total, maxSpeed, tMax))
    }
}

@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] == nil))
func debugClassifierCues() {
    for view in [CameraView.back, .sideBack, .side] {
        let (kin, player) = debugKinematics(view: view)
        let swings = StrokeDetector.detect(kin: kin, side: .right)
        let med = Stats.median(swings.map(\.peakSpeed))
        let est = ViewClassifier.classify(kin: kin)
        var g = ViewGeometry(view: view, squareness: ViewClassifier.squareness(measured: est.shoulderRatio, view: view))
        g.facing = ViewClassifier.facing(kin: kin, swings: swings, dominant: .right)
        print("=== \(view) q=\(est.shoulderRatio) facing=\(g.facing) sq=\(g.squareness)")
        var prev: Int? = nil
        for w in swings {
            let r = StrokeClassifier.classify(w, kin: kin, geometry: g, dominant: .right, previousContact: prev, medianPeakSpeed: med)
            prev = w.contact
            let t = kin.times[w.contact]
            let truth = player.scenario.strokes.min { abs($0.contactTime - t) < abs($1.contactTime - t) }!
            print(String(format: "%5.2f truth %-9@ -> %-15@ ", t, truth.type.rawValue as NSString, r.type.rawValue as NSString)
                  + r.cues.sorted { $0.key < $1.key }.map { String(format: "%@=%.2f", $0.key, $0.value) }.joined(separator: " ")
                  + String(format: " start %.2f bsEnd %.2f end %.2f peak %.2f", kin.times[w.start] - t, kin.times[w.backswingEnd] - t, kin.times[w.end] - t, w.peakSpeed))
        }
    }
}

@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] == nil))
func debugRepair() {
    var sc = SyntheticScenario.demoRally(view: .back)
    sc.swapGlitchRate = 0.04
    sc.includeOpponent = false
    let glitchy = SyntheticPlayer(scenario: sc)
    sc.swapGlitchRate = 0
    let clean = SyntheticPlayer(scenario: sc)
    let times = glitchy.frameTimes
    var frames: [Skeleton?] = times.enumerated().map { glitchy.observedSkeleton(at: $1, frameIndex: $0) }
    let truth: [Skeleton?] = times.enumerated().map { clean.observedSkeleton(at: $1, frameIndex: $0) }
    func flipped(_ a: Skeleton?, _ b: Skeleton?) -> Bool {
        guard let a, let b, let al = a[.leftWrist], let bl = b[.leftWrist], let br = b[.rightWrist] else { return false }
        return al.distance(to: br) < al.distance(to: bl) && bl.distance(to: br) > 5
    }
    let before = zip(frames, truth).filter { flipped($0, $1) }.count
    LeftRightRepair.repair(&frames, maxGapFrames: 6)
    LimbTracker.clean(&frames, times: times, bodyHeight: BodyScale.estimate(frames, sampleRate: 60))
    let after = zip(frames, truth).filter { flipped($0, $1) }.count
    print("flipped wrists before repair: \(before) after: \(after) of \(times.count)")
    var runs: [Int] = []
    var cur = 0
    for (a, b) in zip(frames, truth) { if flipped(a, b) { cur += 1 } else if cur > 0 { runs.append(cur); cur = 0 } }
    print("runs of flipped frames after repair: \(runs.prefix(30))")
}

@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] == nil))
func debugLaunches() {
    for view in [CameraView.back, .side, .sideBack] {
        let (kin, player) = debugKinematics(view: view)
        let scan = SyntheticScan.make(player: player)
        let diagonal = (scan.video.displayWidth * scan.video.displayWidth + scan.video.displayHeight * scan.video.displayHeight).squareRoot()
        let tracks = BallTracker.track(candidates: scan.ballCandidates, times: scan.times, frameDiagonal: diagonal)
        print("=== \(view.rawValue) true contacts " + player.scenario.strokes.map { String(format: "%.2f", $0.contactTime) }.joined(separator: " "))
        for l in BallContacts.launches(tracks: tracks, kin: kin, sideness: view == .back ? 0 : 0.8, picture: scan.video.displaySize) {
            let t = tracks.first { $0.times.contains { abs($0 - l.time) < 0.12 } && $0.points.contains { $0.distance(to: l.position) < 200 } }
            print(String(format: "  launch %.3f speed %.1f height %.2f incoming %@ v=(%.0f,%.0f)", l.time, l.speed, l.height, l.hasIncoming ? "yes" : "no", l.velocity.x, l.velocity.y), "track points", t?.count ?? -1)
        }
        print("  bounces found: " + tracks.flatMap { t in BallTracker.bounces(in: t, frameDiagonal: diagonal).map { t.times[$0.index] } }.sorted().map { String(format: "%.2f", $0) }.joined(separator: " "))
        let ball = SyntheticBall(player: player)
        print("  true bounces:  " + ball.bounceTimes.map { String(format: "%.2f", $0) }.joined(separator: " "))
        print("  short tracks:", tracks.filter { $0.count < 5 }.count, "of", tracks.count)
    }
}

@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] == nil), arguments: [CameraView.back, .side, .sideBack])
func debugFrameRates(view: CameraView) throws {
    var out = "=== \(view.rawValue)\n"
    for fps in [30.0, 60, 120, 240] {
        var scenario = SyntheticScenario.demoRally(view: view)
        scenario.fps = fps
        let player = SyntheticPlayer(scenario: scenario)
        let scan = SyntheticScan.make(player: player)
        let start = Date()
        let report = try AnalysisPipeline.analyze(scan: scan, settings: AnalysisSettings())
        let seconds = Date().timeIntervalSince(start)
        out += String(format: "%3.0f fps (%.2f s): ", fps, seconds)
        out += report.strokes.map { s in
            let real = player.scenario.strokes.min { abs($0.contactTime - s.contactTime) < abs($1.contactTime - s.contactTime) }!
            let ok = abs(real.contactTime - s.contactTime) < 0.15 && real.type == s.type
            return String(format: "%@%.2f %@ %.1fm/s", ok ? "" : "✗", s.contactTime, s.type.shortName, s.peakHandSpeed)
        }.joined(separator: " | ") + "\n"
    }
    print(out)
}

@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] == nil))
func debugServeTracks() {
    let player = SyntheticPlayer(scenario: .demoRally(view: .side))
    let scan = SyntheticScan.make(player: player)
    let diagonal = (scan.video.displayWidth * scan.video.displayWidth + scan.video.displayHeight * scan.video.displayHeight).squareRoot()
    let ball = SyntheticBall(player: player)
    let truth = scan.times.map { t -> Vec2? in ball.position(at: t).flatMap { player.camera.project($0) } }
    print("frame", scan.video.displayWidth, scan.video.displayHeight, "diagonal", diagonal)
    for (i, t) in scan.times.enumerated() where t > 19.5 && t < 19.8 {
        print(String(format: "  %.3f true ball %@", t, truth[i].map { String(format: "(%.0f,%.0f)", $0.x, $0.y) } ?? "-"),
              "candidates", scan.ballCandidates[i].map { String(format: "(%.0f,%.0f)", $0.position.x, $0.position.y) }.joined(separator: " "))
    }
    for t in BallTracker.track(candidates: scan.ballCandidates, times: scan.times, frameDiagonal: diagonal) where t.times.last! > 19.4 && t.times[0] < 19.8 && t.count > 2 {
        let net = t.points.first!.distance(to: t.points.last!)
        print("  track", t.count, "kept", BallTracker.isBallLike(t, frameDiagonal: diagonal, fps: 60),
              String(format: "from %.2f net/path %.2f seen %.2f", t.times[0], net / t.pathLength, Double(t.count) / Double(t.frames.last! - t.frames[0] + 1)), zip(t.times, t.points).map { String(format: "%.3f(%.0f,%.0f)", $0, $1.x, $1.y) }.suffix(6).joined(separator: " "))
    }
}

/// Prints ball tracks and nearby detections between two times: TENNIS_SCAN=<scan.json> TENNIS_FROM=3.3 TENNIS_TO=3.8
@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_FROM"] == nil))
func debugBallTracks() throws {
    let env = ProcessInfo.processInfo.environment
    let from = Double(env["TENNIS_FROM"] ?? "") ?? 0, to = Double(env["TENNIS_TO"] ?? "") ?? 99
    let scan: ScanResult
    if let path = env["TENNIS_SCAN"] {
        scan = try JSONDecoder().decode(ScanResult.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    } else {
        var scenario = SyntheticScenario.demoRally(view: CameraView(rawValue: env["TENNIS_VIEW"] ?? "side") ?? .side)
        if let f = env["TENNIS_FPS"].flatMap(Double.init) { scenario.fps = f }
        scan = SyntheticScan.make(player: SyntheticPlayer(scenario: scenario))
    }
    let diagonal = (scan.video.displayWidth * scan.video.displayWidth + scan.video.displayHeight * scan.video.displayHeight).squareRoot()
    for t in BallTracker.track(candidates: scan.ballCandidates, times: scan.times, frameDiagonal: diagonal) where t.times.last! > from && t.times[0] < to {
        print("track", t.count, String(format: "%.3f–%.3f:", t.times[0], t.times.last!),
              zip(t.times, t.points).filter { $0.0 > from && $0.0 < to }.map { String(format: "%.3f(%.0f,%.0f)", $0, $1.x, $1.y) }.joined(separator: " "))
    }
    if env["TENNIS_CANDIDATES"] != nil {
        for (i, t) in scan.times.enumerated() where t > from && t < to {
            print(String(format: "  %.3f", t), scan.ballCandidates[i].map { String(format: "(%.0f,%.0f r%.0f s%.2f)", $0.position.x, $0.position.y, $0.radius, $0.score) }.joined(separator: " "))
        }
    }
}

/// Prints body proportions measured in a saved scan: TENNIS_SCAN=<scan.json> TENNIS_BODY=1
@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_BODY"] == nil))
func debugBodyScale() throws {
    let env = ProcessInfo.processInfo.environment
    let scan: ScanResult
    if let path = env["TENNIS_SCAN"] {
        scan = try JSONDecoder().decode(ScanResult.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    } else {
        scan = SyntheticScan.make(player: SyntheticPlayer(scenario: .demoRally(view: CameraView(rawValue: env["TENNIS_VIEW"] ?? "side") ?? .side)))
    }
    let tracker = PlayerTracker(frameRate: 60)
    for (f, c) in scan.people.enumerated() { tracker.add(frame: f, candidates: c) }
    let main = tracker.mainPlayer(hint: nil)
    let frames = scan.people.indices.map { main[$0] }
    let kin = Kinematics(series: PoseSeries(frames: frames, times: scan.times, sampleRate: 60))
    func med(_ f: (Skeleton) -> Double?) -> String { String(format: "%6.1f", Stats.median(frames.compactMap { $0.flatMap(f) }) ?? .nan) }
    func d(_ a: Joint, _ b: Joint) -> (Skeleton) -> Double? { { s in s[a].flatMap { p in s[b].map { p.distance(to: $0) } } } }
    print("estimated standing height px: median \(String(format: "%.1f", Stats.median(kin.heightPx.filter(\.isFinite)) ?? .nan))")
    print("neck-root \(med(d(.neck, .root)))  thigh L \(med(d(.leftHip, .leftKnee))) R \(med(d(.rightHip, .rightKnee)))  shin L \(med(d(.leftKnee, .leftAnkle))) R \(med(d(.rightKnee, .rightAnkle)))")
    print("upper arm L \(med(d(.leftShoulder, .leftElbow))) R \(med(d(.rightShoulder, .rightElbow)))  forearm L \(med(d(.leftElbow, .leftWrist))) R \(med(d(.rightElbow, .rightWrist)))")
    print("shoulders \(med(d(.leftShoulder, .rightShoulder)))  hips \(med(d(.leftHip, .rightHip)))  nose-ankle dy \(med { s in s[.nose].flatMap { n in [s[.leftAnkle], s[.rightAnkle]].compactMap { $0?.y }.max().map { $0 - n.y } } })  neck-nose \(med(d(.neck, .nose)))")
    func height(_ px: String, _ ratio: Double) -> String { String(format: "%.0f", (Double(px.trimmingCharacters(in: .whitespaces)) ?? .nan) / ratio) }
    print("heights they imply (px): neck-root \(height(med(d(.neck, .root)), BodyModel.torsoRatio)), legs \(height(med { s in Side.allCases.compactMap { x in s[.hip(x)].flatMap { h in s[.knee(x)].flatMap { k in s[.ankle(x)].map { h.distance(to: k) + k.distance(to: $0) } } } }.max() }, BodyModel.legRatio)), nose-ankle \(height(med { s in s[.nose].flatMap { n in [s[.leftAnkle], s[.rightAnkle]].compactMap { $0?.y }.max().map { $0 - n.y } } }, 0.88))")
    let hs = kin.heightPx.enumerated().filter { $0.offset % 40 == 0 }.map { String(format: "%.0f", $0.element) }
    print("height px over time: " + hs.joined(separator: " "))
    let ps = kin.series
    var rows = ["   t   torso  legs  used  feet row"]
    for f in stride(from: 0, to: kin.frameCount, by: 12) {
        let torso = ps.point(.neck, f).flatMap { a in ps.point(.root, f).map { a.distance(to: $0) / BodyModel.torsoRatio } } ?? .nan
        let legs = Side.allCases.compactMap { x in ps.point(.hip(x), f).flatMap { h in ps.point(.knee(x), f).flatMap { k in ps.point(.ankle(x), f).map { (h.distance(to: k) + k.distance(to: $0)) / BodyModel.legRatio } } } }.max() ?? .nan
        rows.append(String(format: "%5.2f %5.0f %5.0f %5.0f %6.0f", kin.times[f], torso, legs, kin.heightPx[f], kin.groundY[f]))
    }
    print(rows.joined(separator: "\n"))
}

/// Error of the standing-height ruler against the simulation's true scale.
@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] == nil))
func debugRuler() {
    for view in [CameraView.back, .side, .sideBack] {
        for (name, scenario) in [("rally", SyntheticScenario.demoRally(view: view)), ("net", .netDrill(view: view))] {
            let player = SyntheticPlayer(scenario: scenario)
            let scan = SyntheticScan.make(player: player)
            let kin = Kinematics(series: PoseSeries(frames: scan.people.map(\.first), times: scan.times, sampleRate: scenario.fps))
            let ratio = scan.times.indices.compactMap { f -> Double? in
                let truth = player.camera.focal / player.camera.depth(player.pose(at: scan.times[f])[.root]) * scenario.heightMeters
                return kin.heightPx[f].isFinite ? kin.heightPx[f] / truth : nil
            }
            let atContact = scenario.strokes.map { s in ratio[min(ratio.count - 1, Int(s.contactTime * scenario.fps))] }
            print(String(format: "%@ %@: median %+.1f%%, middle 80%% %+.1f%%…%+.1f%%, at contacts ", view.rawValue, name, 100 * (Stats.median(ratio)! - 1),
                         100 * (Stats.percentile(ratio, 10)! - 1), 100 * (Stats.percentile(ratio, 90)! - 1))
                  + atContact.map { String(format: "%+.0f%%", 100 * ($0 - 1)) }.joined(separator: " "))
        }
    }
}

/// True against estimated ball speed for every view.
@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] == nil))
func debugBallSpeeds() throws {
    for view in [CameraView.back, .sideBack, .side, .sideFront, .front] {
        for fps in [60.0, 120] {
            var scenario = SyntheticScenario.demoRally(view: view)
            scenario.fps = fps
            let player = SyntheticPlayer(scenario: scenario)
            var settings = AnalysisSettings()
            settings.playerHeightCm = scenario.heightMeters * 100
            settings.lensFieldOfViewDegrees = player.camera.fieldOfViewDegrees
            let report = try AnalysisPipeline.analyze(scan: SyntheticScan.make(player: player), settings: settings)
            print("\(view.rawValue) \(Int(fps)) fps -> \(report.cameraView.rawValue) (\(String(format: "%.2f", report.cameraViewConfidence))): " + scenario.strokes.map { s in
                let found = report.strokes.min { abs($0.contactTime - s.contactTime) < abs($1.contactTime - s.contactTime) }.flatMap { abs($0.contactTime - s.contactTime) < 0.15 ? $0 : nil }
                return "\(s.type.shortName) \(Int(s.ballSpeed))→\(found.map { $0.ballSpeed.map { String(format: "%.1f", $0) } ?? "–" } ?? "missed")"
            }.joined(separator: "  "))
        }
    }
}

/// How sensitive is the fitted ball speed of a real clip? TENNIS_SCAN=<scan.json> TENNIS_FLIGHT=1
@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_FLIGHT"] == nil))
func debugFlightSensitivity() throws {
    let env = ProcessInfo.processInfo.environment
    let scan = try JSONDecoder().decode(ScanResult.self, from: Data(contentsOf: URL(fileURLWithPath: env["TENNIS_SCAN"]!)))
    let tracker = PlayerTracker(frameRate: 60)
    for (f, c) in scan.people.enumerated() { tracker.add(frame: f, candidates: c) }
    let main = tracker.mainPlayer(hint: nil)
    var frames = scan.people.indices.map { main[$0] }
    LimbTracker.clean(&frames, times: scan.times, bodyHeight: BodyScale.estimate(frames, sampleRate: 60))
    let kin = Kinematics(series: PoseSeries(frames: frames, times: scan.times, sampleRate: 60))
    let W = scan.video.displayWidth, H = scan.video.displayHeight, diagonal = (W * W + H * H).squareRoot()
    let tracks = BallTracker.track(candidates: scan.ballCandidates, times: scan.times, frameDiagonal: diagonal)
    for l in BallContacts.launches(tracks: tracks, kin: kin, sideness: 0.8, picture: scan.video.displaySize) {
        let t = tracks[l.track]
        print(String(format: "hit %.3f, player %.0f px tall there", l.time, kin.heightPx[l.frame]))
        for fov in [60.0, 65, 70, 75] {
            let focal = (W / 2) / tan(Angle.radians(fov) / 2)
            var out = String(format: "  lens %.0f°, distance %.1f m:", fov, focal * 1.75 / kin.heightPx[l.frame])
            for window in [0.15, 0.2, 0.25, 0.3, 0.35] {
                let samples = (l.start..<t.count).filter { t.times[$0] >= l.time && t.times[$0] - l.time <= window }.map { (time: t.times[$0] - l.time, point: t.points[$0]) }
                let f = BallFlightFitter.fit(samples: samples, start: l.position, distance: focal * 1.75 / kin.heightPx[l.frame], focal: focal, center: Vec2(W / 2, H / 2), noise: 2)
                out += f.map { String(format: "  %.2fs %.1f±%.1f m/s (across %.0f, down %.0f, away %.0f; %.0f°)", window, $0.speed, $0.speedError, $0.velocity.x, $0.velocity.y, $0.velocity.z, $0.angleFromCamera) } ?? "  \(window)s –"
            }
            print(out)
        }
    }
}

/// Camera angle from each shot against the truth, and what the player's looks say.
@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] == nil))
func debugViewAngles() throws {
    for view in [CameraView.back, .sideBack, .side, .sideFront, .front] {
        for (name, scenario) in [("rally", SyntheticScenario.demoRally(view: view)), ("net", .netDrill(view: view))] {
            let player = SyntheticPlayer(scenario: scenario), ball = SyntheticBall(player: player)
            let scan = SyntheticScan.make(player: player), cam = player.camera
            let kin = Kinematics(series: PoseSeries(frames: scan.people.map(\.first), times: scan.times, sampleRate: scenario.fps))
            let look = ViewClassifier.classify(kin: kin)
            let W = scan.video.displayWidth, H = scan.video.displayHeight, diagonal = (W * W + H * H).squareRoot()
            let tracks = BallTracker.track(candidates: scan.ballCandidates, times: scan.times, frameDiagonal: diagonal)
            let net = Vec3(0, 0, 1)
            let trueAngle = Angle.degrees(atan2(abs(net.dot(cam.right)), net.dot(cam.forward)))
            print(String(format: "%@ %@: net direction %.0f° from the camera; looks say q %.2f (%.0f°) face %.2f", view.rawValue, name, trueAngle, look.shoulderRatio, Angle.degrees(acos(min(1, look.shoulderRatio))), look.faceVisibility))
            for l in BallContacts.launches(tracks: tracks, kin: kin, sideness: view.isEndOn ? 0 : 0.75, picture: scan.video.displaySize) {
                let t = tracks[l.track]
                guard let a = ball.position(at: l.time + 0.004), let b = ball.position(at: l.time + 0.008) else { continue }
                let v = (b - a) / 0.004
                let samples = (l.start..<t.count).filter { t.times[$0] >= l.time && t.times[$0] - l.time <= 0.35 }.map { (time: t.times[$0] - l.time, point: t.points[$0]) }
                let z0 = cam.focal * scenario.heightMeters / kin.heightPx[l.frame]
                let zTrue = cam.depth(ball.position(at: l.time) ?? .zero)
                let f = BallFlightFitter.fit(samples: samples, start: l.position, distance: z0, focal: cam.focal, center: Vec2(W / 2, H / 2), noise: max(1.2, 0.0009 * diagonal))
                print(String(format: "   t %.2f n %d true %.1f m/s (%.1f, %.1f, %.1f) %.0f°, distance %.1f/%.1f", l.time, samples.count, v.length, v.dot(cam.right), -v.dot(cam.up), v.dot(cam.forward), Angle.degrees(atan2(abs(v.dot(cam.right)), v.dot(cam.forward))), z0, zTrue)
                      + (f.map { String(format: "  fit %.1f±%.1f (%.1f, %.1f, %.1f±%.1f) %.0f°", $0.speed, $0.speedError, $0.velocity.x, $0.velocity.y, $0.velocity.z, $0.depthError, $0.angleFromCamera) } ?? "  no fit"))
            }
        }
    }
}

/// Why bounces are missed: apparent velocity before and after each real one.
@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] == nil))
func debugMissedBounces() throws {
    for view in [CameraView.back, .sideBack, .side] {
        for fps in [60.0, 120] {
            var scenario = SyntheticScenario.demoRally(view: view); scenario.fps = fps
            let player = SyntheticPlayer(scenario: scenario), ball = SyntheticBall(player: player)
            let scan = SyntheticScan.make(player: player)
            let W = scan.video.displayWidth, H = scan.video.displayHeight, diagonal = (W * W + H * H).squareRoot()
            let tracks = BallTracker.track(candidates: scan.ballCandidates, times: scan.times, frameDiagonal: diagonal)
            let found = tracks.flatMap { t in BallTracker.bounces(in: t, frameDiagonal: diagonal).map { t.times[$0.index] } }
            print("\(view.rawValue) \(Int(fps)) fps, limit \(Int(0.06 * diagonal)) px/s")
            for b in ball.bounceTimes {
                func at(_ t: Double) -> Vec2? { ball.position(at: t).flatMap { player.camera.project($0) } }
                guard let p0 = at(b - 0.05), let p1 = at(b), let p2 = at(b + 0.05), p1.x > 0, p1.x < W, p1.y > 0, p1.y < H else { continue }
                let vin = (p1 - p0) / 0.05, vout = (p2 - p1) / 0.05
                let tr = tracks.filter { $0.times[0] <= b - 0.02 && $0.times[$0.count - 1] >= b + 0.02 }.map { String(format: "%.2f–%.2f", $0.times[0], $0.times[$0.count - 1]) }
                let near = tracks.filter { $0.times[0] <= b + 0.15 && $0.times[$0.count - 1] >= b - 0.15 }.map { String(format: "%.2f–%.2f", $0.times[0], $0.times[$0.count - 1]) }
                print(String(format: "  %.3f %@ in (%.0f,%.0f) out (%.0f,%.0f) bend %@ across: ", b, found.contains { abs($0 - b) < 0.05 } ? "found " : "MISSED", vin.x, vin.y, vout.x, vout.y,
                             BallTracker.bounceBend(from: vin, to: vout, frameDiagonal: diagonal).map { String(format: "%.0f", $0) } ?? "nil") + "\(tr) near: \(near)")
            }
        }
    }
}

/// What the analysis finds against the script, for one view: TENNIS_DIAG=1 TENNIS_VIEW=front [TENNIS_FPS=60]
@Test(.disabled(if: ProcessInfo.processInfo.environment["TENNIS_DIAG"] == nil))
func debugFound() throws {
    let env = ProcessInfo.processInfo.environment
    var scenario = SyntheticScenario.demoRally(view: CameraView(rawValue: env["TENNIS_VIEW"] ?? "front") ?? .front)
    if let f = env["TENNIS_FPS"].flatMap(Double.init) { scenario.fps = f }
    let player = SyntheticPlayer(scenario: scenario)
    var settings = AnalysisSettings()
    settings.playerHeightCm = 180
    settings.lensFieldOfViewDegrees = player.camera.fieldOfViewDegrees
    let scan = SyntheticScan.make(player: player)
    let report = try AnalysisPipeline.analyze(scan: scan, settings: settings)
    print("truth:", scenario.strokes.map { "\($0.type.shortName)@\($0.contactTime)" }.joined(separator: " "))
    print("found:", report.strokes.map { String(format: "%@@%.2f hand %.1f ball %@", $0.type.shortName, $0.contactTime, $0.peakHandSpeed, $0.ballSpeed.map { String(format: "%.1f", $0) } ?? "–") }.joined(separator: " | "))
    let kin = Kinematics(series: PoseSeries(frames: scan.people.map(\.first), times: scan.times, sampleRate: scenario.fps))
    let W = scan.video.displayWidth, H = scan.video.displayHeight
    let tracks = BallTracker.track(candidates: scan.ballCandidates, times: scan.times, frameDiagonal: (W * W + H * H).squareRoot())
    for l in BallContacts.launches(tracks: tracks, kin: kin, sideness: 0, picture: scan.video.displaySize) { print(String(format: "launch: %.2f %.1f H/s height %.2f", l.time, l.speed, l.height)) }
    for s in StrokeDetector.detect(kin: kin, side: nil, launches: [], ball: [], sideness: 0) { print(String(format: "hand swing: contact %.2f peak %.1f", kin.times[s.contact], s.peakSpeed)) }
}
