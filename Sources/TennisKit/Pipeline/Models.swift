import Foundation

/// Where the camera stands relative to the player.
public enum CameraView: String, Codable, CaseIterable, Sendable, Identifiable {
    case auto, back, sideBack, side, sideFront, front

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .auto: return "Auto-detect"
        case .back: return "Behind"
        case .sideBack: return "Side-back (diagonal)"
        case .side: return "Side"
        case .sideFront: return "Side-front (diagonal)"
        case .front: return "Front"
        }
    }
    /// Cameras looking roughly along the court (player seen from behind / in front).
    public var isEndOn: Bool { self == .back || self == .front }
    public var isDiagonal: Bool { self == .sideBack || self == .sideFront }
    public static var selectable: [CameraView] { [.auto, .back, .sideBack, .side, .sideFront, .front] }
}

public enum Handedness: String, Codable, CaseIterable, Sendable, Identifiable {
    case auto, right, left
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .auto: return "Auto-detect"
        case .right: return "Right-handed"
        case .left: return "Left-handed"
        }
    }
    public var side: Side? { self == .right ? .right : (self == .left ? .left : nil) }
}

public enum StrokeType: String, Codable, CaseIterable, Sendable, Identifiable {
    case forehand, backhand, serve, overhead, forehandVolley, backhandVolley, unknown
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .forehand: return "Forehand"
        case .backhand: return "Backhand"
        case .serve: return "Serve"
        case .overhead: return "Overhead"
        case .forehandVolley: return "Forehand volley"
        case .backhandVolley: return "Backhand volley"
        case .unknown: return "Swing"
        }
    }
    public var shortName: String {
        switch self {
        case .forehand: return "FH"
        case .backhand: return "BH"
        case .serve: return "SV"
        case .overhead: return "OH"
        case .forehandVolley: return "FV"
        case .backhandVolley: return "BV"
        case .unknown: return "?"
        }
    }
    public var isGroundstroke: Bool { self == .forehand || self == .backhand }
    public var isVolley: Bool { self == .forehandVolley || self == .backhandVolley }
    public var isOverhead: Bool { self == .serve || self == .overhead }
}

/// What the video shows, if the user says so. It settles what a camera alone can get wrong: whether a ball hit
/// above the head was a serve or a smash, and which arm movements are strokes at all.
public enum VideoContent: String, Codable, CaseIterable, Sendable, Identifiable {
    case serves, rally
    public var id: String { rawValue }
    public var displayName: String { self == .serves ? "Serves only" : "Rallies, no serves" }
}

/// Points of the court that somebody marked in a picture of the video.
public struct CourtCalibration: Codable, Sendable, Equatable {
    /// Four points that belong together.
    public enum Preset: String, Codable, CaseIterable, Sendable {
        case nearHalfSingles, fullDoubles, fullSingles
        /// Court coordinates (metres). x: across the court (0 = centre line), y: from the near baseline towards the net.
        public var courtPoints: [Vec2] {
            let far = self == .nearHalfSingles ? CourtModel.serviceLineFromBaseline : CourtModel.length
            let side = self == .fullDoubles ? CourtModel.doublesHalfWidth : CourtModel.singlesHalfWidth
            return [Vec2(-side, 0), Vec2(side, 0), Vec2(side, far), Vec2(-side, far)]
        }
    }

    public var preset: Preset? = nil
    /// The marked points in display pixels, in the order of `courtPoints`.
    public var imagePoints: [Vec2]
    /// Where on the court they are, if they aren't those of a preset.
    public var places: [Vec2]? = nil
    /// The camera, if it could be moved from the marks to where the lines in the picture are.
    public var fitted: CourtCamera? = nil
    /// The moment of the video whose picture was marked. It only matters if the camera moves.
    public var time: Double? = nil

    public init(preset: Preset, imagePoints: [Vec2]) {
        self.preset = preset
        self.imagePoints = imagePoints
    }

    public init(marks: [CourtMark], fitted: CourtCamera? = nil) {
        places = marks.map(\.landmark.place)
        imagePoints = marks.map(\.spot)
        self.fitted = fitted
    }

    /// Where on the court the marked points are.
    public var courtPoints: [Vec2] { places ?? preset?.courtPoints ?? [] }

    /// Homography mapping image pixels -> court metres.
    public var imageToCourt: Homography? {
        guard imagePoints.count >= 4, imagePoints.count == courtPoints.count else { return nil }
        return Homography.fit(from: imagePoints, to: courtPoints)
    }
}

/// Everything the user can configure before (or after) an analysis.
public struct AnalysisSettings: Codable, Sendable, Equatable {
    public var cameraView: CameraView = .auto
    public var handedness: Handedness = .auto
    /// Player height in centimetres (used to convert to m/s). Nil = assume 175 cm.
    public var playerHeightCm: Double? = nil
    /// If the file was exported as slow motion (timeline stretched), how many times slower it plays.
    public var slowMotionFactor: Double = 1
    /// Edit boundaries in video seconds. Do not treat a cut as player motion.
    public var playBreaks: [Double]? = nil
    public var trackBall: Bool = true
    /// Frames above this rate are skipped (stride) to keep the analysis fast.
    public var maxAnalysisFPS: Double = 120
    public var court: CourtCalibration? = nil
    /// Optional tap on the player (display pixels) at a given time, to pick the right person.
    public var playerHint: Vec2? = nil
    public var playerHintTime: Double? = nil
    /// Side and diagonal views: true if the camera is on the player's right-hand side, false if on
    /// the left, nil = detect automatically.
    public var cameraOnRight: Bool? = nil
    /// Horizontal field of view of the long side of the frame (1× iPhone lens ≈ 70°).
    public var lensFieldOfViewDegrees: Double = LensAngle.mainCamera
    /// Stroke types corrected by the user, keyed by when the swing was found, in milliseconds of video
    /// time (so corrections survive a new scan, even at another frame rate).
    public var strokeTypeOverrides: [Int: StrokeType] = [:]
    /// What the video shows; nil = work it out.
    public var content: VideoContent? = nil
    /// The user says that the court lines the app found in the picture are wrong: do without them.
    public var ignoresFoundCourt: Bool? = nil
    /// Somebody has gone through the video picture by picture: these are all the strokes in it, and exactly when they were hit.
    /// (For the videos that come with the app.)
    public var knownStrokes: [KnownStroke]? = nil

    public struct KnownStroke: Codable, Sendable, Equatable {
        /// Seconds of video time.
        public var time: Double
        public var type: StrokeType
        /// Somebody stands in the way, say: not one to show as an example.
        public var isUnclear: Bool? = nil
        /// How far the body turns for it, as somebody has read it from the pictures.
        public var turn: Turn? = nil
        public init(time: Double, type: StrokeType, isUnclear: Bool? = nil, turn: Turn? = nil) {
            self.time = time; self.type = type; self.isUnclear = isUnclear; self.turn = turn
        }

        /// The furthest shoulders and hips are turned away from the net, degrees, each good to about 10.
        public struct Turn: Codable, Sendable, Equatable {
            /// The picture that shows it, s of video time.
            public var time: Double
            public var shoulders: Double, hips: Double
            public init(time: Double, shoulders: Double, hips: Double) { self.time = time; self.shoulders = shoulders; self.hips = hips }
        }
    }

    public init() {}

    /// How far the body turns wasn't measured by the app but read from the pictures.
    public var hasReadTurns: Bool { knownStrokes?.contains { $0.turn != nil } == true }

    /// How far a swing may move between two analyses and still be the same one, seconds.
    static let correctionTolerance = 0.15

    /// The user's correction for the swing found at `time`, if there is one.
    public func correctedType(at time: Double) -> StrokeType? {
        let nearest = strokeTypeOverrides.min { abs(Double($0.key) / 1000 - time) < abs(Double($1.key) / 1000 - time) }
        guard let nearest, abs(Double(nearest.key) / 1000 - time) <= Self.correctionTolerance else { return nil }
        return nearest.value
    }

    /// Records the user's correction, replacing an earlier one for the same swing.
    public mutating func correctType(at time: Double, to type: StrokeType) {
        strokeTypeOverrides = strokeTypeOverrides.filter { abs(Double($0.key) / 1000 - time) > Self.correctionTolerance }
        strokeTypeOverrides[Int((time * 1000).rounded())] = type
    }

    public var heightMeters: Double { (playerHeightCm ?? BodyModel.defaultHeightMeters * 100) / 100 }
}

/// Where a measurement can be seen: in which picture, and on what it was made.
public struct Sight: Codable, Sendable, Hashable {
    /// The picture that shows it, s of video time.
    public var time: Double
    /// If it is measured from another moment: that one.
    public var from: Double? = nil
    /// The arm, where it isn't the hitting one (on a two-handed backhand the other hand may be seen better).
    public var arm: Side? = nil
    /// Measured on the ball instead of the hand.
    public var onBall: Bool? = nil
    /// By how much the value may well be off, in its own unit, where the measuring itself tells.
    public var error: Double? = nil
    /// Somebody has read it from the pictures; the app didn't measure it.
    public var isRead: Bool? = nil

    public init(time: Double, from: Double? = nil, arm: Side? = nil, onBall: Bool? = nil, error: Double? = nil, isRead: Bool? = nil) {
        self.time = time
        self.from = from
        self.arm = arm
        self.onBall = onBall
        self.error = error
        self.isRead = isRead
    }

    /// The same on another clock that runs `factor` times as slow.
    func slowed(by factor: Double) -> Sight {
        var s = self
        s.time *= factor
        s.from = from.map { $0 * factor }
        return s
    }
}

/// One measured quantity of a stroke, with its score against a coaching reference range.
public struct Metric: Codable, Sendable, Identifiable, Hashable {
    public var id: String { key.rawValue }
    public var key: MetricKey
    public var value: Double
    /// 0–100 if the metric is scored, nil if it is informational only.
    public var score: Double?
    /// 0–1: how trustworthy this metric is from the current camera angle.
    public var reliability: Double
    public var idealLow: Double?
    public var idealHigh: Double?
    public var tip: String?
    /// Nil for averages, for mere times, and in reports from before version 8.
    public var sight: Sight?

    public init(key: MetricKey, value: Double, score: Double? = nil, reliability: Double = 1,
                idealLow: Double? = nil, idealHigh: Double? = nil, tip: String? = nil, sight: Sight? = nil) {
        self.key = key
        self.value = value
        self.score = score
        self.reliability = reliability
        self.idealLow = idealLow
        self.idealHigh = idealHigh
        self.tip = tip
        self.sight = sight
    }

    public var name: String { key.displayName }
    /// The measuring itself says that the value may be a good way off.
    public var isRough: Bool { (sight?.error ?? 0) > 12 }
    /// The value with its unit, "≈ 96°" for a rough one; `height` is the player's, in metres.
    public func text(height: Double, speed: SpeedUnit = .mps) -> String { (isRough ? "≈ " : "") + key.format(value, height: height, speed: speed) }
    /// The range to aim for; nil for what is simply there or not.
    public func idealText(height: Double, speed: SpeedUnit = .mps) -> String? {
        if key.unit == .boolean { return nil }
        switch (idealLow, idealHigh) {
        case let (lo?, hi?): return key.format(lo, to: hi, height: height, speed: speed)
        case let (lo?, nil): return "≥ \(key.format(lo, height: height, speed: speed))"
        case let (nil, hi?): return "≤ \(key.format(hi, height: height, speed: speed))"
        default: return nil
        }
    }
    /// Whether the value meets the target, going by the numbers as they are shown: 8 cm meets "at most 8 cm", 9 cm
    /// doesn't. Nil for what is not scored.
    public func isOnTarget(height: Double, speed: SpeedUnit = .mps) -> Bool? {
        guard let score else { return nil }
        if key.unit == .boolean || (idealLow == nil && idealHigh == nil) { return score >= 97 }
        let shown = key.format(value, height: height, speed: speed)
        func isAt(_ limit: Double) -> Bool { key.format(limit, height: height, speed: speed) == shown }
        return (idealLow.map { value >= $0 || isAt($0) } ?? true) && (idealHigh.map { value <= $0 || isAt($0) } ?? true)
    }
}

public enum ScoreCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case toss, preparation, contact, finish, footwork
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .toss: return "Toss"
        case .preparation: return "Preparation"
        case .contact: return "Contact"
        case .finish: return "Follow-through"
        case .footwork: return "Footwork & balance"
        }
    }
    /// On a serve the preparation is about the trophy position and the legs.
    public func displayName(for type: StrokeType) -> String {
        switch (type, self) {
        case (.serve, .preparation): return "Trophy position"
        case (.serve, .contact): return "Drive & contact"
        case (.serve, .footwork): return "Balance"
        default: return displayName
        }
    }
}

public struct CategoryScore: Codable, Sendable, Hashable, Identifiable {
    public var id: String { category.rawValue }
    public var category: ScoreCategory
    public var score: Double
}

/// A moment worth looking at within a stroke.
public struct KeyMoment: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// Preparation begins.
        case start
        /// Serve: the ball leaves the tossing hand.
        case release
        /// Serve: deepest knee bend, both arms up (the trophy position).
        case trophy
        /// Serve: the racket hand at its lowest behind the back, just before it shoots up.
        case drop
        /// The racket is back and about to swing forward.
        case racketBack
        case contact
        case finish
    }
    public var kind: Kind
    /// Video time, s.
    public var time: Double
    public var id: String { kind.rawValue }

    public init(kind: Kind, time: Double) { self.kind = kind; self.time = time }
    public var title: String {
        switch kind {
        case .start: return "Start"
        case .release: return "Release"
        case .trophy: return "Trophy"
        case .drop: return "Racket drop"
        case .racketBack: return "Racket back"
        case .contact: return "Contact"
        case .finish: return "Finish"
        }
    }
}

/// What a serve is made of, beyond the numbers: when each phase happens and how the ball travels from the
/// hand to the racket. All times are video times (s), all positions display pixels.
public struct ServeDetail: Codable, Sendable, Hashable {
    /// The ball leaves the hand, and reaches its highest point. Nil if the ball could not be followed.
    public var releaseTime: Double?
    public var ballPeakTime: Double?
    /// Deepest knee bend, from where the legs push up.
    public var trophyTime: Double
    /// The racket hand at its lowest behind the back.
    public var dropTime: Double?
    /// The ball from the hand to the racket: positions and their times.
    public var tossPath: [Vec2]
    public var tossTimes: [Double]
    /// Highest point of the toss, and where the racket met the ball.
    public var ballPeak: Vec2?
    public var contactPoint: Vec2?
    /// The ruler for all of this: the ground below the front foot while waiting, and pixels per body height.
    public var frontFoot: Vec2
    public var scale: Double
    /// Which way the net is in the picture: 1 = right, −1 = left, 0 = into or out of the picture.
    public var netDirection: Double
    /// Which way the hitting side is in the picture, seen from behind or in front: 1 = right, −1 = left, else 0.
    public var hittingDirection: Double
    /// Distance between the feet at the deepest knee bend, body heights (what is visible of it).
    public var stance: Double?
    /// Where the serve bounced, in court metres, and whether that was in the service box (nil: too close to a line
    /// to tell). Only with a calibrated court.
    public var landing: Vec2?
    public var landedIn: Bool?

    /// A picture position measured from the front foot in body heights: x to the right, y up.
    public func relative(_ p: Vec2) -> Vec2 { Vec2((p.x - frontFoot.x) / scale, (frontFoot.y - p.y) / scale) }
}

/// What became of the ball after a stroke, followed over the court.
public struct ShotDetail: Codable, Sendable, Hashable {
    /// How sure the speed is, m/s (standard error).
    public var speedError: Double
    /// Where the ball was hit: court metres (x across, + = right looking to the net; y along from the player's baseline), and
    /// how high above the ground.
    public var contact: Vec2
    public var contactHeight: Double
    /// Where it came down; from the flight's direction and speed if the bounce itself was not seen.
    public var landing: Vec2?
    /// How sure that is along the court, m.
    public var landingError: Double?
    public var bounceSeen: Bool
    /// Seconds from the hit to the bounce.
    public var flightTime: Double?
    /// How far above the net's edge the ball crossed, m; and how sure that is.
    public var netClearance: Double?
    public var netError: Double?
    /// The ball's way in the picture up to the bounce: display pixels, and how long after the hit, s of video time.
    public var path: [Vec2] = []
    public var pathTimes: [Double] = []

    /// How far in front of the opponent's baseline it came down, m; negative = long.
    public var depth: Double? { landing.map { CourtModel.length - $0.y } }

    /// Whether the landing spot is only a guess from a short stretch of the flight.
    public var isLandingRough: Bool { !bounceSeen && (landingError ?? .infinity) > 0.7 }

    /// Whether it went over the net; nil = too close to its edge to tell.
    public var clearsNet: Bool? {
        // It was seen to come down on the other side.
        if bounceSeen, let landing, landing.y > CourtModel.netY { return true }
        guard let netClearance else { return landing.map { $0.y + (landingError ?? 0) < CourtModel.netY } == true ? false : nil }
        guard let netError else { return nil }
        return netClearance > netError ? true : netClearance < -netError ? false : nil
    }

    /// Whether it came down inside the lines; nil = too close to a line, or to the net's edge, to tell.
    public func isIn(doubles: Bool) -> Bool? {
        guard clearsNet != false else { return false }
        guard let landing, let along = landingError else { return nil }
        // A ball that touches the line is in.
        let line = BallPhysics.radius + 0.02, wide = (doubles ? CourtModel.doublesHalfWidth : CourtModel.singlesHalfWidth) + line
        let error = Vec2(bounceSeen ? 0.12 : 0.3, bounceSeen ? min(along, 0.35) : along)
        let inside = min((wide - abs(landing.x)) / error.x, (CourtModel.length + line - landing.y) / error.y, (landing.y - CourtModel.netY) / error.y)
        return inside < -1 ? false : inside > 1 && clearsNet == true ? true : nil
    }
}

/// One detected stroke and its assessment.
public struct StrokeResult: Codable, Sendable, Identifiable, Hashable {
    public var id: Int
    public var type: StrokeType
    /// 0–1 confidence of the stroke-type classification.
    public var typeConfidence: Double
    /// True when the user corrected the type by hand.
    public var typeEditedByUser: Bool = false
    public var startTime: Double
    public var backswingEndTime: Double
    public var contactTime: Double
    public var endTime: Double
    public var contactFrame: Int
    /// When the swing was first found, before its contact was refined: identifies it for corrections.
    public var detectedTime: Double? = nil
    /// Peak hand (wrist) speed, m/s.
    public var peakHandSpeed: Double
    /// Estimated ball speed just after contact, m/s (if the ball was tracked).
    public var ballSpeed: Double?
    public var splitStep: Bool?
    public var metrics: [Metric]
    public var score: Double
    public var categoryScores: [CategoryScore]
    public var tips: [String]

    /// Share of the scoring criteria (by weight) that could be measured for this stroke, 0–1.
    /// A score built on few measurements says little.
    public var measuredShare: Double? = nil
    public var scoreNote: String? = nil
    /// The moments worth looking at, in order (reports written before version 3 don't have them).
    public var moments: [KeyMoment]? = nil
    /// Serves only.
    public var serve: ServeDetail? = nil
    /// The ball's way over the court (reports from before version 5, and videos without a visible court, don't have it).
    public var shot: ShotDetail? = nil
    /// The ball speed is only a rough estimate.
    public var ballSpeedIsRough: Bool? = nil
    /// What belongs to this kind of stroke but couldn't be measured (nil in reports from before version 9).
    public var unmeasured: [Unmeasured]? = nil

    public func metric(_ k: MetricKey) -> Metric? { metrics.first { $0.key == k } }
    public var grade: String { QualityScorer.grade(score) }
    public var keyMoments: [KeyMoment] {
        moments ?? [KeyMoment(kind: .start, time: startTime), KeyMoment(kind: .racketBack, time: backswingEndTime),
                    KeyMoment(kind: .contact, time: contactTime), KeyMoment(kind: .finish, time: endTime)]
    }
    public func moment(_ kind: KeyMoment.Kind) -> KeyMoment? { keyMoments.first { $0.kind == kind } }

    /// Whether the ball came down inside: the service box for serves, the singles lines for everything else; nil = not seen, or
    /// too close to a line to tell.
    public var landedIn: Bool? { type == .serve ? serve?.landedIn : shot?.isIn(doubles: false) }

    /// "108 km/h", or "≈ 108 km/h" for a rough estimate; nil if the ball couldn't be followed.
    public func ballSpeedText(_ unit: SpeedUnit) -> String? {
        ballSpeed.map { (ballSpeedIsRough == true ? "≈ " : "") + unit.format($0) }
    }

    /// What the player is doing at a moment of the video, in a word or two; nil outside this stroke.
    public func phase(at time: Double) -> String? {
        guard time >= startTime - 0.02, time <= endTime + 0.15 else { return nil }
        if abs(time - contactTime) < 0.025 { return "Contact" }
        if time > contactTime { return "Follow-through" }
        if let serve {
            if let up = serve.releaseTime, time < up { return "Wind-up" }
            if time < serve.trophyTime - 0.04 { return "Toss" }
            if time <= serve.trophyTime + 0.04 { return "Trophy" }
            if let drop = serve.dropTime, time < drop { return "Leg drive" }
            return "Swing up"
        }
        return time < backswingEndTime ? "Backswing" : "Forward swing"
    }
}

public struct MovementSummary: Codable, Sendable, Hashable {
    /// Distance covered in metres (court-calibrated, or estimated from perspective).
    public var distanceMeters: Double
    public var maxSpeed: Double
    public var averageMovingSpeed: Double
    /// "court" (calibrated), "perspective" (estimated from body size) or "image" (lateral only).
    public var method: String
    public var splitStepRate: Double?
    /// Player positions on court (metres) sampled over time, for the heat map.
    public var courtPositions: [Vec2]
    public var speedSeries: [TimeValue]

    /// The speed over time in pieces: between them the player could not be followed.
    public var speedParts: [[TimeValue]] {
        let steps = zip(speedSeries.dropFirst(), speedSeries).map { $0.t - $1.t }
        guard let usual = Stats.median(steps) else { return speedSeries.isEmpty ? [] : [speedSeries] }
        var parts = [[speedSeries[0]]]
        for (point, step) in zip(speedSeries.dropFirst(), steps) {
            if step > max(0.15, 3 * usual) { parts.append([point]) } else { parts[parts.count - 1].append(point) }
        }
        return parts
    }

    public static let empty = MovementSummary(distanceMeters: 0, maxSpeed: 0, averageMovingSpeed: 0, method: "image",
                                              splitStepRate: nil, courtPositions: [], speedSeries: [])
}

public struct StrokeTypeSummary: Codable, Sendable, Hashable, Identifiable {
    public var id: String { type.rawValue }
    public var type: StrokeType
    public var count: Int
    public var averageScore: Double
    public var averageHandSpeed: Double
    public var maxHandSpeed: Double
    public var averageBallSpeed: Double?
    /// 0–100: how repeatable the technique is (contact height, timing, swing speed; for serves see `ServeSummary`).
    public var consistency: Double?
    /// Not in reports from before version 3.
    public var maxBallSpeed: Double? = nil
}

public struct SessionSummary: Codable, Sendable, Hashable {
    public var strokeCount: Int
    public var overallScore: Double
    public var byType: [StrokeTypeSummary]
    public var categoryScores: [CategoryScore]
    public var topTips: [String]
    public var strengths: [String]
    public var maxHandSpeed: Double
    public var maxBallSpeed: Double?

    public static let empty = SessionSummary(strokeCount: 0, overallScore: 0, byType: [], categoryScores: [],
                                             topTips: [], strengths: [], maxHandSpeed: 0, maxBallSpeed: nil)
}

/// Per-frame data for drawing overlays during playback.
public struct TimelineFrame: Codable, Sendable {
    public var t: Double
    public var skeleton: Skeleton?
    public var ball: Vec2?
}

public struct BallEvent: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable { case hit, bounce }
    public var kind: Kind
    public var time: Double
    public var position: Vec2
    /// Court position in metres if the court is calibrated.
    public var courtPosition: Vec2?
}

/// The complete result of analysing one video.
public struct AnalysisReport: Codable, Sendable {
    /// Raised whenever the analysis itself gets better, so that the app can bring older sessions up to date.
    ///  2: close-ups of the player, robust left / right hands, contacts from the ball's flight.
    ///  3: serve analysis, key moments of every stroke, speeds of balls that leave the picture at once.
    ///  4: where serves land, fairer arm extension, no scores for impossible values.
    ///  5: strokes checked against real videos, the court found by itself, the ball followed through its bounce.
    ///  6: knees, stance, follow-through and serve positions checked against real videos.
    ///  7: strokes told by the turn of the body where the arms are a blur; only what is really seen is measured.
    ///  8: every measurement knows in which picture it was made, so that it can be shown there.
    /// 10: stricter stroke review and opponent serve detection.
    /// 11: account for edit boundaries, stabilized launches and silent recordings when receiving serve.
    /// 12: recover balls falling down the net from the saved scan.
    public static let currentVersion = 12
    public var version: Int = AnalysisReport.currentVersion
    public var createdAt: Date
    public var video: VideoInfo
    public var settings: AnalysisSettings
    public var cameraView: CameraView
    public var cameraViewConfidence: Double
    public var handedness: Side
    public var handednessDetected: Bool
    public var heightMeters: Double
    public var heightAssumed: Bool
    public var analyzedFrameRate: Double
    public var strokes: [StrokeResult]
    public var movement: MovementSummary
    public var summary: SessionSummary
    public var handSpeedSeries: [TimeValue]
    public var ballEvents: [BallEvent]
    public var timeline: [TimelineFrame]
    public var warnings: [String]
    /// Fraction of analysed frames in which the player was found.
    public var playerCoverage: Double
    /// Where the camera stood at the court, the player's baseline being 0; nil if the court is not known.
    public var court: CourtCamera? = nil
    /// The height was not typed in but measured against the court.
    public var heightMeasured: Bool? = nil
    /// How the camera turned and zoomed, if it did. `court` and the ways of the balls then belong to its fixed picture; what
    /// is in the timeline is where it was in its own picture.
    public var motion: CameraMotion? = nil

    /// Likely serve launches from the other baseline when the tracked player is receiving.
    public var receiverServes: [Double]? = nil
    var netDrops: [NetDrop]? = nil

    public var serves: [StrokeResult] { strokes.filter { $0.type == .serve } }
}

/// Everything the analysis needs that comes from the (slow) video scan. Saved so that the
/// report can be recomputed instantly with different settings.
public struct ScanResult: Codable, Sendable {
    public var video: VideoInfo
    public var slowMotionFactor: Double
    public var times: [Double]
    /// All people detected in each analysed frame.
    public var people: [[Skeleton]]
    /// Ball candidates per analysed frame (display pixels).
    public var ballCandidates: [[BallCandidate]]
    public var ballTracked: Bool
    /// Raised whenever looking at the video itself gets better: then an old scan is worth repeating.
    public static let currentVersion = 4
    /// Nil in scans from before version 2.
    public var version: Int? = nil
    /// Where the camera stood, if the lines of the court were found in the picture.
    public var court: CourtCamera? = nil
    /// Faint spots behind the net per analysed frame: only to be trusted where a ball is expected.
    public var faintBalls: [[BallCandidate]]? = nil
    /// How the camera turned and zoomed, if it did: `court` then belongs to its fixed picture. Everybody and every ball is
    /// where it was in its own picture.
    public var motion: CameraMotion? = nil
    /// Sudden sounds, among them the hits. Nil: nobody has listened yet (scans of earlier versions).
    public var sounds: [SoundPeak]? = nil
    /// Close looks at the player's body before the hits (see `AnalysisPipeline.complete`). Nil: none were taken yet.
    public var looks: [BodyLook]? = nil
}

/// Progress callback payload.
public struct AnalysisProgress: Sendable {
    public var stage: String
    public var fraction: Double
    public init(stage: String, fraction: Double) { self.stage = stage; self.fraction = fraction }
}
