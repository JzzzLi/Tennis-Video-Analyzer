import Foundation

/// An exercise that trains one thing.
public struct Drill: Sendable, Hashable {
    public var title: String
    public var steps: String
    public init(_ title: String, _ steps: String) { self.title = title; self.steps = steps }
}

/// Exercises for everything the analysis can criticise. They are common coaching drills that need no more
/// than a racket, some balls and a court (or a wall).
public enum Coaching {

    /// What to look for in the picture of a key moment.
    public static func cue(for kind: KeyMoment.Kind, type: StrokeType) -> String {
        switch (type, kind) {
        case (.serve, .start): return "Side on to the net, weight settled, no hurry."
        case (.serve, .release): return "The ball leaves a straight arm, and the arm stays up."
        case (.serve, .trophy): return "Deepest knee bend: front arm up, hitting elbow about as high as the shoulder."
        case (.serve, .drop): return "The legs have pushed up, and the racket hangs down behind your back."
        case (.serve, .contact): return "At full stretch, with the ball in front of you."
        case (.serve, .finish): return "The arm swings down across your body and you land inside the court."
        case (.overhead, .racketBack): return "Racket up early, front hand pointing at the ball."
        case (.overhead, .contact): return "At full stretch, with the ball in front of you."
        case (_, .start): return "A small hop as your opponent hits, then turn."
        case (_, .racketBack) where type.isVolley: return "Only a short take-back: the racket stays in front of you."
        case (_, .racketBack): return "Shoulders turned away from the net, knees bent."
        case (_, .contact) where type.isVolley: return "Well in front of you, with a firm wrist."
        case (_, .contact): return "The ball in front of your body, your head still."
        case (_, .finish) where type.isVolley: return "A short finish towards the target."
        case (_, .finish): return "The racket ends high, on the other side of your body."
        default: return ""
        }
    }

    /// - Parameter value: the player's value, to tell "too little" from "too much" where the exercises differ.
    public static func drill(for key: MetricKey, type: StrokeType, value: Double) -> Drill? {
        type == .serve || type == .overhead ? serveDrill(key, value: value) : strokeDrill(key, type: type)
    }

    private static func serveDrill(_ key: MetricKey, value: Double) -> Drill? {
        switch key {
        case .tossDrop:
            return Drill("Toss to a mark", "Hold your racket straight up at the height you hit the ball, and note a spot on the fence just above its tip. Toss 20 balls so that they turn around at that spot. Only then add the swing.")
        case .tossTime:
            return Drill("Toss, load, catch", "Toss the ball, bend your knees while it rises, and catch it at full stretch with your tossing hand. If there is no time to bend, toss higher. Do 10 in a row, then serve with the same toss.")
        case .tossInFront, .tossSide:
            return Drill("Let it drop", "Lay your racket on the ground in front of your front foot, pointing at the net post to your hitting side. Toss without hitting: the ball should land on the strings. Do 20 tosses before every practice.")
        case .tossHeight:
            return Drill("Hold the arm up", "Toss and leave your arm stretched out, pointing at the ball, until you start to swing. Serve 10 balls like this at half speed.")
        case .kneeFlexion:
            return Drill("Sit and jump", "Without a ball, go into the trophy position, bend your knees as if sitting down on a high stool, and jump up as you swing. Do 10, then the same with a ball. Your weight stays on the balls of your feet.")
        case .shoulderTilt:
            return Drill("Throw up high", "Stand sideways, point your front hand up and throw a ball as high as you can over the fence. Notice how your front shoulder comes up by itself. Do 10 throws, then serve with the same feeling.")
        case .trophyElbow, .trophyElbowAngle:
            return Drill("Start from the trophy", "Begin in the trophy position: elbow at shoulder height and bent to a right angle, racket pointing up, tossing arm up. Toss from there and hit 15 serves. Check yourself in a mirror or window.")
        case .legDrive, .driveTime, .jump:
            return Drill("Jump into the serve", "Serve at half speed: bend your knees, then push off so that both feet leave the ground before you hit. The jump comes from pushing up, not from pulling your feet up. Do 15, then serve normally.")
        case .ballContactHeight, .contactHeight, .armExtension:
            return Drill("Tap the fence", "Stand an arm's length from the fence, reach up with your racket at full stretch and tap it 10 times: this is your contact point. Then serve 10 balls slowly and hit each one at that height.")
        case .serveFinishHeight:
            return Drill("Swing to the pocket", "Serve at half speed and let the racket finish beside your opposite leg. Stay in that position for two seconds.")
        case .intoCourt:
            return Drill("Land inside", "Put a ball on the court about 50 cm inside the baseline. Serve and land on your front foot next to it, then stand still for a second.")
        case .trunkTilt:
            return Drill("Freeze the landing", "Serve at two thirds of your speed and stay on your front leg for two seconds after landing. If you fall to one side, the toss was too far over there.")
        default:
            return nil
        }
    }

    private static func strokeDrill(_ key: MetricKey, type: StrokeType) -> Drill? {
        let backhand = type == .backhand || type == .backhandVolley
        switch key {
        case .shoulderTurn, .hipShoulderSeparation, .hipTurn:
            return backhand
                ? Drill("Show your back", "Before each backhand turn until your partner can see your back. Hit 20 balls fed slowly and pause for a moment in this position.")
                : Drill("Chin on the shoulder", "On each forehand turn until your chin touches your front shoulder and your other hand points at the side fence. Hit 20 balls fed slowly.")
        case .legLoad, .kneeFlexion:
            return type.isVolley
                ? Drill("Low volleys", "Volley 20 balls that arrive below the net and get down with your knees instead of the racket head.")
                : Drill("Sit, then lift", "Shadow swing: bend your knees as the racket goes back, push up as it comes forward. Do 15 repeats, then 20 fed balls with the same rhythm.")
        case .backswingSize:
            return Drill("Volley at the fence", "Stand with your back against the fence and volley balls fed to you. The racket must not touch the fence.")
        case .contactInFront:
            return Drill("Catch in front", "Let a partner feed balls and catch each one with your hand stretched out in front of your front hip. Then hit 20 balls at exactly that spot.")
        case .armExtension:
            return Drill("Two balls through", "Imagine a second ball right behind the first and hit through both. Hit 20 balls and stretch the arm towards the target after contact.")
        case .contactHeight:
            return Drill("Move your feet first", "Let a partner feed short and deep balls in turn. Move until you can hit each one between waist and chest.")
        case .headStability:
            return Drill("Keep looking", "Look at the contact point until your shoulder touches your chin; only then look up. Hit 20 balls and say \u{201C}hit\u{201D} at the moment of contact.")
        case .swingLowToHigh, .finishHeight:
            return Drill("Brush up the net", "Stand close to the net, start with the racket head below the tape and brush up over it. Then hit 20 balls with plenty of spin, high over the net.")
        case .followThroughAcross:
            return Drill("Catch the racket", "Finish every swing by catching the racket with your other hand over your shoulder. Hit 20 balls.")
        case .trunkTilt, .stanceWidth:
            return Drill("Freeze", "After each stroke stay in the finish for two seconds without taking a step. Hit 20 balls. If you wobble, widen your stance.")
        case .splitStep:
            return Drill("Hop on the hit", "Every time your partner hits the ball, make a small hop and land on both feet. Rally for 5 minutes and think of nothing else.")
        default:
            return nil
        }
    }
}
