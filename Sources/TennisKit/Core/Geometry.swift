import Foundation
import CoreGraphics

/// A 2D vector / point. In image space x grows to the right and y grows downwards (pixels).
public struct Vec2: Hashable, Sendable, CustomStringConvertible {
    public var x: Double
    public var y: Double

    @inlinable public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public init(_ p: CGPoint) { self.init(Double(p.x), Double(p.y)) }

    public static let zero = Vec2(0, 0)

    @inlinable public var length: Double { (x * x + y * y).squareRoot() }
    @inlinable public var lengthSquared: Double { x * x + y * y }
    public var normalized: Vec2 { let l = length; return l > 1e-12 ? Vec2(x / l, y / l) : .zero }
    public var perpendicular: Vec2 { Vec2(-y, x) }
    public var isFinite: Bool { x.isFinite && y.isFinite }
    public var cgPoint: CGPoint { CGPoint(x: x, y: y) }
    public var description: String { String(format: "(%.1f, %.1f)", x, y) }

    @inlinable public func dot(_ o: Vec2) -> Double { x * o.x + y * o.y }
    @inlinable public func cross(_ o: Vec2) -> Double { x * o.y - y * o.x }
    @inlinable public func distance(to o: Vec2) -> Double { (self - o).length }

    @inlinable public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    @inlinable public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    @inlinable public static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
    @inlinable public static func * (s: Double, a: Vec2) -> Vec2 { Vec2(a.x * s, a.y * s) }
    @inlinable public static func / (a: Vec2, s: Double) -> Vec2 { Vec2(a.x / s, a.y / s) }
    @inlinable public static prefix func - (a: Vec2) -> Vec2 { Vec2(-a.x, -a.y) }
    @inlinable public static func += (a: inout Vec2, b: Vec2) { a = a + b }
    @inlinable public static func -= (a: inout Vec2, b: Vec2) { a = a - b }

    public static func lerp(_ a: Vec2, _ b: Vec2, _ t: Double) -> Vec2 { a + (b - a) * t }
    public static func midpoint(_ a: Vec2, _ b: Vec2) -> Vec2 { (a + b) * 0.5 }
}

extension Vec2: Codable {
    // Encoded compactly as [x, y].
    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        x = try c.decode(Double.self)
        y = try c.decode(Double.self)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode((x * 100).rounded() / 100)
        try c.encode((y * 100).rounded() / 100)
    }
}

/// A 3D vector (used by the synthetic player model and court geometry).
public struct Vec3: Hashable, Sendable, Codable {
    public var x: Double
    public var y: Double
    public var z: Double

    @inlinable public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    public static let zero = Vec3(0, 0, 0)
    public static let up = Vec3(0, 1, 0)

    @inlinable public var length: Double { (x * x + y * y + z * z).squareRoot() }
    public var normalized: Vec3 { let l = length; return l > 1e-12 ? self / l : .zero }

    @inlinable public func dot(_ o: Vec3) -> Double { x * o.x + y * o.y + z * o.z }
    @inlinable public func distance(to o: Vec3) -> Double { (self - o).length }
    @inlinable public func cross(_ o: Vec3) -> Vec3 {
        Vec3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x)
    }
    @inlinable public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    @inlinable public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    @inlinable public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    @inlinable public static func * (s: Double, a: Vec3) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    @inlinable public static func / (a: Vec3, s: Double) -> Vec3 { Vec3(a.x / s, a.y / s, a.z / s) }
    @inlinable public static prefix func - (a: Vec3) -> Vec3 { Vec3(-a.x, -a.y, -a.z) }
    public static func lerp(_ a: Vec3, _ b: Vec3, _ t: Double) -> Vec3 { a + (b - a) * t }
}

public enum Angle {
    @inlinable public static func degrees(_ radians: Double) -> Double { radians * 180 / .pi }
    @inlinable public static func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }

    /// Interior angle (degrees, 0...180) at vertex `b` of the polyline a–b–c.
    public static func interior(_ a: Vec2, _ b: Vec2, _ c: Vec2) -> Double? {
        let u = a - b, v = c - b
        let lu = u.length, lv = v.length
        guard lu > 1e-9, lv > 1e-9 else { return nil }
        let cosA = max(-1, min(1, u.dot(v) / (lu * lv)))
        return degrees(acos(cosA))
    }

    /// Signed angle (degrees) of an image-space vector away from "straight up" (−y).
    /// Positive values lean towards image-right.
    public static func fromVertical(_ v: Vec2) -> Double {
        degrees(atan2(v.x, -v.y))
    }
}

extension CGRect {
    public var center: CGPoint { CGPoint(x: midX, y: midY) }

    public func intersectionOverUnion(_ other: CGRect) -> Double {
        let inter = intersection(other)
        guard !inter.isNull, inter.width > 0, inter.height > 0 else { return 0 }
        let i = Double(inter.width * inter.height)
        let u = Double(width * height + other.width * other.height) - i
        return u > 0 ? i / u : 0
    }
}

/// Aspect-fit a content size inside a container rectangle (like AVMakeRect).
public func aspectFitRect(content: CGSize, in container: CGRect) -> CGRect {
    guard content.width > 0, content.height > 0, container.width > 0, container.height > 0 else { return container }
    let s = min(container.width / content.width, container.height / content.height)
    let w = content.width * s, h = content.height * s
    return CGRect(x: container.midX - w / 2, y: container.midY - h / 2, width: w, height: h)
}
