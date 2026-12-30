import Foundation
import CoreGraphics

/// Orchestrates the analysis:
///  1. `scan`    – decode the video, run pose detection and ball-candidate detection on each frame (slow).
///  2. `analyze` – everything else (tracking, smoothing, strokes, metrics, scores). Pure and fast,
///                 so it can be re-run instantly when the user changes settings.
public enum AnalysisPipeline {

    public typealias ProgressHandler = @Sendable (AnalysisProgress) -> Void

    // MARK: Stage 1 — scan

    public static func scan(url: URL, settings: AnalysisSettings, poseProvider: PoseProvider? = nil,
                            progress: ProgressHandler? = nil) async throws -> ScanResult {
        let reader = try await VideoFrameReader.open(url: url)
        let info = reader.info
        let provider = poseProvider ?? VisionPoseProvider(hint: settings.playerHint.map { ($0, settings.playerHintTime ?? 0) })
        let stride = max(1, Int((info.frameRate / max(1, settings.maxAnalysisFPS)).rounded(.down)))
        let expected = max(1, info.estimatedFrameCount / stride)

        var times: [Double] = []
        var people: [[Skeleton]] = []
        let planeWidth = 960

        progress?(AnalysisProgress(stage: "Looking for the court", fraction: 0))
        let survey = await CourtFinder.survey(url, info: info)
        let marked = settings.court?.camera(width: info.displayWidth, height: info.displayHeight, fieldOfView: settings.lensFieldOfViewDegrees)
        // A camera held by hand, or turned after the player: everything is seen from where it looked at each moment.
        let cameraman = survey.moves ? CameraTracker(fieldOfView: info.fieldOfViewDegrees) : nil
        var cameraScale = 1.0
        var ballFinder = BallFinder(frameRate: info.frameRate / Double(stride) / settings.slowMotionFactor.clamped(to: 1...8),
                                    court: survey.moves ? nil : marked ?? survey.camera, tracker: cameraman)
        progress?(AnalysisProgress(stage: "Reading video", fraction: 0))
        let sounds = await HitSound.peaks(in: url)
        while let frame = autoreleasepool(invoking: { reader.nextFrame() }) {
            if Task.isCancelled { reader.cancel(); throw TennisKitError.cancelled }
            guard frame.index % stride == 0 else { continue }
            // The players and the ball don't need each other: look for them side by side.
            var poses: Result<[Skeleton], Error> = .success([])
            sideBySide({
                poses = Result { try insist { try provider.poses(for: frame, displaySize: info.displaySize, orientation: info.orientation) } }
            }, {
                guard settings.trackBall || cameraman != nil,
                      let planes = FramePlanes.make(from: frame.pixelBuffer, orientation: info.orientation, targetWidth: planeWidth, hdrColors: reader.hdrColors)
                else { return }
                cameraScale = planes.scale
                cameraman?.add(planes)
                if settings.trackBall { ballFinder.add(planes, frame: times.count) }
            })
            times.append(frame.time)
            people.append(try poses.get())
            if times.count % 15 == 0 {
                progress?(AnalysisProgress(stage: "Detecting body pose", fraction: min(0.97, Double(times.count) / Double(expected))))
            }
        }
        if let error = reader.failed { throw TennisKitError.cannotRead(error.localizedDescription) }
        guard !times.isEmpty else { throw TennisKitError.cannotRead("no frames could be decoded") }
        let balls = ballFinder.finish(frameCount: times.count)
        progress?(AnalysisProgress(stage: "Analyzing strokes", fraction: 0.98))
        let motion = cameraman.flatMap { $0.count == times.count ? $0.motion(scale: cameraScale) : nil }
        let court = motion.map { CourtFinder.agree(survey, motion: $0, times: times, info: info) } ?? survey.camera
        return ScanResult(video: info, slowMotionFactor: settings.slowMotionFactor, times: times, people: people,
                          ballCandidates: balls, ballTracked: settings.trackBall, version: ScanResult.currentVersion,
                          court: court, faintBalls: ballFinder.behindNet(frameCount: times.count), motion: motion, sounds: sounds ?? [])
    }

    // MARK: Stage 2 — analyze

    public static func analyze(scan: ScanResult, settings: AnalysisSettings) throws -> AnalysisReport {
        var scan = scan
        StrayJoints.removeCutFeet(&scan.people, height: scan.video.displayHeight)
        guard var motion = scan.motion, motion.count == scan.times.count else { return try analyzeStill(scan, seen: nil, settings: settings) }
        // The camera moved. Everything is carried over to one picture, as if it had stood still; the rest is the same as ever.
        var fixed = scan, own = settings
        func frame(at time: Double?) -> Int {
            let t = time ?? scan.times.first ?? 0
            return scan.times.indices.min { abs(scan.times[$0] - t) < abs(scan.times[$1] - t) } ?? 0
        }
        if let marks = settings.court {
            // What was marked by hand belongs to the picture it was marked in.
            let marked = frame(at: marks.time)
            if let c = marks.camera(width: scan.video.displayWidth, height: scan.video.displayHeight, fieldOfView: settings.lensFieldOfViewDegrees)?.turned(by: motion.toFixed(marked)) {
                fixed.court = c
                own.court = nil
                own.ignoresFoundCourt = nil
            } else { motion = motion.fixed(to: marked) }
        }
        fixed.motion = motion
        for f in scan.people.indices {
            let h = motion.toFixed(f)
            fixed.people[f] = scan.people[f].map { $0.carried(by: h) }
            if f < scan.ballCandidates.count { fixed.ballCandidates[f] = scan.ballCandidates[f].compactMap { $0.carried(by: h) } }
        }
        if let p = settings.playerHint { own.playerHint = motion.toFixed(frame(at: settings.playerHintTime)).apply(p) }

        var report = try analyzeStill(fixed, seen: scan.people, settings: own)
        report.settings = settings
        report.motion = motion
        for f in report.timeline.indices {
            let h = motion.fromFixed(f)
            report.timeline[f].skeleton = report.timeline[f].skeleton?.carried(by: h)
            report.timeline[f].ball = report.timeline[f].ball.flatMap { h.apply($0) }
        }
        return report
    }

    /// The player's joints: which is which, and none that cannot be right.
    static func clean(_ frames: inout [Skeleton?], times: [Double], sampleRate: Double) {
        let size = BodyScale.estimate(frames, sampleRate: sampleRate)
        StrayJoints.removeFarHead(&frames, bodyHeight: size)
        LeftRightRepair.repair(&frames, maxGapFrames: max(3, Int(0.1 * sampleRate)), groups: [LeftRightRepair.head])
        LimbTracker.clean(&frames, times: times, bodyHeight: size)
    }

    /// The same for a camera that stands still, or whose movement has been taken out (`seen`: people as they were in the picture).
    private static func analyzeStill(_ scan: ScanResult, seen: [[Skeleton]]?, settings: AnalysisSettings) throws -> AnalysisReport {
        let factor = max(0.01, settings.slowMotionFactor)
        let n = scan.times.count
        guard n >= 5 else { throw TennisKitError.invalidInput("The video is too short to analyze.") }

        // Real (physical) time, used for all velocities.
        let realTimes = scan.times.map { $0 / factor }
        let dts = zip(realTimes, realTimes.dropFirst()).map { $1 - $0 }.filter { $0 > 0 }
        let sampleRate = 1 / (Stats.median(dts) ?? (1 / scan.video.frameRate))
        var warnings: [String] = []

        // 1. Who is the player?
        let tracker = PlayerTracker(frameRate: sampleRate)
        for (f, candidates) in scan.people.enumerated() { tracker.add(frame: f, candidates: candidates, seen: seen?[f]) }
        var hint: (frame: Int, point: Vec2)? = nil
        if let p = settings.playerHint {
            let t = settings.playerHintTime ?? scan.times[0]
            let f = scan.times.indices.min { abs(scan.times[$0] - t) < abs(scan.times[$1] - t) } ?? 0
            hint = (f, p)
        }
        let main = tracker.mainPlayer(hint: hint)
        var frames = (0..<n).map { main[$0] }
        var boundary = 0
        let edits = (settings.playBreaks ?? []).map { t in
            while boundary < n && scan.times[boundary] < t { boundary += 1 }
            return boundary
        }
        let camera = settings.court?.camera(width: scan.video.displayWidth, height: scan.video.displayHeight, fieldOfView: settings.lensFieldOfViewDegrees)
            ?? (settings.ignoresFoundCourt == true ? nil : scan.court)
        if let camera, camera.position.z < 0, hint == nil {
            PlayerTracker.recoverMissingClips(&frames, candidates: scan.people, edits: edits,
                                              frameRate: sampleRate, camera: camera)
        }
        let coverage = Double(frames.compactMap { $0 }.count) / Double(n)
        guard coverage >= 0.05 else { throw TennisKitError.noPlayerFound }
        if coverage < 0.6 { warnings.append("The player was only visible in \(Int(coverage * 100))% of the frames. Keep your whole body in the shot for better results.") }

        // 2. Work out which detection is which hand / foot, smooth, derive kinematics.
        clean(&frames, times: realTimes, sampleRate: sampleRate)
        var series = PoseSeries(frames: frames, times: realTimes, sampleRate: sampleRate, editFrames: edits)
        var kin = Kinematics(series: series)

        // 3. Where the camera stands. The court tells exactly: marked by the user, or read off its lines in the picture.
        let court = camera.flatMap { CourtScene(camera: $0, kin: kin) }
        // Otherwise the player's looks give a first idea. (Only a rough one: in a clip cut close around one stroke the
        // player is turned sideways most of the time.)
        var viewEstimate = ViewClassifier.classify(kin: kin)
        func squareness(_ view: CameraView) -> Double {
            view.isEndOn ? 1 : court?.squareness ?? ViewClassifier.squareness(measured: viewEstimate.shoulderRatio, view: view)
        }
        func sideness(_ view: CameraView) -> Double { let q = squareness(view); return (1 - q * q).squareRoot() }
        var view = court?.view(asked: settings.cameraView) ?? (settings.cameraView == .auto ? viewEstimate.view : settings.cameraView)

        // 4. The ball: tracks, and the moments it leaves the player's racket.
        let diag = (scan.video.displayWidth * scan.video.displayWidth + scan.video.displayHeight * scan.video.displayHeight).squareRoot()
        let ballTracks = scan.ballTracked && settings.trackBall
            ? BallTracker.track(candidates: scan.ballCandidates, times: realTimes, frameDiagonal: diag, player: kin, motion: scan.motion, picture: scan.video.displaySize) : []
        let ballPositions = BallTracker.positions(tracks: ballTracks, frameCount: n)
        func contacts(sideness s: Double, rear: Bool?) -> [BallLaunch] {
            BallContacts.launches(tracks: ballTracks, kin: kin, sideness: s, rear: rear, picture: scan.video.displaySize, motion: scan.motion)
        }
        func doubtful(sideness s: Double, rear: Bool?) -> [BallLaunch] {
            BallContacts.possible(tracks: ballTracks, kin: kin, sideness: s, rear: rear, picture: scan.video.displaySize, motion: scan.motion)
        }
        func isRear(_ view: CameraView) -> Bool { view != .front && view != .sideFront }
        /// From the side and diagonally the trunk shows the strokes as well. (How it looks at rest is only taken into account as far
        /// as the camera position is certain.)
        func turns(_ view: CameraView, confidence: Double, side: Side?) -> [BodySwing] {
            guard sideness(view) >= 0.6 else { return [] }
            let resting = view == .side ? 0 : squareness(view) * (isRear(view) ? 1 : -1)
            return BodySwings.find(kin, side: side, resting: resting * ((confidence - 0.5) / 0.3).clamped(to: 0...1))
        }
        let passing = BallContacts.arrivalsAndDepartures(tracks: ballTracks, kin: kin, picture: scan.video.displaySize) + BallContacts.visits(tracks: ballTracks, kin: kin)
        func isAtNet(_ f: Int) -> Bool { (court?.place(at: f)?.y ?? 0) > 4 }
        // What counts as a hit depends on the camera position. While that is only a guess, everything that
        // would count from anywhere is considered; the flights then show where the camera really is.
        let viewIsKnown = settings.cameraView != .auto || court != nil
        var launches = viewIsKnown ? contacts(sideness: sideness(view), rear: isRear(view))
            : BallContacts.merge(contacts(sideness: 0, rear: nil), contacts(sideness: 1, rear: nil))
        var possible = viewIsKnown ? doubtful(sideness: sideness(view), rear: isRear(view)) : []
        var rawSwings = StrokeDetector.detect(kin: kin, side: nil, launches: launches, possible: possible, turns: turns(view, confidence: viewIsKnown ? 1 : viewEstimate.confidence, side: nil), ball: ballPositions,
                                              passing: passing, sideness: viewIsKnown ? sideness(view) : 0, isAtNet: isAtNet)

        // The real flight of each shot, and from that a better idea of the camera position.
        let measuredHeight = settings.playerHeightCm == nil ? court?.playerHeight : nil
        let heightM = measuredHeight ?? settings.heightMeters
        let longSide = max(scan.video.displayWidth, scan.video.displayHeight)
        let focal = court?.camera.focal ?? (longSide / 2) / tan(Angle.radians(settings.lensFieldOfViewDegrees) / 2)
        let pictureCenter = Vec2(scan.video.displayWidth / 2, scan.video.displayHeight / 2)
        /// `offset`: how much further from the camera than the player's body the ball is hit, m.
        func flight(of l: BallLaunch, offset: Double = 0, heading: (angle: Double, spread: Double)? = nil) -> BallFlight? {
            let t = ballTracks[l.track]
            guard kin.heightPx[l.frame] > 1, l.start < t.count else { return nil }
            // Without an incoming ball the moment of contact is less certain: start at the first sighting.
            let start = l.hasIncoming ? l.position : t.points[l.start], from = l.hasIncoming ? l.time : t.times[l.start]
            let bounce = BallTracker.bounces(in: t, frameDiagonal: diag).first { $0.index > l.start + 2 }?.index ?? t.count
            let samples = (l.start..<t.count).filter { $0 < bounce && t.times[$0] >= from && t.times[$0] - from <= 0.35 }
                .map { (time: t.times[$0] - from, point: t.points[$0]) }
            let away = court.flatMap { c in c.place(at: l.frame).map { c.camera.depth(of: Vec3($0.x, heightM / 2, $0.y)) } } ?? focal * heightM / kin.heightPx[l.frame]
            return BallFlightFitter.fit(samples: samples, start: start, distance: away + offset,
                                        focal: focal, center: pictureCenter, noise: max(1.2, 0.0009 * diag), heading: heading)
        }
        func launch(of w: SwingWindow, side: Side) -> BallLaunch? {
            w.launch ?? handLaunch(at: w.contact, tracks: ballTracks, kin: kin, dominant: side)
        }
        let flights = rawSwings.compactMap { w in launch(of: w, side: w.side).flatMap { flight(of: $0) } }
        viewEstimate = ViewClassifier.refine(viewEstimate, kin: kin, contacts: rawSwings.map(\.contact), flights: flights,
                                              serveShare: rawSwings.isEmpty ? 0 : Double(rawSwings.filter { StrokeClassifier.isOverhead($0, kin: kin, side: $0.side) }.count) / Double(rawSwings.count))
        var viewConfidence = 1.0
        /// For rules that only hold from the side: 0 if that is where the camera only might be.
        var certainSideness = sideness(view)
        if !viewIsKnown {
            view = viewEstimate.view
            viewConfidence = viewEstimate.confidence
            if viewConfidence < 0.6 {
                warnings.append("Camera position auto-detected as “\(view.displayName)” with low confidence — set it manually for better results.")
            }
            certainSideness = viewConfidence >= 0.65 ? sideness(view) : 0
            let rear = viewConfidence >= 0.65 && view.isEndOn ? isRear(view) : nil
            launches = contacts(sideness: sideness(view), rear: rear)
            possible = doubtful(sideness: sideness(view), rear: rear)
            rawSwings = StrokeDetector.detect(kin: kin, side: nil, launches: launches, possible: possible, turns: turns(view, confidence: viewConfidence, side: nil), ball: ballPositions,
                                              passing: passing, sideness: certainSideness, isAtNet: isAtNet)
        }

        // 5. Handedness.
        let tosses = launches.filter { $0.height > 1.15 }.compactMap { BallContacts.toss(before: $0.time, hit: $0.position, tracks: ballTracks, kin: kin) }
        let looks = view.isEndOn ? 0 : settings.cameraOnRight.map { $0 ? 1 : -1 } ?? ViewClassifier.facing(kin: kin, swings: rawSwings, dominant: nil, flights: flights)
        let detectedHand = StrokeDetector.dominantSide(kin: kin, swings: rawSwings, tosses: tosses, rear: viewConfidence >= 0.65 && view.isEndOn ? isRear(view) : nil, facing: looks)
        var dominant: Side
        var handDetected = false
        if let declared = settings.handedness.side {
            dominant = declared
            // If the data strongly disagrees, the pose model has probably mirrored left and right
            // (it can happen when the player is seen from behind): flip the labels.
            if let e = detectedHand, e.side != declared, e.confidence >= 0.7, e.isStrong, rawSwings.count >= 2 {
                frames = frames.map { $0?.mirroredLabels() }
                series = PoseSeries(frames: frames, times: realTimes, sampleRate: sampleRate, editFrames: edits)
                kin = Kinematics(series: series)
            }
        } else {
            dominant = detectedHand?.side ?? .right
            handDetected = detectedHand != nil
        }

        // 6. Strokes.
        func corrected(_ w: SwingWindow) -> StrokeType? { settings.correctedType(at: scan.times[w.contact]) }
        var swings = StrokeDetector.detect(kin: kin, side: dominant, launches: launches, possible: possible, turns: turns(view, confidence: viewConfidence, side: dominant), ball: ballPositions,
                                           passing: passing, sideness: certainSideness, isAtNet: isAtNet)
        launches = BallContacts.merge(launches, swings.compactMap(\.launch))
        // Seen from behind or in front, a groundstroke takes the hand across the body, and up or down. A hand that does neither,
        // and no ball that leaves: that was only an arm swinging along while running.
        if view.isEndOn {
            swings = swings.filter { w in
                w.launch != nil || isAtNet(w.contact) || StrokeDetector.rise(kin, side: dominant, around: w.contact) >= 0.15
                    || StrokeDetector.crossing(w, kin: kin, side: dominant, rear: isRear(view)) != nil || corrected(w) != nil
            }
        }
        // Nobody hits two balls within a second. If two swings are that close, one is the other's toss,
        // take-back or finish: the one that sent the ball off counts.
        let shots = swings.map { w -> Double in
            guard let l = launch(of: w, side: dominant) else { return 0 }
            if let f = flight(of: l), f.speedError < 0.25 * f.speed { return f.speed }
            return l.speed * heightM
        }
        swings = swings.indices.filter { i in
            !swings.indices.contains { j in
                j != i && abs(swings[i].contact - swings[j].contact) < Int(1.0 * sampleRate) && shots[j] >= 10 && shots[i] < 0.5 * shots[j]
            }
        }.map { swings[$0] }
        func toss(of w: SwingWindow) -> BallToss? {
            BallContacts.toss(before: w.launch?.time ?? kin.times[w.contact], hit: w.launch?.position, tracks: ballTracks, kin: kin)
        }
        // A serve starts with the toss. Whatever the hands did just before (bouncing the ball, taking the racket
        // back, the toss itself) belongs to it, unless it sent a ball off. Around the moment the toss leaves the hand
        // even that only is the toss: a high one starts as fast as a soft shot.
        swings = swings.filter { w in
            let sentOff = launch(of: w, side: dominant).map { $0.speed * heightM >= 8 } ?? false
            return !swings.contains { serve in
                guard serve.contact > w.contact, kin.times[serve.contact] - kin.times[w.contact] < 3.5,
                      StrokeClassifier.isOverhead(serve, kin: kin, side: dominant), let toss = toss(of: serve) else { return false }
                return !sentOff || abs(kin.times[w.contact] - toss.releaseTime) < 0.45
            }
        }
        if settings.content == .serves {
            swings = swings.filter { StrokeClassifier.isOverhead($0, kin: kin, side: dominant) || corrected($0) != nil }
        }
        /// Which of the strokes somebody has looked up this one is.
        func known(_ w: SwingWindow) -> AnalysisSettings.KnownStroke? {
            settings.knownStrokes?.min { abs($0.time - scan.times[w.contact]) < abs($1.time - scan.times[w.contact]) }
        }
        if let all = settings.knownStrokes {
            swings = all.compactMap { k in
                swings.filter { known($0) == k && abs(scan.times[$0.contact] - k.time) < 0.4 }.min { abs(scan.times[$0.contact] - k.time) < abs(scan.times[$1.contact] - k.time) }
            }.sorted { $0.contact < $1.contact }
        }
        // Behind / in front the camera is taken as square-on; for side and diagonal views, which
        // side of the player it is on matters for several measurements.
        var usualGeometry = ViewGeometry(view: view, squareness: squareness(view))
        usualGeometry.imageCenterX = pictureCenter.x
        usualGeometry.focalPx = focal
        if !view.isEndOn {
            usualGeometry.facing = settings.cameraOnRight.map { $0 ? 1 : -1 }
                ?? ViewClassifier.facing(kin: kin, swings: swings, dominant: dominant, flights: flights)
        }
        let medianPeak = swings.count >= 3 ? Stats.median(swings.map(\.peakSpeed)) : nil

        let courtH = court == nil ? settings.court?.imageToCourt : nil
        /// Where a ball seen there when it bounced touched the ground.
        func ground(ofBallAt p: Vec2) -> Vec2? {
            if let c = court?.camera { return c.place(at: p, height: BallPhysics.radius).map { Vec2($0.x, $0.z) } }
            return courtH.flatMap { CourtModel.groundPoint(ofBallAt: p, imageToCourt: $0) }
        }
        let follower = court.map {
            ShotFollower(camera: $0.camera, tracks: ballTracks, times: realTimes, clear: scan.ballCandidates, faint: scan.faintBalls, diagonal: diag, playerHeight: heightM)
        }
        var ballEvents: [BallEvent] = []
        for t in ballTracks {
            for b in BallTracker.bounces(in: t, frameDiagonal: diag) where !launches.contains(where: { abs($0.time - t.times[b.index]) < 0.07 }) {
                // A ball right at a hand is being held, bounced or tossed.
                let f = kin.series.frame(at: t.times[b.index])
                let atHand = Side.allCases.contains { (kin.series.point(.wrist($0), f)?.distance(to: b.position) ?? .infinity) < 0.25 * kin.heightPx[f] }
                if atHand { continue }
                ballEvents.append(BallEvent(kind: .bounce, time: t.times[b.index] * factor, position: b.position, courtPosition: ground(ofBallAt: b.position)))
            }
        }

        // 7. What each stroke was, and when exactly the ball was hit.
        struct Stroke {
            var detected: SwingWindow, window: SwingWindow
            var geometry: ViewGeometry
            var type: StrokeClassifier.Result
            var isEdited: Bool
            var toss: TossFlight?
            var launch: BallLaunch?
        }
        /// How much later than seen the hits are heard: where the ball shows some of them, that tells for this very recording.
        let sounds = factor == 1 ? scan.sounds ?? [] : []
        func usualDelay(at f: Int) -> Double { HitSound.delay(distance: focal * heightM / kin.heightPx[f]) }
        let lags = swings.compactMap { w -> Double? in
            guard let l = w.launch, l.hasIncoming, let time = HitSound.contact(near: l.time, delay: usualDelay(at: l.frame), in: sounds) else { return nil }
            return time - l.time
        }
        let lag = lags.count >= 2 ? (Stats.median(lags) ?? 0).clamped(to: -0.1...0.1) : 0
        /// The moment of the hit by its sound, real time.
        func heard(near f: Int) -> Double? { HitSound.contact(near: kin.times[f], delay: usualDelay(at: f) + lag, in: sounds) }
        var found: [Stroke] = []
        var previousContact: Int? = nil
        for detected in swings {
            var w = detected
            // Nothing beyond a cut in the video belongs to it.
            if let cut = series.breaks.last(where: { $0 <= w.contact }) { w.start = max(w.start, cut); w.backswingEnd = max(w.backswingEnd, w.start) }
            if let cut = series.breaks.first(where: { $0 > w.contact }) { w.end = max(w.contact, min(w.end, cut - 1)) }
            // A ball that came into sight only after it was hit: the hand tells when that was.
            if let l = w.launch, !l.hasIncoming, view.isEndOn, !StrokeClassifier.isOverhead(w, kin: kin, side: dominant),
               let s = StrokeDetector.crossing(w, kin: kin, side: dominant, rear: isRear(view)), s.contact < w.contact - Int(0.05 * sampleRate) {
                w.contact = max(w.backswingEnd + 1, s.contact)
            }
            let geometry = court?.geometry(at: w.contact, view: view) ?? usualGeometry
            var cls = StrokeClassifier.classify(w, kin: kin, geometry: geometry, dominant: dominant,
                                                previousContact: previousContact, medianPeakSpeed: medianPeak,
                                                toss: toss(of: w), place: court?.place(at: w.contact))
            var edited = false
            switch settings.content {
            case .serves?: cls = StrokeClassifier.Result(type: .serve, confidence: 1)
            case .rally? where cls.type == .serve: cls = StrokeClassifier.Result(type: .overhead, confidence: 1)
            default: break
            }
            if let known = known(detected) { cls = StrokeClassifier.Result(type: known.type, confidence: 1) }
            if let override = corrected(detected) {
                cls = StrokeClassifier.Result(type: override, confidence: 1)
                edited = true
            }
            // The ball gives the exact contact; without it, serves are refined to the hand's highest point, and strokes seen
            // from behind to where it is furthest out. From the side the turn of the trunk tells.
            if let turn = w.turn {
                let hit = BodySwing.contact(start: turn.start, passing: turn.passing, type: cls.type, sampleRate: sampleRate)
                w.contact = max(w.backswingEnd + 1, min(hit, kin.frameCount - 1))
                w.end = max(w.end, w.contact + 1)
                if !cls.type.isOverhead, w.launch == nil, let moving = StrokeDetector.movingHand(near: w.contact, kin: kin, side: dominant) {
                    w.contact = max(w.backswingEnd + 1, moving)
                    w.end = max(w.end, w.contact + 1)
                }
            }
            if cls.type.isOverhead, w.launch == nil { w = StrokeDetector.refineOverheadContact(w, kin: kin, side: dominant) }
            if cls.type.isGroundstroke, w.launch == nil, view.isEndOn, let s = StrokeDetector.crossing(w, kin: kin, side: dominant, rear: isRear(view)) {
                w.contact = max(w.backswingEnd + 1, s.contact)
                w.end = max(w.end, w.contact + 1)
            }
            // Where a toss can be followed to its end, that end is the contact.
            var tossed: TossFlight? = nil
            if cls.type == .serve {
                tossed = BallContacts.tossFlight(before: w.launch?.time ?? kin.times[w.contact], hit: w.launch?.position, tracks: ballTracks, kin: kin)
                if w.launch == nil, let end = tossed?.contactTime {
                    w.contact = max(w.backswingEnd + 1, kin.series.frame(at: end))
                    w.end = max(w.end, w.contact + 1)
                }
            }
            // A ball seen coming and going, or a toss followed to its end, gives the moment within a picture or so. Otherwise the crack
            // of the hit does; the hand, a blur just then, can be a quarter of a second off.
            if !(w.launch?.hasIncoming ?? false), tossed?.contactTime == nil, let time = heard(near: w.contact) {
                let contact = kin.series.frame(at: time).clamped(to: 1...max(1, n - 2))
                if abs(kin.times[contact] - kin.times[w.contact]) > 0.04 {
                    let phases = StrokeDetector.phases(around: contact, speed: kin.wristSpeed(dominant), peak: w.peakSpeed, sampleRate: sampleRate)
                    (w.start, w.backswingEnd, w.end) = phases
                    if let cut = series.breaks.last(where: { $0 <= contact }) { w.start = max(w.start, cut); w.backswingEnd = max(w.backswingEnd, w.start) }
                    if let cut = series.breaks.first(where: { $0 > contact }) { w.end = min(w.end, cut - 1) }
                }
                w.contact = contact
                w.backswingEnd = min(w.backswingEnd, contact - 1)
                w.start = min(w.start, w.backswingEnd)
                w.end = max(w.end, contact + 1)
            }
            if let known = known(detected), let exact = scan.times.indices.min(by: { abs(scan.times[$0] - known.time) < abs(scan.times[$1] - known.time) }) {
                w.contact = exact.clamped(to: 1...max(1, kin.frameCount - 2))
                w.backswingEnd = min(w.backswingEnd, w.contact - 1)
                w.start = min(w.start, w.backswingEnd)
                w.end = max(w.end, w.contact + 1)
            }
            previousContact = w.contact
            found.append(Stroke(detected: detected, window: w, geometry: geometry, type: cls, isEdited: edited, toss: tossed, launch: launch(of: w, side: dominant)))
        }

        // The ball's way over the court. That takes some calculating: all strokes at the same time.
        var courtFlights = [CourtFlight?](repeating: nil, count: found.count)
        if let follower, let court {
            let jobs = found.map { s in s.launch.flatMap { l in court.place(at: l.frame).map { (launch: l, type: s.type.type, feet: $0) } } }
            courtFlights.withUnsafeMutableBufferPointer { out in
                nonisolated(unsafe) let out = out
                DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
                    guard let job = jobs[i], let f = follower.follow(job.launch, type: job.type, feet: job.feet, dominant: dominant),
                          f.speedError < 0.2 * f.speed, f.speed > 3, f.speed < 75 else { return }
                    out[i] = f
                }
            }
        }

        // 8. Assess each stroke. Measuring them takes some calculating too.
        var measured = [(values: [MetricKey: Double], sights: [MetricKey: Sight], missing: [MetricKey: Unmeasured.Reason])](repeating: ([:], [:], [:]), count: found.count)
        let bodyLooks = (scan.looks ?? []).filter { $0.shoulders != nil }, reads = found.map { known($0.window)?.turn }
        measured.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            let dominant = dominant, found = found, kin = kin, reads = reads
            DispatchQueue.concurrentPerform(iterations: found.count) { i in
                out[i] = MetricExtractor.measure(found[i].window, type: found[i].type.type, kin: kin, geometry: found[i].geometry, dominant: dominant,
                                                 heightMeters: heightM, court: court, looks: bodyLooks, read: reads[i])
            }
        }
        var strokes: [StrokeResult] = []
        var splitCount = 0, splitKnown = 0
        for (i, stroke) in found.enumerated() {
            let w = stroke.window, cls = stroke.type, geometry = stroke.geometry
            var (values, sights, missing) = measured[i]
            sights = sights.mapValues { $0.slowed(by: factor) }
            var serve: ServeAnalyzer.Result? = nil
            if cls.type == .serve {
                serve = ServeAnalyzer.analyze(w, kin: kin, geometry: geometry, dominant: dominant, heightMeters: heightM,
                                              toss: stroke.toss, timeScale: factor, court: court)
                if let serve {
                    values.merge(serve.values) { $1 }
                    sights.merge(serve.sights) { $1 }
                    if values[.ballContactHeight] != nil { values[.contactHeight] = nil }      // the ball itself says it better
                }
            }

            let hop = cls.type == .serve ? nil : SplitStepDetector.find(kin: kin, contact: w.contact), split = hop.map { $0.frame != nil }
            if let split {
                splitKnown += 1
                if split { splitCount += 1 }
                values[.splitStep] = split ? 1 : 0
                sights[.splitStep] = hop?.frame.map { Sight(time: scan.times[$0]) }
            } else { missing[.splitStep] = kin.times[w.contact] - kin.times[0] < 1.9 ? .tooShort : .unsure }

            // Ball speed right after contact.
            var ballSpeed: Double? = nil, isRough = false, shot: ShotDetail? = nil
            if let launch = stroke.launch, let follower, let f = courtFlights[i] {
                // Over the court the whole flight can be followed.
                ballSpeed = f.speed
                isRough = f.speedError > 0.08 * f.speed || !(f.bounceSeen || launch.hasIncoming)
                shot = follower.detail(f, timeScale: factor)
                ballEvents.append(BallEvent(kind: .hit, time: scan.times[w.contact], position: launch.position, courtPosition: shot?.contact))
                if f.bounceSeen, let landing = f.landing, let after = f.landingTime, let p = follower.camera.project(Vec3(landing.x, BallPhysics.radius, landing.y)) {
                    let time = (launch.time + after) * factor
                    ballEvents.removeAll { $0.kind == .bounce && abs($0.time - time) < 0.15 * factor }
                    ballEvents.append(BallEvent(kind: .bounce, time: time, position: p, courtPosition: landing))
                }
            } else if let launch = stroke.launch {
                // The ball is hit about an arm and a racket away from the body: nearer to the camera or further off.
                let offset = geometry.contactDepth(of: cls.type, dominant: dominant) * heightM
                let bodyDistance = focal * heightM / kin.heightPx[w.contact]
                ballEvents.append(BallEvent(kind: .hit, time: scan.times[w.contact], position: launch.position, courtPosition: nil))
                if let courtH, let bounce = ballEvents.filter({ $0.kind == .bounce && $0.time > scan.times[w.contact] && $0.time - scan.times[w.contact] < 2.0 * factor
                       && ($0.courtPosition?.y ?? 0) > CourtModel.netY }).min(by: { $0.time < $1.time }),
                   let bouncePos = bounce.courtPosition, let feet = kin.series.point(.root, w.contact),
                   let player = courtH.apply(Vec2(feet.x, kin.groundY[w.contact])), geometry.squareness > 0.5 {
                    // From contact to the bounce on the calibrated court, allowing for air drag. The ball is hit in
                    // front of the feet, and comes down from where it was hit.
                    let dt = bounce.time / factor - launch.time
                    let along = max(1, bouncePos.distance(to: player) - (geometry.isRear ? 1 : -1) * offset * geometry.squareness)
                    let height = launch.height.isFinite ? launch.height.clamped(to: 0...2) * heightM : 1
                    if dt > 0.1 { ballSpeed = BallPhysics.launchSpeed(distance: (along * along + height * height).squareRoot(), time: dt) }
                } else if let f = flight(of: launch, offset: offset), f.speedError < 0.15 * f.speed {
                    ballSpeed = f.speed
                } else if let f = flight(of: launch, offset: offset, heading: (geometry.shotAngle, 12)), f.speedError < 0.2 * f.speed {
                    ballSpeed = f.speed
                } else if geometry.sideness >= 0.65 {
                    // From the side the ball flies roughly along the image plane at the player's distance;
                    // on a diagonal it also moves towards / away from the camera, which is added back.
                    ballSpeed = launch.speed * heightM / max(0.65, geometry.sideness) * max(0.7, 1 + offset / bodyDistance)
                }
                isRough = true
                if let v = ballSpeed, !(v > 3 && v < 75) { ballSpeed = nil }
            }
            if let ballSpeed { values[.ballSpeed] = ballSpeed }
            // How high the ball was hit is better known from its flight than from the hand.
            if let shot, !cls.type.isOverhead {
                values[.contactHeight] = shot.contactHeight / heightM
                sights[.contactHeight] = Sight(time: scan.times[w.contact], onBall: true)
            }

            // Where the serve bounced, and whether that was in the service box diagonally opposite.
            if let landing = shot?.landing, let shot, shot.bounceSeen || (shot.landingError ?? .infinity) < 0.8, var detail = serve?.detail {
                detail.landing = landing
                let isIn = CourtModel.serveWasIn(landing, error: Vec2(shot.bounceSeen ? 0.12 : 0.3, max(0.2, shot.landingError ?? 1)), serverX: court?.place(at: w.contact)?.x ?? 0)
                detail.landedIn = shot.clearsNet == false ? false : isIn == true && shot.clearsNet == nil ? nil : isIn
                serve?.detail = detail
            } else if var detail = serve?.detail, let courtH, let bounce = ballEvents.filter({ $0.kind == .bounce && $0.time > scan.times[w.contact] + 0.15 * factor
                   && $0.time < scan.times[w.contact] + 1.6 * factor && $0.courtPosition != nil }).min(by: { $0.time < $1.time }),
               let server = courtH.apply(detail.frontFoot) {
                detail.landing = bounce.courtPosition
                detail.landedIn = CourtModel.serveWasIn(ballAt: bounce.position, pixelError: max(1.5, 0.001 * diag), serverX: server.x, imageToCourt: courtH)
                serve?.detail = detail
            }

            if view.isEndOn { missing[.contactInFront] = .view }
            let assessed = QualityScorer.assess(type: cls.type, values: values, view: view, sights: sights, missing: missing)
            let finish = MetricExtractor.finish(w, type: cls.type, kin: kin, dominant: dominant)
            let start = min(scan.times[w.start], serve?.start ?? .infinity), end = max(scan.times[w.end], serve?.end ?? scan.times[finish])
            strokes.append(StrokeResult(
                id: i + 1, type: cls.type, typeConfidence: cls.confidence, typeEditedByUser: stroke.isEdited,
                startTime: start, backswingEndTime: scan.times[w.backswingEnd],
                contactTime: scan.times[w.contact], endTime: end, contactFrame: stroke.detected.contact,
                detectedTime: scan.times[stroke.detected.contact],
                peakHandSpeed: values[.handSpeed] ?? 0,
                ballSpeed: ballSpeed, splitStep: split,
                metrics: assessed.metrics, score: assessed.score, categoryScores: assessed.categories, tips: assessed.tips,
                measuredShare: assessed.measuredShare,
                moments: serve?.moments ?? [KeyMoment(kind: .start, time: start), KeyMoment(kind: .racketBack, time: scan.times[w.backswingEnd]),
                                            KeyMoment(kind: .contact, time: scan.times[w.contact]), KeyMoment(kind: .finish, time: scan.times[finish])],
                serve: serve?.detail, shot: shot, ballSpeedIsRough: ballSpeed == nil ? nil : isRough, unmeasured: assessed.unmeasured))
        }
        QualityScorer.reviewAll(&strokes, settings: settings)
        // A ball coming at the player and going back can look like a bounce: contacts win.
        ballEvents.removeAll { e in e.kind == .bounce && strokes.contains { abs($0.contactTime - e.time) < 0.07 * factor } }
        ballEvents.sort { $0.time < $1.time }

        // 9. Movement.
        var (movement, _) = MovementAnalyzer.analyze(kin: kin, video: scan.video, settings: settings, camera: court?.camera, height: heightM, timeScale: factor)
        movement.splitStepRate = splitKnown > 0 ? Double(splitCount) / Double(splitKnown) : nil

        // 10. Series for charts and the overlay timeline.
        let handSpeed = kin.wristSpeed(dominant, relative: false).map { $0.isFinite ? $0 * heightM : 0 }
        let handSeries = Signal.downsample(times: scan.times, values: handSpeed, maxPoints: 800)
        var timeline: [TimelineFrame] = []
        timeline.reserveCapacity(n)
        let balls = BallTracker.filled(ballPositions, tracks: ballTracks)
        for f in 0..<n {
            let sk = series.skeleton(at: f)
            timeline.append(TimelineFrame(t: scan.times[f], skeleton: sk.detectedCount >= 4 ? sk : nil, ball: balls[f]))
        }

        // 11. Quality-of-input warnings.
        if sampleRate < 50 {
            warnings.append("Recorded at \(Int(sampleRate.rounded())) fps: fast swings are blurred and hand speed is underestimated. Use 60 fps or slow-motion (120/240 fps) if you can.")
        }
        if let medH = Stats.median(kin.heightPx), medH < 0.2 * scan.video.displayHeight {
            warnings.append("The player is small in the frame. Move the camera closer or zoom in so you fill at least a quarter of the frame height.")
        }
        if swings.isEmpty {
            warnings.append("No strokes were detected. Make sure the video shows you hitting and your hitting arm is visible.")
        }
        if settings.playerHeightCm == nil, measuredHeight == nil {
            warnings.append("Speeds assume a player height of 175 cm. Enter your height for accurate values.")
        }
        if court == nil, scan.ballTracked, !strokes.isEmpty {
            warnings.append("The lines of the court weren't found in the picture, so ball speeds are rough and landing spots are missing. Mark the court, or film with the whole near half of the court in view.")
        }
        if let typed = settings.playerHeightCm, let seen = court?.playerHeight, abs(seen * 100 / typed - 1) > 0.1 {
            warnings.append("Measured against the court you are about \(Int((seen * 100).rounded())) cm tall, but your height is set to \(Int(typed.rounded())) cm. Please check it, and whether the court's lines are marked where they really are.")
        }
        // A tossed ball falls at a known rate. If it seems to fall far too fast or too slowly, the height or the playback speed is wrong.
        let falls = strokes.compactMap { st -> Double? in
            guard st.type == .serve, let toss = BallContacts.tossFlight(before: st.contactTime / factor, tracks: ballTracks, kin: kin), toss.isRuler else { return nil }
            let px = kin.heightPx[kin.series.frame(at: toss.peakTime)]
            return px.isFinite && px > 1 ? toss.playerHeight(heightPx: px, nearer: 1) / heightM : nil
        }
        if let ratio = Stats.median(falls), !(0.8...1.25).contains(ratio) {
            warnings.append("The tossed ball falls \(ratio > 1 ? "more slowly" : "faster") than it should for a player of \(Int((heightM * 100).rounded())) cm. Please check your height\(factor > 1 || ratio > 1.25 ? " and the slow-motion setting" : "").")
        }

        let summary = QualityScorer.summarize(strokes)
        return AnalysisReport(
            createdAt: Date(), video: scan.video, settings: settings, cameraView: view, cameraViewConfidence: viewConfidence,
            handedness: dominant, handednessDetected: handDetected, heightMeters: heightM,
            heightAssumed: settings.playerHeightCm == nil && measuredHeight == nil, analyzedFrameRate: sampleRate,
            strokes: strokes, movement: movement, summary: summary, handSpeedSeries: handSeries,
            ballEvents: ballEvents, timeline: timeline, warnings: warnings, playerCoverage: coverage,
            court: court?.camera, heightMeasured: measuredHeight == nil ? nil : true,
            receiverServes: settings.trackBall ? RallyDetector.receiverServes(scan: scan, court: court?.camera, strokes: strokes,
                timeline: timeline, factor: factor, events: ballEvents, breaks: settings.playBreaks ?? []) : [],
            netDrops: settings.trackBall ? court.map {
                NetDrop.detect(scan: scan, camera: $0.camera, timeline: timeline, factor: factor, edits: edits)
            } : nil)
    }

    /// A ball leaving the hitting hand too slowly for `BallContacts` to call it a hit on its own, but
    /// at the moment of a stroke found from the hand (soft volleys, drop shots, balls hit away from the camera).
    private static func handLaunch(at c: Int, tracks: [BallTrack], kin: Kinematics, dominant: Side) -> BallLaunch? {
        guard let hand = kin.series.point(.wrist(dominant), c), kin.heightPx[c] > 1,
              let out = BallTracker.outgoingVelocity(tracks: tracks, contactTime: kin.times[c], hand: hand, maxDistance: 0.75 * kin.heightPx[c])
        else { return nil }
        return BallLaunch(time: kin.times[c], frame: c, position: hand, velocity: out.velocity,
                          speed: out.velocity.length / kin.heightPx[c],
                          height: kin.height(.wrist(dominant), c) ?? .nan, hasIncoming: false, track: out.track, start: out.start)
    }

    // MARK: Convenience

    /// Scan + analyze in one go.
    public static func run(url: URL, settings: AnalysisSettings, poseProvider: PoseProvider? = nil,
                           progress: ProgressHandler? = nil) async throws -> (ScanResult, AnalysisReport) {
        let scan = try await scan(url: url, settings: settings, poseProvider: poseProvider) { p in progress?(AnalysisProgress(stage: p.stage, fraction: 0.75 * p.fraction)) }
        // Players that are only drawn have no body to look at.
        let (whole, report) = try await complete(scan, url: url, settings: settings, drawn: poseProvider) { p in progress?(AnalysisProgress(stage: p.stage, fraction: 0.75 + 0.25 * p.fraction)) }
        progress?(AnalysisProgress(stage: "Done", fraction: 1))
        return (whole, report)
    }
}

extension AnalysisReport {
    /// The analyzed frame that is on screen at `time`.
    public func timelineFrame(at time: Double) -> TimelineFrame? { timelineIndex(at: time).map { timeline[$0] } }

    func timelineIndex(at time: Double) -> Int? {
        guard !timeline.isEmpty else { return nil }
        // A picture stays on screen until the next one comes. Not every picture has to have been analyzed, so
        // this looks for the one nearest to when the picture on screen began.
        let picture = 1 / max(1, video.frameRate), time = time - picture / 2 + min(0.001, picture / 4)
        var lo = 0, hi = timeline.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if timeline[mid].t < time { lo = mid + 1 } else { hi = mid }
        }
        if lo > 0 && abs(timeline[lo - 1].t - time) < abs(timeline[lo].t - time) { lo -= 1 }
        return lo
    }

    /// Recent ball positions (for drawing a short trail), as they lie in the picture at that time.
    public func ballTrail(at time: Double, duration: Double = 0.25) -> [Vec2] {
        let trail = frames(from: time - duration, to: time)
        guard motion != nil, let now = timelineIndex(at: time) else { return trail.compactMap(\.ball) }
        return trail.indices.compactMap { i in trail[i].ball.flatMap { carried($0, from: i, to: now) } }
    }

    /// Whether the ball is known in the very picture that is on screen, and not only a moment before.
    public func isBallSeen(at time: Double) -> Bool { timelineFrame(at: time)?.ball != nil }

    /// The moment whose picture `court` belongs to, if the camera moved.
    public var fixedTime: Double? { motion.flatMap { timeline.indices.contains($0.frame) ? timeline[$0.frame].t : nil } }

    /// Where something that was seen there in one analysed frame lies in the picture of another: only another place if the
    /// camera moved.
    func carried(_ p: Vec2, from a: Int, to b: Int) -> Vec2? { motion.map { $0.map(from: a, to: b).apply(p) } ?? p }

    /// A shot's way through the air as it lies in the picture at a time.
    func path(of shot: ShotDetail, at time: Double) -> [Vec2] {
        guard let motion, let now = timelineIndex(at: time) else { return shot.path }
        let h = motion.fromFixed(now)
        return shot.path.map { h.apply($0) ?? $0 }
    }

    /// The stroke whose window contains `time`.
    public func stroke(at time: Double) -> StrokeResult? {
        strokes.first { time >= $0.startTime - 0.05 && time <= $0.endTime + 0.3 }
    }

    /// The stroke whose ball is in the air at `time`, or has just come down.
    public func flight(at time: Double) -> StrokeResult? {
        guard let s = strokes.last(where: { $0.contactTime <= time + 0.002 }) else { return nil }
        let air = (s.shot?.flightTime ?? 0.8).clamped(to: 0.3...2.5)
        return time <= s.contactTime + (air + 0.8) * max(1, settings.slowMotionFactor) ? s : nil
    }
}

/// Tries again for a few seconds if something fails. The hardware that finds bodies is shared: on a phone the
/// system withholds it from an app that isn't on screen, and that must not end a long analysis.
private func insist<T>(_ work: () throws -> T) throws -> T {
    for _ in 0..<12 {
        if let result = try? work() { return result }
        Thread.sleep(forTimeInterval: 0.5)
    }
    return try work()
}

/// Runs two jobs at the same time and returns when both are done.
/// Neither may touch anything that the other one changes: that is what makes `nonisolated(unsafe)` safe here.
private func sideBySide(_ a: () -> Void, _ b: () -> Void) {
    withoutActuallyEscaping(a) { a in
        withoutActuallyEscaping(b) { b in
            nonisolated(unsafe) let jobs = [a, b]
            DispatchQueue.concurrentPerform(iterations: 2) { i in autoreleasepool { jobs[i]() } }
        }
    }
}
