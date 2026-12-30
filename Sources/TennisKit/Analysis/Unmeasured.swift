import Foundation

/// Something that can't be told about a stroke, and why not.
public struct Unmeasured: Codable, Sendable, Hashable, Identifiable {
    public enum Reason: String, Codable, Sendable {
        /// It doesn't show from where the camera stands.
        case view
        /// The part of the body it is measured on was hidden, blurred or outside the picture.
        case hidden
        /// Too little of the video lies before the hit.
        case tooShort
        /// Very different values would look about the same.
        case unsure
        /// The ball couldn't be followed.
        case ball
    }
    public var key: MetricKey
    public var reason: Reason
    public var id: String { key.rawValue }

    public init(key: MetricKey, reason: Reason) { self.key = key; self.reason = reason }
}

extension Unmeasured {
    /// Why it is missing, in a few words: "the hand is blurred or hidden at that moment".
    public var text: String {
        switch reason {
        case .view:
            switch key {
            case .followThroughAcross, .stanceWidth, .tossSide: return "only shows from behind"
            case .contactInFront, .armExtension, .tossInFront, .intoCourt, .trophyElbowAngle: return "only shows from the side"
            default: return "doesn't show from this camera position"
            }
        case .hidden:
            switch key {
            case .shoulderTurn, .hipTurn, .hipShoulderSeparation: return "the shoulders and hips aren't seen clearly"
            case .legLoad, .kneeFlexion, .stanceWidth, .splitStep, .legDrive, .driveTime, .jump, .intoCourt: return "the legs aren't seen clearly"
            case .trunkTilt, .headStability, .shoulderTilt: return "the body isn't seen clearly at that moment"
            default: return "the hand is blurred or hidden at that moment"
            }
        case .tooShort: return "the video starts too shortly before the hit"
        case .unsure:
            switch key {
            case .splitStep: return "it isn't clear whether that was a hop"
            case .armExtension: return "from here a bent arm and a straight one look the same"
            default: return "from here very different turns look the same"
            }
        case .ball: return "the ball couldn't be followed"
        }
    }
}

/// Several things that couldn't be measured for the same reason.
public struct UnmeasuredGroup: Sendable, Hashable, Identifiable {
    public var id: String { reason }
    public var keys: [MetricKey]
    /// See `Unmeasured.text`.
    public var reason: String

    /// "Contact height, arm extension at contact"
    public var names: String {
        keys.enumerated().map { i, k in
            let name = k.displayName
            return i == 0 ? name : name.prefix(1).lowercased() + name.dropFirst()
        }.joined(separator: ", ")
    }

    /// The reasons in the order in which they come first.
    public init(keys: [MetricKey], reason: String) { self.keys = keys; self.reason = reason }
    public static func all(_ list: [Unmeasured]) -> [UnmeasuredGroup] {
        var out: [UnmeasuredGroup] = []
        for u in list {
            if let i = out.firstIndex(where: { $0.reason == u.text }) { out[i].keys.append(u.key) } else { out.append(UnmeasuredGroup(keys: [u.key], reason: u.text)) }
        }
        return out
    }
}

extension MetricKey {
    /// Measured on the ball, not on the body.
    var isOfBall: Bool {
        switch self {
        case .ballSpeed, .ballContactHeight, .tossPeak, .tossDrop, .tossTime, .tossInFront, .tossSide: return true
        default: return false
        }
    }
}
