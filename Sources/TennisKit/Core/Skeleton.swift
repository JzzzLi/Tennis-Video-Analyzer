import Foundation
import CoreGraphics

/// Body side (anatomical, from the player's own point of view).
public enum Side: String, Codable, CaseIterable, Sendable, Hashable {
    case left, right
    public var opposite: Side { self == .left ? .right : .left }
    /// +1 for right, −1 for left.
    public var sign: Double { self == .right ? 1 : -1 }
}

/// The 19 body landmarks produced by the 2D pose detector.
public enum Joint: Int, CaseIterable, Codable, Sendable {
    case nose = 0, leftEye, rightEye, leftEar, rightEar, neck,
         leftShoulder, rightShoulder, leftElbow, rightElbow, leftWrist, rightWrist,
         root, leftHip, rightHip, leftKnee, rightKnee, leftAnkle, rightAnkle

    public static let count = 19

    public var mirrored: Joint {
        switch self {
        case .leftEye: return .rightEye
        case .rightEye: return .leftEye
        case .leftEar: return .rightEar
        case .rightEar: return .leftEar
        case .leftShoulder: return .rightShoulder
        case .rightShoulder: return .leftShoulder
        case .leftElbow: return .rightElbow
        case .rightElbow: return .leftElbow
        case .leftWrist: return .rightWrist
        case .rightWrist: return .leftWrist
        case .leftHip: return .rightHip
        case .rightHip: return .leftHip
        case .leftKnee: return .rightKnee
        case .rightKnee: return .leftKnee
        case .leftAnkle: return .rightAnkle
        case .rightAnkle: return .leftAnkle
        default: return self
        }
    }

    public static func eye(_ s: Side) -> Joint { s == .left ? .leftEye : .rightEye }
    public static func ear(_ s: Side) -> Joint { s == .left ? .leftEar : .rightEar }
    public static func shoulder(_ s: Side) -> Joint { s == .left ? .leftShoulder : .rightShoulder }
    public static func elbow(_ s: Side) -> Joint { s == .left ? .leftElbow : .rightElbow }
    public static func wrist(_ s: Side) -> Joint { s == .left ? .leftWrist : .rightWrist }
    public static func hip(_ s: Side) -> Joint { s == .left ? .leftHip : .rightHip }
    public static func knee(_ s: Side) -> Joint { s == .left ? .leftKnee : .rightKnee }
    public static func ankle(_ s: Side) -> Joint { s == .left ? .leftAnkle : .rightAnkle }

    /// Joints that belong to the arms, legs and head (used for left/right swap repair).
    public static let armJoints: [Joint] = [.leftShoulder, .rightShoulder, .leftElbow, .rightElbow, .leftWrist, .rightWrist]
    public static let legJoints: [Joint] = [.leftHip, .rightHip, .leftKnee, .rightKnee, .leftAnkle, .rightAnkle]
    public static let headJoints: [Joint] = [.leftEye, .rightEye, .leftEar, .rightEar]

    /// Line segments used to draw a stick figure.
    public static let bones: [(Joint, Joint)] = [
        (.leftShoulder, .rightShoulder),
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.leftShoulder, .leftHip), (.rightShoulder, .rightHip), (.leftHip, .rightHip),
        (.leftHip, .leftKnee), (.leftKnee, .leftAnkle),
        (.rightHip, .rightKnee), (.rightKnee, .rightAnkle),
        (.neck, .nose), (.nose, .leftEye), (.nose, .rightEye), (.leftEye, .leftEar), (.rightEye, .rightEar),
    ]

    public var isLeft: Bool {
        switch self {
        case .leftEye, .leftEar, .leftShoulder, .leftElbow, .leftWrist, .leftHip, .leftKnee, .leftAnkle: return true
        default: return false
        }
    }
    public var isRight: Bool { mirrored != self && !isLeft }
}

/// A single 2D skeleton in display-oriented pixel coordinates (y down).
public struct Skeleton: Sendable, Equatable {
    public var points: [Vec2]
    public var confidences: [Float]

    /// Below this confidence a landmark is treated as "not detected".
    public static let minimumConfidence: Float = 0.12

    public init() {
        points = Array(repeating: .zero, count: Joint.count)
        confidences = Array(repeating: 0, count: Joint.count)
    }

    public init(points: [Vec2], confidences: [Float]) {
        precondition(points.count == Joint.count && confidences.count == Joint.count)
        self.points = points
        self.confidences = confidences
    }

    /// The landmark position, or nil if it was not detected with enough confidence.
    public subscript(_ j: Joint) -> Vec2? {
        confidences[j.rawValue] >= Skeleton.minimumConfidence ? points[j.rawValue] : nil
    }

    public func confidence(_ j: Joint) -> Float { confidences[j.rawValue] }

    public mutating func set(_ j: Joint, _ p: Vec2, confidence c: Float) {
        points[j.rawValue] = p
        confidences[j.rawValue] = c
    }

    public mutating func remove(_ j: Joint) { confidences[j.rawValue] = 0 }

    public var detectedCount: Int { confidences.filter { $0 >= Skeleton.minimumConfidence }.count }

    public var meanConfidence: Double {
        let c = confidences.filter { $0 >= Skeleton.minimumConfidence }
        return c.isEmpty ? 0 : Double(c.reduce(0, +)) / Double(c.count)
    }

    /// Bounding box of detected landmarks.
    public var boundingBox: CGRect? {
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        var n = 0
        for j in Joint.allCases {
            guard let p = self[j] else { continue }
            minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y); n += 1
        }
        guard n >= 3 else { return nil }
        return CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
    }

    /// Neck (mid-shoulder) falling back to the shoulder midpoint.
    public var neckPoint: Vec2? {
        if let n = self[.neck] { return n }
        if let l = self[.leftShoulder], let r = self[.rightShoulder] { return Vec2.midpoint(l, r) }
        return nil
    }

    /// Root (mid-hip) falling back to the hip midpoint.
    public var rootPoint: Vec2? {
        if let r = self[.root] { return r }
        if let l = self[.leftHip], let r = self[.rightHip] { return Vec2.midpoint(l, r) }
        return nil
    }

    /// Swap left/right labels for the given joints (pairs are swapped together).
    public mutating func swapLeftRight(_ joints: [Joint]) {
        var done = Set<Int>()
        for j in joints where j.mirrored != j && !done.contains(j.rawValue) {
            let m = j.mirrored
            points.swapAt(j.rawValue, m.rawValue)
            confidences.swapAt(j.rawValue, m.rawValue)
            done.insert(j.rawValue); done.insert(m.rawValue)
        }
    }

    public func mirroredLabels() -> Skeleton {
        var s = self
        s.swapLeftRight(Joint.allCases)
        return s
    }

    /// Apply a transform to all points.
    public func mapped(_ f: (Vec2) -> Vec2) -> Skeleton {
        var s = self
        s.points = points.map(f)
        return s
    }
}

extension Skeleton: Codable {
    // Compact encoding: {"p":[x0,y0,x1,y1,...],"c":[c0,c1,...]}
    private enum CodingKeys: String, CodingKey { case p, c }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let flat = try c.decode([Double].self, forKey: .p)
        let conf = try c.decode([Float].self, forKey: .c)
        guard flat.count == Joint.count * 2, conf.count == Joint.count else {
            throw DecodingError.dataCorruptedError(forKey: .p, in: c, debugDescription: "Unexpected skeleton size")
        }
        points = (0..<Joint.count).map { Vec2(flat[2 * $0], flat[2 * $0 + 1]) }
        confidences = conf
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        var flat: [Double] = []
        flat.reserveCapacity(Joint.count * 2)
        for (i, p) in points.enumerated() {
            let visible = confidences[i] > 0
            flat.append(visible ? (p.x * 10).rounded() / 10 : 0)
            flat.append(visible ? (p.y * 10).rounded() / 10 : 0)
        }
        try c.encode(flat, forKey: .p)
        try c.encode(confidences.map { ($0 * 100).rounded() / 100 }, forKey: .c)
    }
}
