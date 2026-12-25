import Foundation

/// The unit speeds are shown in. Everything is calculated in metres per second.
public enum SpeedUnit: String, Codable, CaseIterable, Sendable, Identifiable {
    case kmh, mph, mps

    public var id: String { rawValue }
    public var symbol: String {
        switch self {
        case .kmh: return "km/h"
        case .mph: return "mph"
        case .mps: return "m/s"
        }
    }
    public var displayName: String {
        switch self {
        case .kmh: return "Kilometers per hour (km/h)"
        case .mph: return "Miles per hour (mph)"
        case .mps: return "Meters per second (m/s)"
        }
    }

    public func value(_ metersPerSecond: Double) -> Double {
        switch self {
        case .kmh: return metersPerSecond * 3.6
        case .mph: return metersPerSecond * 2.236936
        case .mps: return metersPerSecond
        }
    }

    /// The number alone, e.g. for chart labels.
    public func number(_ metersPerSecond: Double) -> String {
        guard metersPerSecond.isFinite else { return "–" }
        return String(format: self == .mps ? "%.1f" : "%.0f", value(metersPerSecond))
    }

    public func format(_ metersPerSecond: Double?) -> String {
        guard let v = metersPerSecond, v.isFinite else { return "–" }
        return "\(number(v)) \(symbol)"
    }

    /// What people in this region use on the road.
    public static func usual(for locale: Locale = .current) -> SpeedUnit {
        locale.measurementSystem == .metric ? .kmh : .mph
    }
}

/// The unit lengths on the body are shown in.
public enum LengthUnit: Sendable {
    case centimeters, inches

    /// Lengths go with the unit chosen for speeds: inches with miles, centimeters with the rest.
    public init(matching speed: SpeedUnit) { self = speed == .mph ? .inches : .centimeters }

    public var symbol: String { self == .inches ? "in" : "cm" }
    public func number(_ meters: Double) -> String {
        guard meters.isFinite else { return "–" }
        return Self.whole(self == .inches ? meters / 0.0254 : meters * 100)
    }
    /// A whole number with a proper minus sign, and never "−0".
    static func whole(_ v: Double) -> String {
        let n = v.rounded()
        return n == 0 ? "0" : String(format: n < 0 ? "−%.0f" : "%.0f", abs(n))
    }
    /// Heights well above the head: "2.75 m" or "9′ 0″".
    public func tall(_ meters: Double) -> (number: String, symbol: String) {
        guard meters.isFinite else { return ("–", "") }
        guard self == .inches else { return (String(format: "%.2f", meters), " m") }
        let inches = Int((meters / 0.0254).rounded())
        return ("\(inches / 12)′ \(inches % 12)″", "")
    }
}

/// Reads a body height the way people write it.
public enum BodyHeight {
    /// Plausible player heights, cm (children included).
    public static let range = 90.0...230.0

    /// Centimetres from "182", "182 cm", "1.82", "1,82 m", "5'11", "5′ 11″" or "5 ft 11 in"; nil if it is
    /// not a plausible height.
    public static func centimeters(from text: String) -> Double? {
        let t = text.lowercased().replacingOccurrences(of: ",", with: ".")
        let numbers = t.split(whereSeparator: { !($0.isASCII && $0.isNumber) && $0 != "." }).compactMap { Double($0) }
        guard let first = numbers.first else { return nil }
        let cm: Double
        if t.contains(where: { "'′’`".contains($0) }) || t.contains("ft") || t.contains("feet") || t.contains("foot") {
            let inches = numbers.count > 1 ? numbers[1] : 0
            guard numbers.count <= 2, inches < 12 else { return nil }
            cm = first * 30.48 + inches * 2.54
        } else {
            guard numbers.count == 1 else { return nil }
            cm = first < 3 ? first * 100 : first
        }
        return range.contains(cm) ? cm : nil
    }
}

/// How wide a camera sees.
public enum LensAngle {
    /// Field of view across the long side of a video picture, degrees, for a 35 mm equivalent focal
    /// length. Focal lengths are compared by the diagonal; phone sensors are 4:3, a video uses their full
    /// width, less a margin that image stabilization needs: some 18%, going by courts in real phone videos.
    public static func fieldOfView(focalLength35mm f: Double) -> Double? {
        guard f >= 8, f <= 600 else { return nil }
        let halfWidth = 0.8 * 43.27 / 2
        return Angle.degrees(2 * atan(0.82 * halfWidth / f))
    }

    /// A phone's main camera (24–26 mm).
    public static let mainCamera = 61.0
}
