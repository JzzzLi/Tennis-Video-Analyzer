import Foundation

/// A call refers to the analyzed player's end of the court. Names and changeovers
/// belong to the scorecard, so a correction can change who is at that end later.
public struct RallyCall: Equatable, Sendable {
    public enum Reason: String, Sendable {
        case unreturned = "Unreturned shot"
        case serviceWinner = "Unreturned serve"
        case out = "Shot out"
        case net = "Shot into net"
        case firstFault = "First fault"
        case doubleFault = "Double fault"
        case twoBounces = "Two bounces at far end"
        case returnTwice = "Two bounces at near end"
        case short = "Shot landed short of net"
        case returnIn = "Opponent’s return in"
        case returnOut = "Opponent’s return out"
        case opponentServe = "Opponent’s serve in"
    }

    public internal(set) var reason: Reason
    /// The first moment at which the outcome should be visible, in movie seconds.
    public internal(set) var time: Double
    /// Use real time on the original recording. Two adjacent edited clips can
    /// be many minutes apart or even show different servers.
    struct ServeAttempt: Equatable, Sendable {
        let opponent: Bool
        var time: Double
        var fromRight: Bool?
        var twoAttempts = false
        var skippedBefore = false

        func follows(_ previous: ServeAttempt) -> Bool {
            guard !skippedBefore, opponent == previous.opponent, (1.6...35).contains(time - previous.time) else { return false }
            if let fromRight, let earlier = previous.fromRight { return fromRight == earlier }
            return true
        }
    }
    var service: ServeAttempt?
    var firstFaultTime: Double?
    var inPlayTime: Double?
    /// The opponent's serve must land in the correct box. Evaluate the box
    /// against the current score, since an earlier correction can change it.
    var receivedOnDeuceSide: Bool?

    func applies(to score: MatchScore) -> Bool {
        guard let receivedOnDeuceSide else { return true }
        // A no-ad receiver can choose either side on the deciding point.
        guard !score.decidingPoint, score.unscored == 0 else { return false }
        return receivedOnDeuceSide == ((score.points[.first] + score.points[.second]).isMultiple(of: 2))
    }

    public var trackedWon: Bool {
        switch reason {
        case .unreturned, .serviceWinner, .returnOut, .twoBounces: return true
        case .doubleFault: return service?.opponent == true
        case .firstFault, .out, .net, .short, .returnTwice, .returnIn, .opponentServe: return false
        }
    }

    /// Work from a saved analysis as well as from a new one. Only a Game view
    /// asks for calls. No frame from the next rally can complete this one.
    public static func detect(in report: AnalysisReport, cut: PlayCut? = nil, savedCut: PlayCut? = nil) -> [Int: RallyCall] {
        guard report.settings.trackBall else { return [:] }
        let duration = report.video.duration
        let starts = MatchTimeline.starts(breaks: report.settings.playBreaks ?? [], duration: duration)
        // A quick export from the full recording has no edited report. Inspect
        // only retained frames and move the decision onto the joined clock.
        let spans = cut?.segments ?? starts.indices.map { i in
            (start: starts[i], end: i + 1 < starts.count ? starts[i + 1] : duration, offset: 0.0)
        }
        let strokes = report.strokes.sorted { $0.contactTime < $1.contactTime }
        let events = report.ballEvents.sorted { $0.time < $1.time }
        let serves = (report.receiverServes ?? []).sorted()
        let source = savedCut?.segments ?? []
        var result: [Int: RallyCall] = [:]
        var s = 0, b = 0, a = 0, d = 0
        let drops = report.netDrops ?? []
        var retry: RallyCall?
        for (i, span) in spans.enumerated() {
            let end = span.end
            while s < strokes.count && strokes[s].contactTime < span.start { s += 1 }
            while b < events.count && events[b].time < span.start { b += 1 }
            while a < serves.count && serves[a] < span.start { a += 1 }
            let firstStroke = s, firstEvent = b, firstServe = a
            while s < strokes.count && strokes[s].contactTime < end { s += 1 }
            while b < events.count && events[b].time < end { b += 1 }
            while a < serves.count && serves[a] < end { a += 1 }
            while d < drops.count && drops[d].start < span.start { d += 1 }
            let firstDrop = d
            while d < drops.count && drops[d].start < end { d += 1 }
            let rally = RallyEnding(report: report, start: span.start, end: end, strokes: strokes[firstStroke..<s],
                                    events: events[firstEvent..<b], serves: serves[firstServe..<a],
                                    drops: drops[firstDrop..<d], trace: RallyTrace(report, start: span.start, end: end))
            let skipped = (cut ?? savedCut)?.skippedBefore.contains(i) == true
            let shift = cut == nil && source.count == spans.count
                ? source[i].offset / max(1, report.settings.slowMotionFactor) : 0
            let opening = rally.opening()
            // Compare physical service attempts on the original clock. A
            // trimmed gap, switched side or removed clip breaks the link.
            if !skipped, let retry, let last = retry.service, let next = opening ?? rally.retryLaunch(),
               last.opponent == next.opponent, let side = last.fromRight, side == next.fromRight,
               (2.2...20).contains(next.time - shift - last.time) {
                result[i - 1] = retry
            }
            let call = rally.review(opening)
            retry = call == nil || call?.reason == .serviceWinner ? rally.possibleFault(opening) : nil
            retry?.time += span.offset
            retry?.service?.time -= shift
            retry?.service?.skippedBefore = skipped
            if var call {
                call.time += span.offset
                if let fault = call.firstFaultTime { call.firstFaultTime = fault + span.offset }
                if let live = call.inPlayTime { call.inPlayTime = live + span.offset }
                call.service?.skippedBefore = skipped
                call.service?.time -= shift
                result[i] = call
            }
        }
        return result
    }
}

private struct RallyEnding {
    let report: AnalysisReport
    let start: Double
    let end: Double
    let strokes: ArraySlice<StrokeResult>
    let events: ArraySlice<BallEvent>
    let serves: ArraySlice<Double>
    let drops: ArraySlice<NetDrop>
    let trace: RallyTrace
    private var scale: Double { max(1, report.settings.slowMotionFactor) }

    private struct Bounce {
        let time: Double
        let place: Vec2
        let error: Vec2

        /// Turn the court around for a ball hit by the opponent.
        func inside(fromOpponent: Bool, serve: Bool = false) -> Bool? {
            let p = fromOpponent ? Vec2(-place.x, CourtModel.length - place.y) : place
            if serve { return CourtModel.serveWasIn(p, error: error, serverX: 0) }
            let line = BallPhysics.radius + 0.02
            let across = CourtModel.singlesHalfWidth + line - abs(p.x)
            let along = CourtModel.length + line - p.y
            guard p.y > CourtModel.netY + error.y else { return nil }
            if across < -error.x || along < -error.y { return false }
            return across > error.x && along > error.y ? true : nil
        }
    }

    /// A pixel of uncertainty costs much more at the far baseline. Do not rule
    /// on the wrong side of a line just because the camera is low.
    private func observed(_ event: BallEvent) -> Bounce? {
        guard event.kind == .bounce, let p = event.courtPosition,
              abs(p.x) < 9, (-7...CourtModel.length + 7).contains(p.y) else { return nil }
        var error = Vec2(0.22, 0.4)
        if let camera = report.court {
            if camera.position.z < 0, abs(p.y) < 2 { error.y = 0.28 }
            let pixel = max(1.5, camera.width * 0.001)
            for delta in [Vec2(pixel, 0), Vec2(0, pixel), Vec2(-pixel, 0), Vec2(0, -pixel)] {
                guard let q = camera.place(at: event.position + delta, height: BallPhysics.radius) else { return nil }
                error = Vec2(max(error.x, abs(q.x - p.x)), max(error.y, abs(q.z - p.y)))
            }
        }
        return Bounce(time: event.time, place: p, error: error)
    }

    private func netMiss(_ shot: ShotDetail?) -> Bool {
        guard let shot, shot.clearsNet == false, let h = shot.netClearance, let e = shot.netError else { return false }
        return h < -max(0.12, 2 * e)
    }

    /// A projected landing alone cannot decide a point. Use a fitted bounce,
    /// or the calibrated event when there was no fit.
    private func landing(of shot: StrokeResult, before limit: Double) -> Bounce? {
        let t = shot.contactTime
        if let detail = shot.shot, detail.bounceSeen {
            guard let p = detail.landing, let dt = detail.flightTime, (0.12...3.2).contains(dt),
                  let error = detail.landingError, (0...1).contains(error), t + dt * scale < limit else { return nil }
            // A less precise fit is useful for identifying the *next*
            // bounce as a reply if this one is well inside the court.
            if error > 0.65 {
                guard shot.type != .serve, abs(p.x) < CourtModel.singlesHalfWidth - 2 * error,
                      p.y > CourtModel.netY + 2 * error, p.y < CourtModel.length - 2 * error,
                      events.contains(where: { $0.kind == .bounce && $0.time > t + (dt + 0.32) * scale &&
                          $0.time < limit && ($0.courtPosition?.y ?? .infinity) < CourtModel.netY }) else { return nil }
            }
            return Bounce(time: t + dt * scale, place: p, error: Vec2(0.16, max(0.2, error)))
        }
        guard let first = events.first(where: { $0.kind == .bounce && $0.time > t + 0.12 * scale }),
              first.time < limit else { return nil }
        if first.time >= t + 2.6 * scale {
            // The far bounce may be hidden behind the tape. A lob coming
            // back can take longer than an ordinary groundstroke. Require
            // a second flight and a clear, observed miss beyond this end.
            guard first.time < t + 4 * scale, shot.type != .serve, let detail = shot.shot,
                  detail.clearsNet == true, let dt = detail.flightTime, (0.3...1.8).contains(dt),
                  let bounce = observed(first), bounce.place.y < -max(0.6, 2 * bounce.error.y),
                  trace.hasReply(after: t + dt * scale, before: first.time) else { return nil }
            return bounce
        }
        return observed(first)
    }

    private struct Attempt {
        let time: Double
        let stroke: StrokeResult?
        var opponent: Bool { stroke == nil }
    }

    private struct Service {
        let attempt: RallyCall.ServeAttempt
        let fault: Double?
        let bounce: Bounce?
    }

    /// Infer the side from the server's feet when visible. For the far
    /// player, project several high launch samples onto the far baseline.
    /// A toss near the centre mark cannot establish a side by itself.
    private func servingFromRight(_ serve: Attempt) -> Bool? {
        if let stroke = serve.stroke {
            if let foot = stroke.serve?.frontFoot, let stance = report.court?.ground(at: foot),
               abs(stance.y) < 2.5, abs(stance.x) > 0.25 { return stance.x > 0 }
            return stroke.shot.flatMap { abs($0.contact.x) > 0.65 ? $0.contact.x > 0 : nil }
        }
        guard let camera = report.court, camera.position.z < CourtModel.netY,
              let index = report.timelineIndex(at: serve.time - 0.04 * scale) else { return nil }
        var xs: [Double] = []
        for i in index..<report.timeline.count {
            let frame = report.timeline[i]
            if frame.t >= min(end, serve.time + 0.12 * scale) { break }
            guard frame.t >= start, let ball = frame.ball else { continue }
            let fixed = report.motion?.toFixed(i).apply(ball) ?? ball
            let ray = camera.direction(to: fixed)
            guard ray.z > 0.05 else { continue }
            let p = camera.position + ray * ((CourtModel.length - camera.position.z) / ray.z)
            if (2...3.65).contains(p.y), abs(p.x) < 3.6 { xs.append(p.x) }
        }
        guard xs.count >= 3, let lo = xs.min(), let hi = xs.max(), hi - lo < 1.2 else { return nil }
        if hi < -0.65 { return true }
        if lo > 0.65 { return false }
        return nil
    }

    private func service(_ serve: Attempt, before limit: Double) -> Service? {
        let t = serve.time
        let side = servingFromRight(serve)
        let attempt = RallyCall.ServeAttempt(opponent: serve.opponent, time: t / scale, fromRight: side)
        let bounce: Bounce
        if let stroke = serve.stroke {
            if netMiss(stroke.shot) {
                guard !events.contains(where: { $0.kind == .bounce && $0.time > t && $0.time < limit &&
                    ($0.courtPosition?.y ?? 0) > CourtModel.netY }) else { return nil }
                let when = t + min(0.85, stroke.shot?.flightTime ?? 0.65) * scale
                return when < limit ? Service(attempt: attempt, fault: when, bounce: nil) : nil
            }
            guard let seen = landing(of: stroke, before: limit) else { return nil }
            bounce = seen
        } else {
            guard let first = events.first(where: { $0.kind == .bounce && $0.time > t + 0.14 * scale }),
                  first.time < limit, let seen = observed(first) else { return nil }
            bounce = seen
        }
        let dt = (bounce.time - t) / scale
        guard (0.15...1.6).contains(dt) else { return nil }
        let depth = serve.opponent ? CourtModel.length - bounce.place.y : bounce.place.y
        if depth < CourtModel.netY - bounce.error.y {
            // A late bounce back on the server's end may be the return.
            guard dt < 0.95, depth > CourtModel.netY - 4 || serve.stroke?.shot?.bounceSeen == true,
                  serve.stroke?.shot?.clearsNet != true else { return nil }
            return Service(attempt: attempt, fault: bounce.time, bounce: nil)
        }
        guard depth > CourtModel.netY + bounce.error.y,
              let inBox = bounce.inside(fromOpponent: serve.opponent, serve: true) else { return nil }
        var valid = inBox
        if inBox {
            // Only trust the diagonal-box verdict for an observed landing.
            if let stroke = serve.stroke, let diagonal = stroke.serve?.landedIn, stroke.shot?.bounceSeen == true || stroke.shot == nil {
                valid = diagonal
            } else if let side {
                let p = serve.opponent ? Vec2(-bounce.place.x, depth) : bounce.place
                guard let diagonal = CourtModel.serveWasIn(p, error: bounce.error, serverX: side ? 1 : -1) else { return nil }
                valid = diagonal
            } else if abs(bounce.place.x) <= bounce.error.x { return nil }
        }
        return Service(attempt: attempt, fault: valid ? nil : bounce.time, bounce: bounce)
    }

    /// A swing with no launch between two bounces of the incoming ball is a
    /// missed return. A measured hit always takes precedence over this cue.
    private func missedSwing(_ shot: StrokeResult) -> Bool {
        guard shot.type != .serve, shot.shot == nil, shot.ballSpeed == nil,
              !events.contains(where: { $0.kind == .hit && abs($0.time - shot.contactTime) < 0.2 * scale }),
              let a = events.last(where: { $0.kind == .bounce && $0.time < shot.contactTime }).flatMap(observed),
              let b = events.first(where: { $0.kind == .bounce && $0.time > shot.contactTime }).flatMap(observed)
        else { return false }
        return secondBounce(from: a, to: b, near: true)
    }

    func opening() -> RallyCall.ServeAttempt? {
        if let toss = trace.toss() {
            guard let hit = strokes.first else { return toss }
            if hit.type == .serve || hit.type == .overhead || hit.shot == nil,
               abs(hit.contactTime / scale - toss.time) < 0.45 {
                let side = servingFromRight(Attempt(time: hit.contactTime, stroke: hit)) ?? toss.fromRight
                return .init(opponent: false, time: hit.contactTime / scale, fromRight: side)
            }
            if hit.contactTime / scale > toss.time + 1 { return toss }
        }
        if let t = serves.first, t < start + 3 * scale, strokes.first?.type != .serve {
            return .init(opponent: true, time: t / scale, fromRight: trace.delivery(at: t)?.fromRight)
        }
        return nil
    }

    /// A missing launch label on the retry can still corroborate a first
    /// fault. This weaker observation can never award a point by itself.
    func retryLaunch() -> RallyCall.ServeAttempt? {
        if let first = strokes.first, first.type == .serve, first.contactTime < start + 3 * scale {
            let hit = Attempt(time: first.contactTime, stroke: first)
            return .init(opponent: false, time: hit.time / scale, fromRight: servingFromRight(hit))
        }
        guard serves.isEmpty else { return nil }
        return trace.delivery(at: start + 1.2 * scale)
    }

    /// A receiver may tap a fault straight into the ground and send it
    /// back. A bounce so close to the racket cannot tell us independently
    /// whether the serve was good. Look for a retry from the same side.
    private func stoppedServe(_ opening: RallyCall.ServeAttempt?) -> Double? {
        guard let opening, opening.opponent, serves.count == 1, strokes.count == 1,
              let hit = strokes.first, hit.type != .serve,
              (0.5...2.25).contains(hit.contactTime / scale - opening.time),
              let shot = hit.shot, shot.bounceSeen, shot.clearsNet != true,
              let dt = shot.flightTime, (0.05...0.24).contains(dt),
              let p = shot.landing, abs(shot.contact.y) < 2.5,
              p.y < 3, p.distance(to: shot.contact) < 2.5,
              !events.contains(where: { $0.time > hit.contactTime + (dt + 0.16) * scale }) else { return nil }
        return hit.contactTime + dt * scale
    }

    /// A short, failed delivery followed by a fresh launch on the same
    /// diagonal. This provisional call is discarded unless the retry exists.
    func possibleFault(_ opening: RallyCall.ServeAttempt?) -> RallyCall? {
        guard let opening, opening.fromRight != nil, serves.count <= 1,
              end - start < 9 * scale else { return nil }
        let t = opening.time * scale
        let stopped = stoppedServe(opening)
        if opening.opponent {
            let short = end - t < 2 * scale
            let diedAtNet = trace.stopsAtNet(after: t) || drops.contains {
                $0.start > t && $0.end < end && end - $0.end < 0.6 * scale
            }
            guard stopped != nil || (strokes.isEmpty && events.isEmpty && short && diedAtNet) else { return nil }
        } else {
            guard serves.isEmpty else { return nil }
            let dribbles = events.filter { $0.kind == .bounce && $0.time > t + 1.25 * scale &&
                abs($0.courtPosition?.y ?? 10) < 0.8 }
            let reset = dribbles.count >= 2
            // Bouncing the next ball with the racket sometimes registers
            // as a slow stroke. Require baseline bounces on both sides.
            let extra = strokes.filter { abs($0.contactTime - t) >= 0.35 * scale }
            for hit in extra {
                if reset, let last = dribbles.last, hit.shot == nil, hit.ballSpeed == nil, hit.type != .serve,
                   hit.contactTime > last.time, end - hit.contactTime < 0.25 * scale { continue }
                guard hit.type != .serve, hit.shot == nil, (hit.ballSpeed ?? 100) < 7,
                      let a = dribbles.first, let b = dribbles.last,
                      a.time < hit.contactTime, b.time > hit.contactTime else { return nil }
            }
            guard !events.contains(where: { e in e.kind == .hit && e.time > t + 0.35 * scale &&
                !extra.contains(where: { abs($0.contactTime - e.time) < 0.16 * scale }) }) else { return nil }
            let long = (strokes.first?.shot?.landing?.y ?? 0) > CourtModel.netY + 7.5
            guard reset || trace.stopsAtNet(after: t) || (long && (end - t < 4 * scale || !dribbles.isEmpty)) else { return nil }
        }
        guard var fault = decided(.firstFault, at: stopped ?? min(t + 0.85 * scale, end - 0.1 * scale)) else { return nil }
        fault.service = opening
        return fault
    }

    func review(_ opening: RallyCall.ServeAttempt?) -> RallyCall? {
        var base = call()
        if base?.reason == .short, stoppedServe(opening) != nil { return nil }
        if trace.receiverAbsent, strokes.isEmpty, base?.service?.opponent == true,
           base?.reason == .firstFault { return nil }
        if base?.service?.fromRight == nil, let opening, opening.opponent == base?.service?.opponent {
            base?.service?.fromRight = opening.fromRight
        }
        guard serves.count <= 1, strokes.lazy.filter({ $0.type == .serve }).count <= 1 else { return base }
        // A swing under a lob can look like an overhead contact. Whether
        // missed or mishit, two successive bounces on this end settle it.
        if let last = strokes.last, last.type == .overhead, strokes.count > 1,
           let first = events.first(where: { $0.kind == .bounce && $0.time > last.contactTime }).flatMap(observed),
           first.time - last.contactTime < 0.5 * scale, first.inside(fromOpponent: true) == true,
           let second = events.first(where: { $0.time > first.time + 0.16 * scale }).flatMap(observed),
           secondBounce(from: first, to: second, near: true), events.last?.time == second.time {
            var call = decided(.returnTwice, at: second.time)
            call?.service = opening
            return call
        }
        if let opening, !opening.opponent, serves.isEmpty, strokes.count <= 1 {
            let t = opening.time * scale
            if let drop = drops.first(where: { (0.2...0.95).contains(($0.start - t) / scale) &&
                trace.endsAt($0, after: t, serving: true) }),
               !events.contains(where: { $0.time > drop.end + 0.25 * scale && ($0.kind == .hit ||
                   ($0.courtPosition?.y ?? 0) > 1) }),
               strokes.allSatisfy({ abs($0.contactTime - t) < 0.35 * scale }) {
                var fault = decided(.firstFault, at: drop.end)
                fault?.service = opening
                return fault
            }
        }
        for drop in drops.reversed() where drop.end < end {
            let contact = strokes.last?.contactTime ?? start
            guard drop.start >= contact, drop.start > (opening?.time ?? -.infinity) * scale + 1.1 * scale,
                  !events.contains(where: { $0.time > drop.end + 0.12 * scale }),
                  trace.endsAt(drop, after: max(start, contact - 0.22 * scale), serving: false)
                    || clippedTape(drop) else { continue }
            var net = decided(.net, at: drop.end)
            net?.service = opening
            return net
        }
        if var base, base.reason == .serviceWinner || base.reason == .unreturned {
            // An opening overhead with a toss must pass service-box
            // checks. It cannot win as an ordinary groundstroke.
            if base.reason == .unreturned, strokes.count == 1, opening?.opponent == false { return nil }
            let bounce = base.time - 0.7 * scale
            if let wide = trace.wideReply(after: bounce) {
                base.reason = .returnOut
                base.time = wide
                return base
            }
            if trace.hasReply(after: bounce) { return nil }
        }
        return base
    }

    /// A flight fit can put the bounce behind the net even when the
    /// ball actually hit the tape. Require matching time, position and
    /// low clearance as well as the observed drop.
    private func clippedTape(_ drop: NetDrop) -> Bool {
        guard let hit = strokes.last, hit.type != .serve, let shot = hit.shot,
              shot.bounceSeen, let landing = shot.landing, let flight = shot.flightTime,
              let clearance = shot.netClearance, abs(clearance) < 0.14,
              landing.y > CourtModel.netY, shot.contact.y < CourtModel.netY,
              end - drop.end < 1.25 * scale,
              abs(drop.start - hit.contactTime - flight * scale) < 0.32 * scale else { return false }
        let fraction = (CourtModel.netY - shot.contact.y) / (landing.y - shot.contact.y)
        let x = shot.contact.x + (landing.x - shot.contact.x) * fraction
        return abs(x - drop.x) < 0.65 && !trace.hasReply(after: drop.start)
    }

    private func call() -> RallyCall? {
        var hits = strokes
        if let last = hits.last, missedSwing(last) { hits = hits.dropLast() }
        let servesByPlayer = hits.filter { $0.type == .serve }
        let attempts: [Attempt]
        if servesByPlayer.isEmpty {
            attempts = serves.map { Attempt(time: $0, stroke: nil) }
        } else {
            // Two starts with ordinary strokes between them are separate
            // points in a merged clip. Do not assign a single winner.
            guard serves.isEmpty, hits.prefix(servesByPlayer.count).allSatisfy({ $0.type == .serve }) else { return nil }
            attempts = servesByPlayer.map { Attempt(time: $0.contactTime, stroke: $0) }
        }
        guard attempts.count <= 2 else { return nil }
        let last = hits.last
        let contact = last?.contactTime ?? attempts.last?.time ?? -.infinity
        guard !events.contains(where: { $0.kind == .hit && $0.time > contact + 0.12 * scale }) else { return nil }

        var previous: Service?
        if attempts.count == 2 {
            guard let first = service(attempts[0], before: attempts[1].time), first.fault != nil else { return nil }
            previous = first
        }

        var call: RallyCall?
        if let start = attempts.last {
            let reply = hits.first { $0.type != .serve }
            if let reply, reply.contactTime <= start.time { return nil }
            let limit = reply?.contactTime ?? end
            let evidence = service(start, before: limit)
            let attempt = evidence?.attempt ?? RallyCall.ServeAttempt(opponent: start.opponent, time: start.time / scale,
                                                                       fromRight: servingFromRight(start))
            if let previous, !attempt.follows(previous.attempt) { return nil }
            if let fault = evidence?.fault {
                // A subsequent rally contradicts a fault or indicates a
                // missed second launch. Never score both from one clip.
                guard reply == nil, !events.contains(where: { event in
                    guard event.kind == .bounce, event.time > fault + 0.16 * scale, let p = event.courtPosition else { return false }
                    if evidence?.bounce == nil { return start.opponent ? p.y < CourtModel.netY : p.y > CourtModel.netY }
                    return start.opponent ? p.y > CourtModel.netY : p.y < CourtModel.netY
                }) else { return nil }
                call = decided(previous == nil ? .firstFault : .doubleFault, at: fault)
            } else if reply != nil, let last {
                call = finish(last)
            } else if let bounce = evidence?.bounce {
                if start.opponent {
                    guard abs(bounce.place.x) > bounce.error.x else { return nil }
                    call = returnCall(bounce, serve: true)
                    if attempt.fromRight == nil { call?.receivedOnDeuceSide = bounce.place.x > 0 }
                } else {
                    call = afterIn(bounce, serve: true)
                    if start.stroke?.serve?.landedIn == nil && attempt.fromRight == nil {
                        call?.receivedOnDeuceSide = bounce.place.x < 0
                    }
                }
            }
            call?.service = attempt
            call?.service?.twoAttempts = previous != nil
            call?.firstFaultTime = previous?.fault
            if evidence?.fault == nil { call?.inPlayTime = evidence?.bounce?.time ?? reply?.contactTime }
        } else if let last {
            call = finish(last)
        }
        return call
    }

    private func finish(_ last: StrokeResult) -> RallyCall? {
        let t = last.contactTime
        if netMiss(last.shot) {
            guard !events.contains(where: { $0.kind == .bounce && $0.time > t && ($0.courtPosition?.y ?? 0) > CourtModel.netY }) else { return nil }
            return decided(.net, at: t + min(0.85, last.shot?.flightTime ?? 0.65) * scale)
        }
        guard let bounce = landing(of: last, before: end) else { return nil }
        if bounce.place.y < CourtModel.netY - bounce.error.y {
            if last.shot?.bounceSeen == true && last.shot?.clearsNet != true {
                return decided(.short, at: bounce.time)
            }
            // With a clear crossing, a near bounce belongs to the reply.
            guard last.shot?.clearsNet == true, bounce.time > t + 1.0 * scale else { return nil }
            return returnCall(bounce)
        }
        guard let inside = bounce.inside(fromOpponent: false) else { return nil }
        if !inside {
            guard !events.contains(where: { $0.kind == .bounce && $0.time > bounce.time + 0.16 * scale &&
                ($0.courtPosition?.y ?? .infinity) < CourtModel.netY }) else { return nil }
            return decided(.out, at: bounce.time)
        }
        return afterIn(bounce, serve: false)
    }

    /// The second bounce may be outside the lines. It must be on the same
    /// end and continue the flight, not repeat a noisy detection in place.
    private func secondBounce(from first: Bounce, to next: Bounce, near: Bool) -> Bool {
        let dt = (next.time - first.time) / scale
        let forward = (next.place.y - first.place.y) * (near ? -1 : 1)
        let depth = (next.place.y - CourtModel.netY) * (near ? -1 : 1)
        guard (0.19...1.65).contains(dt), depth > next.error.y,
              forward > max(0.35, first.error.y, next.error.y) else { return false }
        let speed = next.place.distance(to: first.place) / dt
        return (1.2...33).contains(speed)
    }

    private func afterIn(_ landing: Bounce, serve: Bool) -> RallyCall? {
        let later = events.filter { $0.kind == .bounce && $0.time > landing.time + 0.16 * scale }
        if let first = later.first {
            guard let next = observed(first) else { return nil }
            if next.place.y < CourtModel.netY {
                guard (0.32...3.2).contains((next.time - landing.time) / scale) else { return nil }
                return returnCall(next)
            }
            guard !later.dropFirst().contains(where: { ($0.courtPosition?.y ?? 0) < CourtModel.netY }) else { return nil }
            if secondBounce(from: landing, to: next, near: false) {
                return decided(.twoBounces, at: next.time)
            }
        }
        guard !comesBack(after: landing) else { return nil }
        return unanswered(serve ? .serviceWinner : .unreturned, bounce: landing)
    }

    private func returnCall(_ landing: Bounce, serve: Bool = false) -> RallyCall? {
        guard let inside = landing.inside(fromOpponent: true, serve: serve) else { return nil }
        let later = events.filter { $0.time > landing.time + 0.16 * scale }
        guard !later.contains(where: { $0.kind == .hit || ($0.courtPosition?.y ?? 0) > CourtModel.netY }) else { return nil }
        if !inside { return serve ? nil : decided(.returnOut, at: landing.time) }
        if let next = later.first.flatMap(observed), secondBounce(from: landing, to: next, near: true) {
            return decided(.returnTwice, at: next.time)
        }
        return unanswered(serve ? .opponentServe : .returnIn, bounce: landing)
    }

    /// For a camera behind the analyzed end, a moving ball below the net's
    /// ground line has come back across it. Ignore isolated spots and shadows.
    private func comesBack(after landing: Bounce) -> Bool {
        guard let camera = report.court, camera.position.z < 0,
              let start = report.timelineIndex(at: landing.time + 0.25 * scale) else { return false }
        var first: (time: Double, p: Vec2)?
        var count = 0
        for i in start..<report.timeline.count {
            let frame = report.timeline[i]
            if frame.t >= min(end, landing.time + 3.2 * scale) { break }
            guard let ball = frame.ball else { continue }
            let p = report.motion?.toFixed(i).apply(ball) ?? ball
            guard let g = camera.ground(at: p), g.y < CourtModel.netY - 0.6, abs(g.x) < 8 else { continue }
            if let a = first, frame.t - a.time < 0.3 * scale {
                count += 1
                if count >= 3 && a.p.distance(to: p) > 0.025 * camera.height { return true }
            } else { first = (frame.t, p); count = 1 }
        }
        return false
    }

    private func unanswered(_ reason: RallyCall.Reason, bounce: Bounce) -> RallyCall? {
        // A tight edit just after contact can hide the entire reply.
        guard end - bounce.time >= 0.85 * scale else { return nil }
        // At the far corner a tiny localization error affects both lines.
        // Require visible clearance from at least one of them, or a second
        // bounce, before awarding a winner solely from the missing reply.
        if reason == .unreturned, let camera = report.court, camera.position.z < 0,
           abs(bounce.place.x) > CourtModel.singlesHalfWidth - 0.6 {
            let p = Vec3(bounce.place.x, BallPhysics.radius, bounce.place.y)
            let line = Vec3(p.x, p.y, CourtModel.length)
            guard let a = camera.project(p), let b = camera.project(line),
                  let c = camera.project(Vec3(0, line.y, line.z)),
                  abs((a - b).cross((b - c).normalized)) > max(3, camera.width * 0.002) else { return nil }
        }
        return RallyCall(reason: reason, time: bounce.time + 0.7 * scale)
    }

    private func decided(_ reason: RallyCall.Reason, at time: Double) -> RallyCall? {
        guard time < end else { return nil }
        return RallyCall(reason: reason, time: time + min(0.18 * scale, (end - time) / 2))
    }
}
