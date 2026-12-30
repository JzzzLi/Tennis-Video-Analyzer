import Foundation

/// Every quantity the analyzer can measure.
public enum MetricKey: String, Codable, CaseIterable, Sendable {
    // Preparation
    case shoulderTurn, hipTurn, hipShoulderSeparation, legLoad, kneeFlexion, backswingSize
    // Contact
    case contactHeight, contactInFront, armExtension, headStability
    // Follow-through
    case swingLowToHigh, finishHeight, followThroughAcross, serveFinishHeight
    // Footwork & balance
    case trunkTilt, stanceWidth, splitStep
    // Serve: the toss
    case tossPeak, tossDrop, tossTime, tossInFront, tossSide, tossHeight
    // Serve: trophy position, drive, contact, landing
    case shoulderTilt, trophyElbow, trophyElbowAngle, legDrive, driveTime, jump, ballContactHeight, intoCourt
    // Informational (not scored)
    case handSpeed, ballSpeed, backswingTime, forwardSwingTime, serveRhythm

    public enum Unit { case degrees, fraction, bodyHeights, metersPerSecond, seconds, boolean }

    public var unit: Unit {
        switch self {
        case .shoulderTurn, .hipTurn, .hipShoulderSeparation, .kneeFlexion, .trunkTilt, .shoulderTilt, .trophyElbowAngle: return .degrees
        case .legLoad, .armExtension: return .fraction
        case .handSpeed, .ballSpeed: return .metersPerSecond
        case .backswingTime, .forwardSwingTime, .serveRhythm, .tossTime, .driveTime: return .seconds
        case .splitStep: return .boolean
        default: return .bodyHeights
        }
    }

    public var displayName: String {
        switch self {
        case .shoulderTurn: return "Shoulder turn"
        case .hipTurn: return "Hip turn"
        case .hipShoulderSeparation: return "Hip–shoulder separation"
        case .legLoad: return "Leg load (hip drop)"
        case .kneeFlexion: return "Knee angle at load"
        case .backswingSize: return "Backswing size"
        case .contactHeight: return "Contact height"
        case .contactInFront: return "Contact in front of body"
        case .armExtension: return "Arm extension at contact"
        case .headStability: return "Head movement at contact"
        case .swingLowToHigh: return "Low-to-high swing"
        case .finishHeight: return "Finish height above shoulder"
        case .followThroughAcross: return "Follow-through across body"
        case .serveFinishHeight: return "Finish height"
        case .trunkTilt: return "Upper-body lean at contact"
        case .stanceWidth: return "Stance width"
        case .splitStep: return "Split step"
        case .tossPeak: return "Toss height"
        case .tossDrop: return "Ball drop before contact"
        case .tossTime: return "Toss to contact"
        case .tossInFront: return "Contact in front of front foot"
        case .tossSide: return "Contact beside front foot"
        case .tossHeight: return "Toss-arm reach"
        case .shoulderTilt: return "Shoulder tilt"
        case .trophyElbow: return "Elbow against shoulder line"
        case .trophyElbowAngle: return "Elbow angle"
        case .legDrive: return "Leg drive"
        case .driveTime: return "Knee bend to contact"
        case .jump: return "Feet off the ground"
        case .ballContactHeight: return "Ball height at contact"
        case .intoCourt: return "Move into the court"
        case .handSpeed: return "Peak hand speed"
        case .ballSpeed: return "Ball speed (est.)"
        case .backswingTime: return "Backswing time"
        case .forwardSwingTime: return "Forward swing time"
        case .serveRhythm: return "Toss-to-contact time"
        }
    }

    public var explanation: String {
        switch self {
        case .shoulderTurn: return "How far the shoulders turn away from the net before the swing: 0° faces it, 90° is sideways, and beyond that the back turns to it. In studies it was about 105° on the forehands of professionals, and 80 to 90° on two-handed and 120° on one-handed backhands of good players."
        case .hipTurn: return "How far the hips turn along with the shoulders. In studies it was about 80 to 85° on the forehands of professionals, and 60 to 70° on two-handed and 90° on one-handed backhands of good players."
        case .hipShoulderSeparation: return "How much further the shoulders turn than the hips: the coil that stores energy for the swing. In studies it was about 20 to 30° for good players. One camera shows it only roughly, and rather too small, so it has no target and doesn't count for the score."
        case .legLoad: return "How much the hips drop (knee bend) while preparing, as a % of standing hip height."
        case .kneeFlexion: return "Bend of the knees where you are lowest, both legs averaged (180° = straight legs)."
        case .backswingSize: return "Distance the hand travels back before swinging forward."
        case .contactHeight: return "How high above the ground you meet the ball."
        case .contactInFront: return "How far in front of your hips you meet the ball. Seen best from the side."
        case .armExtension: return "Shoulder-to-hand distance at contact relative to full arm length."
        case .headStability: return "How much the head moves against the body around contact. Less is better."
        case .swingLowToHigh: return "Vertical rise of the hand from the bottom of the swing to the finish."
        case .finishHeight: return "How far above the shoulder (minus = below) the hand ends the follow-through."
        case .followThroughAcross: return "How far the hand finishes across to the other side of the body."
        case .serveFinishHeight: return "Hand height at the end of the serve follow-through (should come down low)."
        case .trunkTilt: return "Angle of the upper body away from vertical at contact."
        case .stanceWidth: return "Distance between the feet from loading to contact, at its widest."
        case .splitStep: return "Small hop just before moving to the ball, for a quick first step."
        case .tossPeak: return "Highest point of the ball above the ground. Professionals throw it to about 1.85 times their height."
        case .tossDrop: return "How far the ball falls from its highest point until you hit it. The further it falls, the faster it is and the harder to time. Professionals: about 60 cm."
        case .tossTime: return "Time from letting go of the ball to hitting it. Professionals take about 0.95 to 1 second."
        case .tossInFront: return "How far inside the court, seen from your front foot, you hit the ball. Professionals: about 60 cm on first serves, 45 cm on second serves."
        case .tossSide: return "How far to your hitting side (minus = to your tossing side) of the front foot you hit the ball. Professionals: 12 to 19 cm to the tossing side on first serves, up to 40 cm on second serves."
        case .tossHeight: return "How high the tossing hand reaches. With the arm straight up it is about 1.2 times your height."
        case .shoulderTilt: return "How much higher the tossing shoulder is than the hitting shoulder in the trophy position."
        case .trophyElbow: return "How far above (minus = below) the line through both shoulders the hitting elbow is in the trophy position."
        case .trophyElbowAngle: return "Bend of the hitting elbow in the trophy position: 90° is a right angle, 180° a straight arm."
        case .legDrive: return "How much the hips rise from the knee bend to contact (pushing up into the ball)."
        case .driveTime: return "Time from the deepest knee bend to contact. Professionals: about 0.35 to 0.4 seconds, every time."
        case .jump: return "How far both feet are off the ground when you hit the ball."
        case .ballContactHeight: return "Height of the ball when you hit it. Professionals hit serves at about 1.5 times their height."
        case .intoCourt: return "How far your body moves into the court from the knee bend to the landing."
        case .handSpeed: return "Fastest speed of the hitting hand. Racket-head speed is roughly 1.5–2.5× this."
        case .ballSpeed: return "Speed of the ball leaving the racket, estimated from its flight."
        case .backswingTime: return "Time from starting the backswing until the forward swing begins."
        case .forwardSwingTime: return "Time from the start of the forward swing to contact."
        case .serveRhythm: return "Time between the tossing hand reaching its highest point and contact."
        }
    }

    /// - Parameters:
    ///   - height: the player's height in metres, to which lengths are relative.
    ///   - speed: the unit for speeds; lengths follow it (see `LengthUnit`).
    public func format(_ v: Double, height: Double, speed: SpeedUnit = .mps) -> String {
        guard v.isFinite else { return "–" }
        let (number, symbol) = parts(v, height: height, speed: speed)
        return number + symbol
    }

    /// How far values lie apart. Unlike the heights themselves this is always given in centimeters or inches.
    public func formatSpread(_ v: Double, height: Double, speed: SpeedUnit = .mps) -> String {
        guard unit == .bodyHeights else { return format(v, height: height, speed: speed) }
        let length = LengthUnit(matching: speed)
        return "\(length.number(v * height)) \(length.symbol)"
    }

    /// "85 – 135 cm": the unit is only written once.
    public func format(_ low: Double, to high: Double, height: Double, speed: SpeedUnit = .mps) -> String {
        let a = parts(low, height: height, speed: speed), b = parts(high, height: height, speed: speed)
        // "−9 to 25 cm": a dash next to a minus sign is hard to read.
        return "\(a.number)\(low < 0 ? " to " : " – ")\(b.number)\(b.symbol)"
    }

    private func parts(_ v: Double, height: Double, speed: SpeedUnit) -> (number: String, symbol: String) {
        switch unit {
        case .degrees: return (LengthUnit.whole(v), "°")
        case .fraction: return (LengthUnit.whole(v * 100), "%")
        case .bodyHeights:
            // Heights well above the head read better in metres (or feet).
            let length = LengthUnit(matching: speed)
            return isTall ? length.tall(v * height) : (length.number(v * height), " \(length.symbol)")
        case .metersPerSecond: return (speed.number(v), " \(speed.symbol)")
        case .seconds: return (String(format: "%.2f", v), " s")
        case .boolean: return (v >= 0.5 ? "Yes" : "No", "")
        }
    }

    private var isTall: Bool { self == .tossPeak || self == .ballContactHeight || self == .tossHeight }

    /// The key moment of a stroke in which this can be seen.
    public func moment(in type: StrokeType) -> KeyMoment.Kind {
        switch self {
        case .tossPeak, .tossTime, .tossHeight, .serveRhythm: return .release
        case .shoulderTilt, .trophyElbow, .trophyElbowAngle: return .trophy
        case .kneeFlexion, .legLoad: return type == .serve ? .trophy : .racketBack
        case .shoulderTurn, .hipTurn, .hipShoulderSeparation, .backswingSize, .backswingTime: return .racketBack
        case .splitStep: return .start
        case .legDrive, .driveTime: return .drop
        case .swingLowToHigh, .finishHeight, .followThroughAcross, .serveFinishHeight, .intoCourt: return .finish
        default: return .contact
        }
    }

    /// The value for a sentence, in a form that needs no unit setting; nil for lengths and speeds.
    var plainText: ((Double) -> String)? {
        switch unit {
        case .degrees, .fraction: return { self.format($0, height: 1) }
        default: return nil
        }
    }
}

/// Coaching reference ranges, per-camera reliability and feedback, plus the scoring logic.
///
/// The reference ranges are deliberately broad and drawn from common coaching guidance and
/// published tennis biomechanics (e.g. Elliott, Reid & Crespo, "Technique Development in Tennis
/// Stroke Production", ITF), and widened where the app measures more or less on the groundstrokes of
/// Novak Djokovic in the videos that come with it. They are heuristics, not absolute truths: styles vary.
///
/// How far the body turns (0° = facing the net) on groundstrokes:
///  - Landlinger et al. 2010 (six ATP professionals, forehand): shoulders 106 ± 10°, hips 83 ± 10°, 27 ± 9° between them.
///  - Reid & Elliott 2002 (18 college players, from the review by Genevois et al. 2015): two-handed backhand shoulders 80 to 87°
///    and hips 58 to 69°, one-handed 117 to 121° and 89 to 90°.
public enum QualityScorer {

    struct Rubric {
        let ideal: ClosedRange<Double>
        let zeroLow: Double      // value at which the score reaches 0 below the ideal range (−∞ = never)
        let zeroHigh: Double     // value at which the score reaches 0 above the ideal range (+∞ = never)
        let weight: Double
        let category: ScoreCategory
        let tipLow: String?
        let tipHigh: String?
    }

    private static let inf = Double.infinity

    static func rubric(_ key: MetricKey, for type: StrokeType) -> Rubric? {
        switch type {
        case .serve: return serveRubric(key)
        case .overhead: return overheadRubric(key)
        case .forehandVolley, .backhandVolley: return volleyRubric(key, backhand: type == .backhandVolley)
        default: return groundstrokeRubric(key, backhand: type == .backhand)
        }
    }

    private static func groundstrokeRubric(_ key: MetricKey, backhand: Bool) -> Rubric? {
        switch key {
        case .shoulderTurn:
            // On the backhand the hitting arm is in front, which takes the shoulders further round.
            return Rubric(ideal: 80...(backhand ? 145 : 130), zeroLow: 30, zeroHigh: backhand ? 180 : 165, weight: 1.0, category: .preparation,
                          tipLow: "Turn your shoulders more during the backswing — on the \(backhand ? "backhand" : "forehand") your back should start to face the net.",
                          tipHigh: nil)
        case .hipTurn:
            return Rubric(ideal: backhand ? 50...125 : 60...120, zeroLow: backhand ? 0 : 10, zeroHigh: backhand ? 175 : 165, weight: 0.5, category: .preparation,
                          tipLow: "Turn your hips along with your shoulders during the backswing — your belt buckle should point at the side fence, not at the net.",
                          tipHigh: nil)
        case .legLoad:
            return Rubric(ideal: 0.16...0.26, zeroLow: 0.04, zeroHigh: 0.42, weight: 1.0, category: .preparation,
                          tipLow: "Bend your knees more while preparing, then push up through the shot.",
                          tipHigh: "You sink very low — stay a little taller so you can stay balanced and recover faster.")
        case .kneeFlexion:
            return Rubric(ideal: 100...135, zeroLow: 65, zeroHigh: 175, weight: 0.7, category: .preparation,
                          tipLow: "Your knees bend very deeply — aim for a knee angle of about 100–135° when loading.",
                          tipHigh: "Your legs stay fairly straight — load your knees (about 100–135°) before swinging.")
        case .contactHeight:
            return Rubric(ideal: 0.46...0.73, zeroLow: 0.18, zeroHigh: 1.05, weight: 0.8, category: .contact,
                          tipLow: "You make contact low — get down to the ball or move so you meet it between waist and chest height.",
                          tipHigh: "Contact is very high — move back or step in earlier so you can hit between waist and chest height.")
        case .contactInFront:
            return Rubric(ideal: 0.18...0.36, zeroLow: -0.05, zeroHigh: 0.62, weight: 1.0, category: .contact,
                          tipLow: "Meet the ball further in front of your body — set up earlier and swing to a contact point ahead of your front hip.",
                          tipHigh: "You are reaching too far forward — let the ball come a little closer to your body.")
        case .armExtension:
            // Two-handed backhands keep the arms bent by design, so the backhand range is lenient.
            return backhand
                ? Rubric(ideal: 0.45...1.05, zeroLow: 0.2, zeroHigh: 1.3, weight: 0.3, category: .contact,
                         tipLow: "Give yourself more room at contact — your arms are cramped against your body.", tipHigh: nil)
                : Rubric(ideal: 0.76...1.05, zeroLow: 0.35, zeroHigh: 1.3, weight: 0.6, category: .contact,
                         tipLow: "Extend your hitting arm more through contact — avoid a cramped elbow.", tipHigh: nil)
        case .headStability:
            return Rubric(ideal: 0...0.03, zeroLow: -inf, zeroHigh: 0.10, weight: 0.7, category: .contact,
                          tipLow: nil, tipHigh: "Keep your head still and eyes on the contact point until after you hit the ball.")
        case .swingLowToHigh:
            // Backhands with two hands are hit flatter.
            return Rubric(ideal: (backhand ? 0.30 : 0.38)...1.0, zeroLow: 0.05, zeroHigh: 1.4, weight: 0.7, category: .finish,
                          tipLow: "Swing more from low to high — drop the racket below the ball and finish up.", tipHigh: nil)
        case .finishHeight:
            return Rubric(ideal: (backhand ? -0.07 : 0)...0.45, zeroLow: -0.30, zeroHigh: 0.70, weight: 0.8, category: .finish,
                          tipLow: "Finish higher — complete the follow-through up and over your opposite shoulder.", tipHigh: nil)
        case .followThroughAcross:
            return Rubric(ideal: 0.06...1.0, zeroLow: -0.25, zeroHigh: inf, weight: 0.5, category: .finish,
                          tipLow: "Let the racket wrap around your body on the follow-through instead of stopping in front.", tipHigh: nil)
        case .trunkTilt:
            return Rubric(ideal: 0...15, zeroLow: -inf, zeroHigh: 40, weight: 0.6, category: .footwork,
                          tipLow: nil, tipHigh: "Stay more upright and balanced through contact — avoid leaning or falling away.")
        case .stanceWidth:
            return Rubric(ideal: 0.32...0.62, zeroLow: 0.10, zeroHigh: 0.95, weight: 0.5, category: .footwork,
                          tipLow: "Set your feet wider apart when you load, so that you can push off and stay in balance.",
                          tipHigh: "Your stance is very wide — it can slow your recovery.")
        case .splitStep:
            return Rubric(ideal: 0.5...1, zeroLow: -0.25, zeroHigh: inf, weight: 0.3, category: .footwork,
                          tipLow: "Add a split step (a small hop) just as the ball is struck towards you.", tipHigh: nil)
        default:
            return nil
        }
    }

    private static func volleyRubric(_ key: MetricKey, backhand: Bool) -> Rubric? {
        switch key {
        case .backswingSize:
            return Rubric(ideal: 0.05...0.40, zeroLow: -inf, zeroHigh: 0.85, weight: 1.0, category: .preparation,
                          tipLow: nil, tipHigh: "Keep the volley backswing short — block or punch the ball instead of swinging.")
        case .contactInFront:
            return Rubric(ideal: 0.20...0.45, zeroLow: -0.05, zeroHigh: 0.65, weight: 1.0, category: .contact,
                          tipLow: "Meet volleys well in front of your body.", tipHigh: nil)
        case .contactHeight:
            return Rubric(ideal: 0.45...1.0, zeroLow: 0.15, zeroHigh: 1.25, weight: 0.6, category: .contact,
                          tipLow: "On low volleys bend your knees to get down to the ball instead of dropping the racket head.", tipHigh: nil)
        case .legLoad:
            return Rubric(ideal: 0.12...0.30, zeroLow: 0.03, zeroHigh: 0.42, weight: 0.8, category: .preparation,
                          tipLow: "Stay low with bent knees at the net.", tipHigh: nil)
        case .headStability, .trunkTilt, .stanceWidth, .splitStep:
            return groundstrokeRubric(key, backhand: backhand)
        default:
            return nil
        }
    }

    /// Serve targets. Where published measurements exist, the range is built around them as a coaching reference
    /// for the review; lengths are in body heights (the professionals were 1.83 m tall).
    ///  - Jacquier-Bret & Gorce 2024 (review of 27 studies): in the trophy position front knee bent 64.5 ± 9.7° and
    ///    back knee 67.4 ± 16.4° from straight (so knee angles of about 115°), upper body tilted 25 ± 7° sideways;
    ///    at impact elbow bent only 30 ± 16°.
    ///  - Fleisig, Nicholls, Elliott & Escamilla 2003 (20 players at the Olympic Games): at impact the upper body is
    ///    48 ± 7° above the horizontal, so leaning by about 42° is normal.
    ///  - Reid, Whiteside & Elliott 2011 (six professionals): toss to 3.37 m, hit at 2.75 m after 0.96–1.01 s, 58–62 cm
    ///    in front of and 12–19 cm to the tossing side of the front foot on first serves (42–47 and 35–40 cm on second serves).
    private static func serveRubric(_ key: MetricKey) -> Rubric? {
        switch key {
        case .tossDrop:
            return Rubric(ideal: 0...0.45, zeroLow: -inf, zeroHigh: 1.0, weight: 0.5, category: .toss,
                          tipLow: nil, tipHigh: "Toss the ball lower: it falls a long way before you hit it, which makes it fast and hard to time.")
        case .tossTime:
            return Rubric(ideal: 0.75...1.20, zeroLow: 0.4, zeroHigh: 1.75, weight: 0.4, category: .toss,
                          tipLow: "Toss the ball higher: you have very little time to bend your knees and swing.", tipHigh: "Check for a pause between the toss and the upward swing.")
        case .tossInFront:
            return Rubric(ideal: 0.12...0.50, zeroLow: -0.12, zeroHigh: 0.85, weight: 0.8, category: .toss,
                          tipLow: "Toss the ball further into the court, so that you hit it in front of you and move into the shot.",
                          tipHigh: "Your toss goes far into the court and you have to chase it. Toss it a little closer to you.")
        case .tossSide:
            return Rubric(ideal: -0.26...0.06, zeroLow: -0.50, zeroHigh: 0.36, weight: 0.6, category: .toss,
                          tipLow: "The ball is far over to your tossing side and makes you bend backwards. Toss it more above your front shoulder.",
                          tipHigh: "The ball is far out to your hitting side. Toss it more above your front shoulder, so that you can reach up instead of sideways.")
        case .tossHeight:
            return Rubric(ideal: 1.05...1.45, zeroLow: 0.80, zeroHigh: 1.7, weight: 0.5, category: .toss,
                          tipLow: "Stretch your tossing arm all the way up and leave it there for a moment, pointing at the ball.", tipHigh: nil)
        case .kneeFlexion:
            return Rubric(ideal: 103...128, zeroLow: 60, zeroHigh: 172, weight: 0.9, category: .preparation,
                          tipLow: "You go down very deep. A knee angle of 103 to 128° is enough and gets you up faster.",
                          tipHigh: "Bend your knees more in the trophy position (103 to 128°), so that you can push up into the ball.")
        case .shoulderTilt:
            return Rubric(ideal: 17...37, zeroLow: -8, zeroHigh: 75, weight: 0.5, category: .preparation,
                          tipLow: "In the trophy position lift your front shoulder and drop the hitting shoulder, as if to throw the racket up at the sky.", tipHigh: nil)
        case .trophyElbow:
            return Rubric(ideal: -0.05...0.14, zeroLow: -0.22, zeroHigh: 0.32, weight: 0.5, category: .preparation,
                          tipLow: "Raise your hitting elbow in the trophy position until it is in line with both shoulders.",
                          tipHigh: "Your hitting elbow is very high in the trophy position. Keep it in line with both shoulders.")
        case .trophyElbowAngle:
            return Rubric(ideal: 75...110, zeroLow: 30, zeroHigh: 170, weight: 0.3, category: .preparation,
                          tipLow: "Give your hitting arm more room in the trophy position: elbow bent to about a right angle, not folded up.",
                          tipHigh: "Bend your hitting elbow to about a right angle in the trophy position, so that the racket can drop behind your back.")
        case .legDrive:
            return Rubric(ideal: 0.06...0.35, zeroLow: 0.0, zeroHigh: inf, weight: 0.6, category: .contact,
                          tipLow: "Push up with your legs towards the ball. The push should start the swing.", tipHigh: nil)
        case .driveTime:
            return Rubric(ideal: 0.22...0.75, zeroLow: 0.05, zeroHigh: 1.3, weight: 0.3, category: .contact,
                          tipLow: nil, tipHigh: "Don't stop in the knee bend: let the push from your legs flow straight into the swing.")
        case .ballContactHeight:
            return Rubric(ideal: 1.46...1.75, zeroLow: 1.18, zeroHigh: inf, weight: 1.0, category: .contact,
                          tipLow: "Hit the ball higher: reach up and meet it at full stretch.", tipHigh: nil)
        case .contactHeight:
            return Rubric(ideal: 1.08...1.50, zeroLow: 0.85, zeroHigh: 1.8, weight: 1.0, category: .contact,
                          tipLow: "Reach up and hit at full stretch. You could meet the ball higher.", tipHigh: nil)
        case .armExtension:
            return Rubric(ideal: 0.90...1.05, zeroLow: 0.5, zeroHigh: 1.3, weight: 0.8, category: .contact,
                          tipLow: "Straighten your hitting arm at contact: reach up to the ball.", tipHigh: nil)
        case .serveFinishHeight:
            return Rubric(ideal: -0.2...0.70, zeroLow: -inf, zeroHigh: 1.1, weight: 0.4, category: .finish,
                          tipLow: nil, tipHigh: "Let the arm swing all the way down across your body after contact.")
        case .intoCourt:
            return Rubric(ideal: 0.15...0.80, zeroLow: -0.12, zeroHigh: inf, weight: 0.3, category: .finish,
                          tipLow: "Let your weight go into the court: land on your front foot, inside the baseline.", tipHigh: nil)
        case .trunkTilt:
            return Rubric(ideal: 0...45, zeroLow: -inf, zeroHigh: 68, weight: 0.3, category: .footwork,
                          tipLow: nil, tipHigh: "You lean a lot at contact. Toss the ball a little more above your front shoulder and stay balanced.")
        default:
            return nil
        }
    }

    private static func overheadRubric(_ key: MetricKey) -> Rubric? {
        switch key {
        case .contactHeight:
            return Rubric(ideal: 1.0...1.5, zeroLow: 0.8, zeroHigh: 1.8, weight: 1.0, category: .contact,
                          tipLow: "Get under the ball and hit it at full reach.", tipHigh: nil)
        case .armExtension, .trunkTilt, .serveFinishHeight:
            return serveRubric(key)
        default:
            return nil
        }
    }

    /// How trustworthy each metric is from each camera position (0 = not measurable).
    public static func reliability(_ key: MetricKey, view: CameraView, type: StrokeType = .unknown) -> Double {
        // Columns: back, sideBack, side, sideFront, front
        let serveTable: [MetricKey: [Double]] = [
            .tossPeak: [0.90, 0.90, 0.90, 0.90, 0.85],
            .tossDrop: [0.90, 0.90, 0.90, 0.90, 0.85],
            .tossTime: [0.80, 0.80, 0.80, 0.80, 0.80],
            .tossInFront: [0.0, 0.55, 0.85, 0.55, 0.0],
            .tossSide: [0.75, 0.0, 0.0, 0.0, 0.65],
            .tossHeight: [0.90, 0.90, 0.90, 0.90, 0.90],
            // A server stands sideways to the net: from behind the knees are seen in profile.
            .kneeFlexion: [0.80, 0.70, 0.60, 0.70, 0.75],
            .shoulderTilt: [0.50, 0.65, 0.80, 0.65, 0.50],
            .trophyElbow: [0.65, 0.75, 0.80, 0.75, 0.65],
            .trophyElbowAngle: [0.0, 0.40, 0.70, 0.40, 0.0],
            .legDrive: [0.80, 0.85, 0.90, 0.85, 0.80],
            .driveTime: [0.70, 0.70, 0.70, 0.70, 0.70],
            .jump: [0.40, 0.55, 0.75, 0.55, 0.40],
            .ballContactHeight: [0.90, 0.90, 0.90, 0.90, 0.85],
            // The arm is straight up at contact, which every camera position shows.
            .armExtension: [0.70, 0.70, 0.80, 0.70, 0.70],
            .intoCourt: [0.0, 0.60, 0.85, 0.60, 0.0],
        ]
        let table: [MetricKey: [Double]] = [
            .shoulderTurn: [0.80, 0.75, 0.70, 0.75, 0.80],
            .hipTurn: [0.70, 0.65, 0.60, 0.65, 0.70],
            // The difference of two uncertain angles: worth a look, not a judgement. On Djokovic's strokes it comes to 5 to 20°, and
            // professionals in studies had 27 ± 9°.
            .hipShoulderSeparation: [0.25, 0.25, 0.25, 0.25, 0.25],
            .legLoad: [0.75, 0.80, 0.90, 0.80, 0.75],
            .kneeFlexion: [0.55, 0.65, 0.90, 0.65, 0.55],
            .backswingSize: [0.55, 0.70, 0.80, 0.70, 0.55],
            .contactHeight: [0.85, 0.90, 0.90, 0.90, 0.85],
            .contactInFront: [0.0, 0.50, 0.90, 0.50, 0.0],
            .armExtension: [0.0, 0.60, 0.80, 0.60, 0.0],
            .headStability: [0.80, 0.80, 0.80, 0.80, 0.80],
            .swingLowToHigh: [0.85, 0.90, 0.90, 0.90, 0.85],
            .finishHeight: [0.85, 0.90, 0.90, 0.90, 0.85],
            .followThroughAcross: [0.85, 0.40, 0.0, 0.40, 0.85],
            .serveFinishHeight: [0.85, 0.90, 0.90, 0.90, 0.85],
            .trunkTilt: [0.70, 0.55, 0.70, 0.55, 0.70],
            .stanceWidth: [0.80, 0.30, 0.0, 0.30, 0.80],
            .splitStep: [0.70, 0.75, 0.75, 0.75, 0.70],
        ]
        guard let row = (type.isOverhead ? serveTable[key] : nil) ?? table[key] ?? serveTable[key] else { return 1 }   // informational metrics
        switch view {
        case .back, .auto: return row[0]
        case .sideBack: return row[1]
        case .side: return row[2]
        case .sideFront: return row[3]
        case .front: return row[4]
        }
    }

    /// Piecewise-linear score: 100 inside the ideal range, falling linearly to 0 at the zero points.
    static func score(_ v: Double, _ r: Rubric) -> Double {
        if r.ideal.contains(v) { return 100 }
        if v < r.ideal.lowerBound {
            guard r.zeroLow.isFinite else { return 100 }
            guard r.zeroLow < r.ideal.lowerBound else { return 0 }
            return max(0, 100 * (v - r.zeroLow) / (r.ideal.lowerBound - r.zeroLow))
        }
        guard r.zeroHigh.isFinite else { return 100 }
        guard r.zeroHigh > r.ideal.upperBound else { return 0 }
        return max(0, 100 * (r.zeroHigh - v) / (r.zeroHigh - r.ideal.upperBound))
    }

    /// How to draw a measurement next to its target: the values worth full marks, and as much on either side as
    /// it takes to lose all points.
    public struct Gauge: Sendable, Hashable {
        public var target: ClosedRange<Double>
        public var scale: ClosedRange<Double>
        /// Where a value lies on the scale, 0–1.
        public func position(_ v: Double) -> Double {
            ((v - scale.lowerBound) / max(1e-9, scale.upperBound - scale.lowerBound)).clamped(to: 0...1)
        }
    }

    /// Nil for what is not scored.
    public static func gauge(for key: MetricKey, type: StrokeType) -> Gauge? {
        guard key.unit != .boolean, let r = rubric(key, for: type) else { return nil }
        let width = r.ideal.upperBound - r.ideal.lowerBound
        // Where nothing is lost beyond the target, the scale ends with it.
        let low = r.tipLow == nil || !r.zeroLow.isFinite ? r.ideal.lowerBound : max(r.zeroLow, r.ideal.lowerBound - 1.5 * width)
        let high = r.tipHigh == nil || !r.zeroHigh.isFinite ? r.ideal.upperBound : min(r.zeroHigh, r.ideal.upperBound + 1.5 * width)
        return Gauge(target: r.ideal, scale: low...high)
    }

    /// The most a player can do (body heights, or degrees). A value beyond it is a wrong measurement, not a great
    /// serve: usually the camera moved, or it stands at another angle than assumed.
    static let limits: [MetricKey: ClosedRange<Double>] = [
        .legDrive: -0.05...0.33,             // professionals rise about half a metre from the deepest knee bend to the hit
        .intoCourt: -0.30...0.60,
        .jump: -0.05...0.35,
        .ballContactHeight: 1.05...1.75,
        .tossInFront: -0.60...0.95,
        .kneeFlexion: 50...182,
    ]

    static func isPlausible(_ v: Double, _ key: MetricKey, type: StrokeType) -> Bool {
        v.isFinite && (type != .serve || limits[key]?.contains(v) ?? true)
    }

    /// Scores raw metric values for one stroke.
    public static func assess(type: StrokeType, values all: [MetricKey: Double], view: CameraView, sights: [MetricKey: Sight] = [:],
                              missing: [MetricKey: Unmeasured.Reason] = [:])
        -> (metrics: [Metric], score: Double, categories: [CategoryScore], tips: [String], measuredShare: Double, unmeasured: [Unmeasured]) {
        let values = all.filter { isPlausible($0.value, $0.key, type: type) }
        var possible = 0.0
        for key in MetricKey.allCases {
            // The ball's height at contact replaces the hand's where the ball was seen.
            if type == .serve, key == (values[.ballContactHeight] == nil ? .ballContactHeight : .contactHeight) { continue }
            let rel = reliability(key, view: view, type: type)
            if let r = rubric(key, for: type), rel >= 0.3 { possible += r.weight * rel }
        }
        var metrics: [Metric] = []
        var tipCandidates: [(Double, String)] = []

        for key in MetricKey.allCases {
            guard let v = values[key], v.isFinite else { continue }
            let rel = reliability(key, view: view, type: type)
            guard let r = rubric(key, for: type) else {
                if rel > 0 { metrics.append(Metric(key: key, value: v, reliability: rel, sight: sights[key])) }
                continue
            }
            guard rel > 0 else { continue }
            let s = score(v, r)
            var tip: String? = nil
            if s < 70, rel >= 0.3 {
                tip = v < r.ideal.lowerBound ? r.tipLow : r.tipHigh
            }
            var metric = Metric(key: key, value: v, score: s, reliability: rel, tip: tip, sight: sights[key])
            setTarget(&metric, rubric: r)
            metrics.append(metric)
            if let tip { tipCandidates.append(((100 - s) * r.weight * rel, tip)) }
        }
        let technique = Technique(metrics, type: type)
        let tips = tipCandidates.sorted { $0.0 > $1.0 }.prefix(3).map { $0.1 }
        let measured = Set(metrics.map(\.key))
        let unmeasured = MetricKey.allCases.filter { !measured.contains($0) && belongs($0, to: type) }.compactMap { key -> Unmeasured? in
            // The hand tells how high the ball was hit where the ball itself wasn't seen, and the other way round.
            if type == .serve, key == .contactHeight || key == .ballContactHeight, measured.contains(.contactHeight) || measured.contains(.ballContactHeight) { return nil }
            if type == .serve, key == .contactHeight { return nil }
            return Unmeasured(key: key, reason: reliability(key, view: view, type: type) > 0 ? missing[key] ?? (key.isOfBall ? .ball : .hidden) : .view)
        }
        return (metrics, technique.score, technique.categories, Array(tips), possible > 0 ? technique.all.weight / possible : 0, unmeasured)
    }

    /// What is looked at in every stroke of a kind, scored or not.
    public static func belongs(_ key: MetricKey, to type: StrokeType) -> Bool {
        rubric(key, for: type) != nil || key == .handSpeed || (key == .hipShoulderSeparation && type.isGroundstroke)
    }

    /// The component scores describe technique. A final rating also needs enough evidence
    /// and a check on the result of the shot. Inconclusive landings never count as errors.
    static func ratingLimit(_ stroke: StrokeResult, playContinued: Bool) -> ScoreBreakdown.Limit? {
        var limit: ScoreBreakdown.Limit?
        func cap(_ value: Double, _ cause: ScoreBreakdown.Cause, _ explanation: String, rule: String? = nil) {
            if value < (limit?.value ?? 100) { limit = .init(cause: cause, explanation: explanation, value: value, rule: rule) }
        }
        let share = min(1, max(0, stroke.measuredShare ?? 0))
        let checks = stroke.metrics.filter { $0.score != nil && $0.reliability >= 0.3 }
        let contact = checks.contains { [.contactHeight, .ballContactHeight, .armExtension, .contactInFront].contains($0.key) }
        if !contact { cap(64, .visibility, "The camera could not verify the contact point.") }
        if checks.count < 3 { cap(49, .visibility, "Too few reliable checks for a high rating.") }
        if share < 1 {
            cap(35 + 65 * share, .visibility, "The camera captured \(Int((100 * share).rounded()))% of the weighted checks.",
                rule: "The visibility limit starts at 35 and adds up to 65 points in proportion to the share of checks the camera captured. More important checks carry more weight.")
        }
        if !stroke.typeEditedByUser && stroke.typeConfidence < 0.7 {
            cap(74, .classification, "The app is unsure which stroke you played. Correcting the stroke type updates the rating.")
        }
        let shot = stroke.shot
        let observed = shot?.bounceSeen == true && (shot?.landingError ?? .infinity) <= 0.65
        let net = shot?.netClearance.flatMap { clearance in
            shot?.netError.map { clearance < -max(0.12, 2 * $0) }
        } == true && shot?.clearsNet == false
        // Do not call a ball in the doubles alley out when the format isn't known.
        let missed = observed && shot?.isIn(doubles: true) == false
        let likelyMiss = net || missed || (stroke.type == .serve && stroke.serve?.landedIn == false && observed)
        if likelyMiss && !playContinued {
            cap(54, .likelyMiss, net ? "The tracked flight appears to hit the net." :
                stroke.type == .serve ? "The serve appears to miss the service box." : "The observed bounce appears out of play.")
        } else if !observed || (stroke.type == .serve ? stroke.serve?.landedIn != true : shot?.isIn(doubles: false) != true) {
            cap(89, .unknownLanding, "A rating of 90 or more requires a clear in-bounds bounce.")
        }
        return limit
    }

    static func review(_ stroke: inout StrokeResult, playContinued: Bool = false) {
        let technique = stroke.score
        stroke.scoreNote = nil
        guard let limit = ratingLimit(stroke, playContinued: playContinued) else { return }
        stroke.score = min(technique, limit.value)
        if technique.rounded() > stroke.score.rounded() {
            stroke.scoreNote = "\(limit.explanation) Technique \(Int(technique.rounded()))/100, rating capped at \(Int(stroke.score.rounded()))."
        }
    }

    /// A return contradicts an apparent fault, except across an edit in the recording.
    static func playContinued(after i: Int, in strokes: [StrokeResult], settings: AnalysisSettings) -> Bool {
        guard i + 1 < strokes.count else { return false }
        let t = strokes[i].contactTime, next = strokes[i + 1]
        return next.type != .serve && (next.ballSpeed ?? 0) >= 14
            && (1.2...4.2).contains((next.contactTime - t) / max(1, settings.slowMotionFactor))
            && !(settings.playBreaks ?? []).contains { $0 > t && $0 <= next.contactTime }
    }

    static func reviewAll(_ strokes: inout [StrokeResult], settings: AnalysisSettings) {
        for i in strokes.indices {
            let continued = playContinued(after: i, in: strokes, settings: settings)
            review(&strokes[i], playContinued: continued)
        }
    }

    /// Apply the same rubric to bundled reference videos without modifying their files.
    public static func rescore(_ report: inout AnalysisReport) {
        for i in report.strokes.indices {
            var s = report.strokes[i]
            let values = Dictionary(s.metrics.map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
            let sights = Dictionary(s.metrics.compactMap { m in m.sight.map { (m.key, $0) } }, uniquingKeysWith: { a, _ in a })
            let result = assess(type: s.type, values: values, view: report.cameraView, sights: sights)
            s.metrics = result.metrics
            s.score = result.score
            s.categoryScores = result.categories
            s.tips = result.tips
            s.measuredShare = result.measuredShare
            report.strokes[i] = s
        }
        reviewAll(&report.strokes, settings: report.settings)
        report.summary = summarize(report.strokes)
    }

    public static func grade(_ score: Double) -> String {
        switch score.rounded() {
        case 90...: return "Excellent"
        case 75..<90: return "Good"
        case 55..<75: return "Fair"
        default: return "Needs work"
        }
    }

    // MARK: What to work on

    /// One thing several strokes have in common: a weakness to work on, or a strength.
    public struct Point: Sendable, Hashable, Identifiable {
        public var id: String { "\(type.rawValue)|\(key.rawValue)" }
        public var type: StrokeType
        public var key: MetricKey
        /// Averages over the strokes in which it could be measured.
        public var average: Double
        public var score: Double
        public var tip: String
        public var idealLow: Double?
        public var idealHigh: Double?
        public var drill: Drill?
        /// The stroke that shows it most clearly (the worst one for a weakness, the best one for a strength).
        public var example: Int
        /// In how many strokes it could be measured.
        public var measured = 0
        /// For what is right on average, but not in every stroke: in how many it is off. The other numbers are then the averages of
        /// these. Nil = it is off on the whole.
        public var times: Int?

        /// "Backhands, on average" or "In 10 of 40 backhands"
        public var scope: String {
            let name = type.displayName, many = name.lowercased() + "s"
            if let times { return measured == 1 ? name : "In \(times) of \(measured) \(many)" }
            return measured == 1 ? name : name + "s, on average"
        }
    }

    private struct Collected {
        var type: StrokeType, key: MetricKey
        var deficit = 0.0, weight = 0.0
        var measured: [(stroke: Int, metric: Metric)] = []
        var score: Double { measured.map { $0.metric.score ?? 0 }.reduce(0, +) / Double(max(1, measured.count)) }
        var average: Double {
            // (Of what is there or not: the share.)
            key.unit == .boolean ? Stats.mean(measured.map(\.metric.value)) ?? 0 : ModelComparison.middle(measured.map(\.metric))
        }
        func point(tip: String, example: Int) -> Point {
            let m = measured.first?.metric
            return Point(type: type, key: key, average: average, score: score, tip: tip, idealLow: m?.idealLow, idealHigh: m?.idealHigh,
                         drill: Coaching.drill(for: key, type: type, value: average), example: example, measured: measured.count)
        }
    }
    private static func collect(_ strokes: [StrokeResult]) -> [Collected] {
        var all: [String: Collected] = [:]
        for st in strokes {
            for m in st.metrics {
                guard let sc = m.score, m.reliability >= 0.3, let r = rubric(m.key, for: st.type) else { continue }
                let k = "\(st.type.rawValue)|\(m.key.rawValue)"
                var a = all[k] ?? Collected(type: st.type, key: m.key, weight: r.weight)
                a.deficit += (100 - sc) * r.weight * m.reliability
                a.measured.append((st.id, m))
                all[k] = a
            }
        }
        return all.sorted { $0.key < $1.key }.map(\.value)
    }

    /// The weaknesses that cost the most, most important first.
    public static func focusPoints(_ strokes: [StrokeResult], limit: Int) -> [Point] {
        // The same advice for forehand and backhand is said once, and what the camera hardly shows is no reason for any.
        var said = Set<String>()
        return collect(strokes).sorted { $0.deficit > $1.deficit }.compactMap { c -> Point? in
            guard c.score < 70, let r = rubric(c.key, for: c.type), c.measured.contains(where: { $0.metric.reliability >= 0.5 }) else { return nil }
            // On balance too little or too much?
            let tip = (c.average < r.ideal.lowerBound ? r.tipLow : c.average > r.ideal.upperBound ? r.tipHigh : nil) ?? c.measured.compactMap(\.metric.tip).first
            guard let tip, let worst = c.measured.min(by: { ($0.metric.score ?? 100) < ($1.metric.score ?? 100) }) else { return nil }
            return c.point(tip: tip, example: worst.stroke)
        }.filter { said.insert($0.tip).inserted }.prefix(limit).map { $0 }
    }

    /// What goes wrong in part of the strokes only, most costly first. The averages hide it among all the good ones.
    static func lapses(_ strokes: [StrokeResult], besides known: [Point], limit: Int) -> [Point] {
        var said = Set(known.map(\.tip))
        let ids = Set(known.map(\.id))
        return collect(strokes).compactMap { c -> (point: Point, cost: Double)? in
            // (Too much in some and too little in others are two things.)
            let off = Dictionary(grouping: c.measured.filter { $0.metric.tip != nil && $0.metric.reliability >= 0.5 }) { $0.metric.tip ?? "" }
                .max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }
            // One in ten is no accident any more.
            guard let off, off.value.count * 10 >= c.measured.count, let worst = off.value.min(by: { ($0.metric.score ?? 100) < ($1.metric.score ?? 100) }) else { return nil }
            var part = c
            part.measured = off.value
            var point = part.point(tip: off.key, example: worst.stroke)
            point.measured = c.measured.count
            point.times = off.value.count
            return ids.contains(point.id) ? nil : (point, off.value.map { (100 - ($0.metric.score ?? 100)) * c.weight * $0.metric.reliability }.reduce(0, +))
        }
        .sorted { ($0.cost, $1.point.id) > ($1.cost, $0.point.id) }.map(\.point)
        .filter { said.insert($0.tip).inserted }.prefix(max(0, limit)).map { $0 }
    }

    /// What to work on: first what is off on the whole, then what goes wrong again and again.
    public static func workPoints(_ strokes: [StrokeResult], limit: Int) -> [Point] {
        let always = focusPoints(strokes, limit: min(3, limit))
        return always + lapses(strokes, besides: always, limit: limit - always.count)
    }

    /// What already works: best scores first, among equals the more important ones, always in the same order.
    public static func strongPoints(_ strokes: [StrokeResult], limit: Int) -> [Point] {
        var praised = Set<MetricKey>()
        return collect(strokes).filter { $0.score >= 85 && $0.key != .splitStep && $0.weight >= 0.5 }
            .sorted { a, b in
                let x = (a.score.rounded(), a.weight * Double(a.measured.count)), y = (b.score.rounded(), b.weight * Double(b.measured.count))
                return x != y ? x > y : (a.type.rawValue, a.key.rawValue) < (b.type.rawValue, b.key.rawValue)
            }
            .filter { praised.insert($0.key).inserted }
            .prefix(limit).compactMap { c in
                c.measured.max { ($0.metric.score ?? 0) < ($1.metric.score ?? 0) }.map { c.point(tip: "", example: $0.stroke) }
            }
    }

    /// The points one stroke loses, most costly first.
    public static func focusPoints(of stroke: StrokeResult, limit: Int) -> [Point] { focusPoints([stroke], limit: limit) }

    // MARK: Session summary

    public static func summarize(_ strokes: [StrokeResult]) -> SessionSummary {
        guard !strokes.isEmpty else { return .empty }
        let overall = strokes.map(\.score).reduce(0, +) / Double(strokes.count)

        var byType: [StrokeTypeSummary] = []
        for t in StrokeType.allCases {
            let s = strokes.filter { $0.type == t }
            guard !s.isEmpty else { continue }
            let speeds = s.map(\.peakHandSpeed).filter { $0 > 0 }      // 0 = could not be measured
            let balls = s.compactMap(\.ballSpeed)
            byType.append(StrokeTypeSummary(
                type: t, count: s.count,
                averageScore: s.map(\.score).reduce(0, +) / Double(s.count),
                averageHandSpeed: speeds.isEmpty ? 0 : speeds.reduce(0, +) / Double(speeds.count),
                maxHandSpeed: speeds.max() ?? 0,
                averageBallSpeed: balls.isEmpty ? nil : balls.reduce(0, +) / Double(balls.count),
                consistency: t == .serve ? ServeSummary(s)?.steadiness : consistency(s),
                maxBallSpeed: balls.max()))
        }

        var catSums: [ScoreCategory: [Double]] = [:]
        for st in strokes { for c in st.categoryScores { catSums[c.category, default: []].append(c.score) } }
        let categories = ScoreCategory.allCases.compactMap { c -> CategoryScore? in
            guard let v = catSums[c], !v.isEmpty else { return nil }
            return CategoryScore(category: c, score: v.reduce(0, +) / Double(v.count))
        }

        let tips = workPoints(strokes, limit: 4).map { p in
            let value = p.key.plainText.map { $0(p.average) }, times = p.times.map { "in \($0) of \(p.measured)" }
            let text = times.map { t in value.map { "\(t): \($0) on average" } ?? t } ?? value.map { "yours: \($0) on average" }
            return "\(p.type.displayName): \(p.tip)" + (text.map { " (\($0))" } ?? "")
        }
        let strengths = strongPoints(strokes, limit: 3).map { p in
            "\(p.type.displayName): \(p.key.displayName.lowercased())" + (p.key.plainText.map { " (\($0(p.average)))" } ?? "")
        }

        return SessionSummary(
            strokeCount: strokes.count,
            overallScore: overall,
            byType: byType.sorted { $0.count > $1.count },
            categoryScores: categories,
            topTips: tips,
            strengths: strengths,
            maxHandSpeed: strokes.map(\.peakHandSpeed).max() ?? 0,
            maxBallSpeed: strokes.compactMap(\.ballSpeed).max())
    }

    /// 0–100 repeatability score from the spread of contact height, forward-swing time and hand speed.
    static func consistency(_ strokes: [StrokeResult]) -> Double? {
        guard strokes.count >= 3 else { return nil }
        var parts: [Double] = []
        let heights = strokes.compactMap { $0.metric(.contactHeight)?.value }
        if heights.count >= 3, let sd = Stats.standardDeviation(heights) { parts.append(sd / 0.10) }
        let fwd = strokes.compactMap { $0.metric(.forwardSwingTime)?.value }
        if fwd.count >= 3, let sd = Stats.standardDeviation(fwd) { parts.append(sd / 0.08) }
        let sp = strokes.map(\.peakHandSpeed).filter { $0 > 0 }
        if sp.count >= 3, let sd = Stats.standardDeviation(sp), let m = Stats.mean(sp), m > 0 { parts.append((sd / m) / 0.30) }
        guard !parts.isEmpty else { return nil }
        let spread = parts.reduce(0, +) / Double(parts.count)
        return 100 * (1 - spread.clamped(to: 0...1))
    }
}
