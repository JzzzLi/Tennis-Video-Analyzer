import Foundation

/// Point detection uses the uncut recording. Times below are real seconds so that a slow-motion
/// import and its normal-speed equivalent make the same decisions.
struct RallyDetector {
    private struct Bin {
        var flight = false
        var wide = 0, seen = 0
        var running = false
        var ready: Bool { seen > 0 && wide * 2 >= seen }
    }
    private let scale: Double
    private let report: AnalysisReport
    private var bins: [Bin]
    private let step = 0.25

    init(_ report: AnalysisReport) {
        self.report = report
        scale = max(1, report.settings.slowMotionFactor)
        bins = Array(repeating: Bin(), count: max(1, Int(report.video.duration / scale / step) + 1))
        let h = report.video.displayHeight
        let baseline = report.court?.project(Vec3(0, 0, CourtModel.length))
        let upperCourt = report.cameraView == .back ? (baseline?.y ?? 0.44 * h) + 0.035 * h : 0.78 * h
        var ball: (Double, Vec2)?, player: (Double, Vec2)?
        for (f, frame) in report.timeline.enumerated() {
            let time = frame.t / scale, i = Int(time / step)
            guard bins.indices.contains(i) else { continue }
            let transform = report.motion?.toFixed(f)
            if let p = frame.ball {
                let q = transform?.apply(p) ?? p
                if let (t, a) = ball, time - t <= 0.24 {
                    let dt = time - t, distance = a.distance(to: q)
                    // A ball travelling across the court, not repeated bounces at the server's feet.
                    if dt >= 0.075, min(a.y, q.y) < upperCourt,
                       distance > 0.135 * h * dt, distance < 3.5 * h * dt {
                        bins[i].flight = true
                    }
                }
                if ball == nil || time - (ball?.0 ?? 0) >= 0.12 { ball = (time, q) }
            }
            guard let body = frame.skeleton, let hip = body.rootPoint, let neck = body.neckPoint else { continue }
            let torso = hip.distance(to: neck)
            guard torso > h * 0.025 else { continue }
            let q = transform?.apply(hip) ?? hip
            if let (t, a) = player, time - t >= 0.12, time - t < 0.3 {
                let speed = a.distance(to: q) / (torso * (time - t))
                if speed > 3.2, speed < 16 { bins[i].running = true }
            }
            if player == nil || time - (player?.0 ?? 0) >= 0.16 { player = (time, q) }
            if let left = body[.leftAnkle], let right = body[.rightAnkle] {
                bins[i].seen += 1
                if abs(left.x - right.x) > 0.82 * torso { bins[i].wide += 1 }
            }
        }
    }

    private func window(_ from: Double, _ to: Double) -> ArraySlice<Bin> {
        let lo = min(bins.count, max(0, Int(floor(from / step))))
        return bins[lo..<max(lo, min(bins.count, Int(ceil(to / step))))]
    }

    /// Evidence must continue *through* the gap. A lob, a chase out of frame or an opponent's
    /// return can account for a missed swing. A pair of isolated hits cannot keep a point alive.
    private func continuous(_ a: Double, _ b: Double) -> Bool {
        if b - a <= 3.75 { return true }
        var last = a, lastFlight = a
        for i in window(a, b).indices {
            let t = Double(i) * step
            if t - last > 2.6 || t - lastFlight > 4.5 { return false }
            if bins[i].flight { lastFlight = t }
            if bins[i].running || bins[i].flight { last = t }
        }
        return b - last <= 2.6 && b - lastFlight <= 4.5
    }

    /// Keep the ball's last flight and the chase after the final measured hit. Stop on a
    /// period of inactivity. Walking to collect a ball cannot extend the point on its own.
    private func lastPlay(after contact: Double, before limit: Double) -> Double {
        var last = contact, flight = contact
        for i in window(contact, limit).indices {
            let t = Double(i) * step
            if t - last > 2.15 || t - flight > 3.1 { break }
            let sample = bins[i]
            if sample.flight { flight = t; last = t }
            else if sample.running && t - flight < 1.5 { last = t }
        }
        return last
    }

    private func competitive(_ s: StrokeResult) -> Bool {
        if s.type == .serve || s.typeEditedByUser { return true }
        let t = s.contactTime / scale
        let around = window(t - 1.0, t + 0.45)
        let engaged = around.contains { $0.ready || $0.running }
        let incoming = window(t - 1.65, t - 0.15).contains { $0.flight }
        let pace = s.ballSpeed ?? 0
        if pace >= 14 { return true }
        if pace == 0 && s.splitStep != true && report.settings.trackBall {
            if !incoming && s.type == .overhead && (s.metric(.contactHeight)?.value ?? 0) < 0.95 { return false }
            // A ball being handed back can have a clear incoming track. Look for a player
            // standing upright with feet together and no evidence of a purposeful return.
            let standing = report.cameraView.isEndOn && !engaged && around.filter { $0.seen > 0 }.count >= 3
            if (!incoming || standing) && (s.metric(.legLoad)?.value ?? 1) < 0.1 && s.peakHandSpeed < 7 { return false }
        }
        if pace < 8 && s.peakHandSpeed < 4 && (s.metric(.contactHeight)?.value ?? 0) < 0.25 { return false }
        if pace > 0 && pace < 8 && !incoming { return false }
        let incomingFlight = window(t - 1.65, t - 0.35).filter(\.flight).count >= 2
        if incomingFlight && (engaged || s.peakHandSpeed >= 4 || s.shot != nil) { return true }
        if engaged && (s.peakHandSpeed >= 7 || pace >= 9 || s.splitStep == true) { return true }
        if report.cameraView.isEndOn && report.settings.trackBall && !incomingFlight && s.splitStep != true {
            if s.peakHandSpeed < 7 && pace < 9 { return false }
            if s.type == .overhead && s.shot == nil && !engaged { return false }
        }
        // A side view can hide the stance, and some drills are recorded without ball tracking.
        let noFeet = !around.contains { $0.seen > 0 }
        return (noFeet || !report.cameraView.isEndOn || !report.settings.trackBall)
            && (s.peakHandSpeed >= 5 || pace >= 10)
    }

    func ranges(mode: PlayCut.Mode, pacing: PlayCut.Pacing) -> [ClosedRange<Double>] {
        let duration = report.video.duration / scale, pad = pacing.timing
        let shots = report.strokes.sorted { $0.contactTime < $1.contactTime }.filter {
            $0.contactTime >= 0 && $0.contactTime <= report.video.duration && competitive($0)
        }
        let incoming = report.receiverServes ?? []
        var groups: [[StrokeResult]] = []
        for shot in shots {
            if let prev = groups.last?.last, shot.type != .serve {
                let a = prev.contactTime / scale, b = shot.contactTime / scale
                // In drills allow a slower feed when no rest was observed, even if the ball
                // left the frame. A sustained walk with feet together ends the exchange.
                var idle = 0, resting = false
                for bin in window(a + 0.45, b - 0.45) {
                    idle = bin.seen > 0 && !bin.ready && !bin.running && !bin.flight ? idle + 1 : 0
                    if idle >= 7 { resting = true; break }
                }
                if continuous(a, b) || (mode == .training && b - a <= pad.gap && !resting) {
                    groups[groups.count - 1].append(shot)
                    continue
                }
            }
            groups.append([shot])
        }

        var parts: [ClosedRange<Double>] = []
        for (i, group) in groups.enumerated() {
            guard let first = group.first, let last = group.last else { continue }
            let t = first.contactTime / scale, u = last.contactTime / scale
            let serve = first.type == .serve
            let received = incoming.last { (0.45...2.35).contains(t - $0 / scale) }.map { $0 / scale }
            if mode == .game && !serve && received == nil { continue }
            let lead = serve ? max(pad.before, 1.65) : pad.before
            var start = min(t - lead, first.startTime / scale - 0.4)
            if !serve, let received { start = min(start, received - max(1.35, lead)) }
            let next = i + 1 < groups.count ? groups[i + 1][0].contactTime / scale : duration + 2
            let activity = lastPlay(after: u, before: next - 1.5)
            // Leave time to see a reply, even when Tight is selected.
            let after = mode == .game ? max(1.9, pad.after) : pad.after
            let tail = max(u + after, last.endTime / scale + 0.4, activity + min(1.1, after * 0.55))
            let from = max(0, start) * scale, to = min(duration, tail) * scale
            guard to > from else { continue }
            if let previous = parts.last, from <= previous.upperBound {
                parts[parts.count - 1] = previous.lowerBound...max(previous.upperBound, to)
            } else { parts.append(from...to) }
        }
        if mode == .game {
            for time in incoming {
                let t = time / scale
                guard !parts.contains(where: { $0.contains(time) }),
                      !shots.contains(where: { (-4.5...2.4).contains($0.contactTime / scale - t) }),
                      window(t - 1.5, t + 0.25).filter(\.ready).count >= 3 ||
                        report.ballEvents.contains(where: {
                            $0.kind == .bounce && (0.25...1.5).contains(($0.time - time) / scale) &&
                            ($0.courtPosition?.y ?? .infinity) < CourtModel.netY
                        }) else { continue }
                let from = max(0, t - max(1.5, pad.before)) * scale
                let to = min(duration, t + max(1.9, pad.after)) * scale
                if from < to { parts.append(from...to) }
            }
            var merged: [ClosedRange<Double>] = []
            for part in parts.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                if let last = merged.last, last.upperBound >= part.lowerBound {
                    merged[merged.count - 1] = last.lowerBound...max(last.upperBound, part.upperBound)
                } else { merged.append(part) }
            }
            return merged
        }
        return parts
    }

    /// The opponent is often too small for pose detection. Search the original ball candidates
    /// for a high launch from the opposite baseline followed by an incoming ball and a return.
    /// Use the camera geometry rather than a fixed region of the image.
    static func receiverServes(scan: ScanResult, court: CourtCamera?, strokes: [StrokeResult],
                               timeline: [TimelineFrame], factor: Double, events: [BallEvent] = [], breaks: [Double] = []) -> [Double] {
        // AnalysisPipeline already stabilizes both candidates and the court.
        guard let court, court.position.z < CourtModel.netY,
              scan.times.count == timeline.count else { return [] }
        let depth = CourtModel.length - court.position.z
        var starts: [Double] = [], cursor = 0
        var previous = -Double.infinity, edit = 0, start = 0.0
        for shot in strokes {
            let hit = shot.contactTime
            while edit < breaks.count, breaks[edit] <= hit {
                start = breaks[edit]
                previous = -.infinity
                edit += 1
            }
            defer { previous = hit }
            // A high ball while a point is in progress is often a lob.
            guard shot.type != .serve, hit - previous >= 4.5 * factor else { continue }
            while cursor < timeline.count && timeline[cursor].t < max(start, hit - 2.25 * factor) { cursor += 1 }
            var high: [(time: Double, point: Vec2)] = []
            var arrival = false, f = cursor
            while f < timeline.count && timeline[f].t < hit - 0.04 * factor {
                let dt = (hit - timeline[f].t) / factor
                if dt <= 0.85, let p = timeline[f].ball, let ground = court.ground(at: p),
                   ground.y < CourtModel.netY + 4 || abs(ground.x) > CourtModel.singlesHalfWidth {
                    arrival = true
                }
                if dt > 0.65, scan.ballCandidates.indices.contains(f) {
                    for c in scan.ballCandidates[f] {
                        let ray = court.direction(to: c.position)
                        guard ray.z > 0.05 else { continue }
                        let p = court.position + ray * (depth / ray.z)
                        if abs(p.x) < 3.6 && (2.05...3.65).contains(p.y) {
                            high.append((timeline[f].t, c.position))
                            break
                        }
                    }
                }
                f += 1
            }
            guard arrival, high.count >= 3 else { continue }
            // Require a moving track, not a fixed light, sign or mark on the fence.
            let unit = court.focal / depth
            findLaunch: for j in high.indices {
                let a = high[j]
                var k = j + 1
                while k < high.count && high[k].time - a.time <= 0.42 * factor {
                    let b = high[k], dt = (b.time - a.time) / factor
                    if k >= j + 2, dt >= 0.08, a.point.distance(to: b.point) > unit * 0.34,
                       a.point.distance(to: b.point) < unit * 23 * dt {
                        starts.append(a.time)
                        break findLaunch
                    }
                    k += 1
                }
            }
        }
        return (starts + unanswered(scan: scan, court: court, factor: factor, strokes: strokes,
                                    events: events, breaks: breaks)).sorted()
    }

    /// A serve into the net or past the receiver can leave no measured stroke at all.
    /// Require a descending overhead launch plus a racket sound or a measured
    /// incoming bounce. The latter also works for recordings with no audio.
    private static func unanswered(scan: ScanResult, court: CourtCamera, factor: Double,
                                   strokes: [StrokeResult], events: [BallEvent], breaks: [Double]) -> [Double] {
        guard scan.times.count == scan.ballCandidates.count else { return [] }
        var candidates: [(time: Double, bounce: Double?)] = (scan.sounds ?? []).filter { $0.strength >= 2.2 }.map { ($0.time, nil) }
        for event in events where event.kind == .bounce {
            guard let p = event.courtPosition, abs(p.x) < 7, (-3...CourtModel.netY).contains(p.y) else { continue }
            // Do not let unrelated sound peaks suppress a visible launch.
            candidates.append((max(0, event.time - 1.35 * factor), event.time))
        }
        var detected: [Double] = [], cursor = 0, strokeIndex = 0
        let depth = CourtModel.length - court.position.z
        var edit = 0, start = 0.0
        search: for candidate in candidates.sorted(by: { $0.time < $1.time }) {
            let t = candidate.time
            while edit < breaks.count, breaks[edit] <= t {
                start = breaks[edit]
                edit += 1
            }
            let end = edit < breaks.count ? breaks[edit] : .infinity
            if let bounce = candidate.bounce, bounce >= end { continue }
            while strokeIndex < strokes.count && strokes[strokeIndex].contactTime < max(start, t - 4.5 * factor) { strokeIndex += 1 }
            let latest = candidate.bounce.map { $0 - 0.28 * factor } ?? t
            if let last = detected.last, last >= start && latest - last <= 3 * factor { continue }
            if strokeIndex < strokes.count, strokes[strokeIndex].contactTime >= latest - 4.5 * factor,
               strokes[strokeIndex].contactTime < min(end, t + 2.4 * factor) { continue }
            let from = max(start, t - 0.12 * factor)
            while cursor < scan.times.count && scan.times[cursor] < from { cursor += 1 }
            let until = min(end, candidate.bounce.map { $0 - 0.12 * factor } ?? t + 0.42 * factor)
            var first: (time: Double, point: Vec3)?, n = 0
            for f in cursor..<scan.times.count {
                let now = scan.times[f]
                if now >= until { break }
                if let a = first, now - a.time > 0.42 * factor { first = nil; n = 0 }
                for c in scan.ballCandidates[f] {
                    let ray = court.direction(to: c.position)
                    guard ray.z > 0.05 else { continue }
                    let p = court.position + ray * (depth / ray.z)
                    guard abs(p.x) < 3.6, (0.9...3.6).contains(p.y) else { continue }
                    if let a = first {
                        let dt = (now - a.time) / factor
                        guard dt > 0, abs(p.x - a.point.x) < 12 * dt + 0.1,
                              p.y < a.point.y + 0.12, p.y > a.point.y - 12 * dt - 0.1 else { continue }
                        n += 1
                        if dt >= 0.15, n >= 4, a.point.y - p.y > 0.65, abs(a.point.x - p.x) > 0.3 {
                            let launch = candidate.bounce == nil ? t : a.time
                            let nearby = strokes[strokeIndex...].prefix { $0.contactTime < min(end, launch + 2.4 * factor) }
                            guard !nearby.contains(where: { $0.contactTime >= launch - 4.5 * factor }),
                                  detected.last.map({ $0 < start || launch - $0 > 3 * factor }) ?? true else { continue search }
                            detected.append(launch)
                            continue search
                        }
                    } else if (candidate.bounce.map { (0.28...1.35).contains(($0 - now) / factor) } ?? (now <= t + 0.09 * factor)) && p.y > 2.05 {
                        first = (now, p)
                    }
                    break
                }
            }
        }
        return detected
    }
}
