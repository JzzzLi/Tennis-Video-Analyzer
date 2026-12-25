import Foundation

/// A camera whose place at the court is known. It tells where a point of the court is seen in the picture, and which
/// points of the court a place in the picture can be.
///
/// Court coordinates are metres: x across the court (0 = middle, + = right when looking from the player's baseline to
/// the net), y up, z along the court (0 = the player's baseline, 23.77 = the other one). What `CourtModel` and
/// `Homography` call (x, y) on the ground is (x, 0, z) here.
public struct CourtCamera: Codable, Sendable, Equatable {
    public var position: Vec3
    /// Where it looks, radians. Yaw: 0 = along the court towards the far baseline, + = to the right. Pitch: + = down.
    /// Roll: + = the camera is turned clockwise.
    public var yaw: Double
    public var pitch: Double
    public var roll: Double
    /// Focal length, and the size of the picture, in pixels.
    public var focal: Double
    public var width: Double
    public var height: Double
    /// How much the lens bends straight lines: this share is added to the distance from the middle of the picture at the
    /// end of its long side, and less further in (with the square of the distance).
    public var bend: Double

    public init(position: Vec3, yaw: Double, pitch: Double, roll: Double, focal: Double, width: Double, height: Double, bend: Double = 0) {
        self.position = position
        self.yaw = yaw; self.pitch = pitch; self.roll = roll
        self.focal = focal
        self.width = width; self.height = height
        self.bend = bend
    }

    /// The camera's axes in court coordinates.
    public struct Axes: Sendable {
        public var right: Vec3, up: Vec3, forward: Vec3
    }

    public var axes: Axes {
        let forward = Vec3(sin(yaw) * cos(pitch), -sin(pitch), cos(yaw) * cos(pitch))
        let right = Vec3(cos(yaw), 0, -sin(yaw)), up = forward.cross(right)
        let c = cos(roll), s = sin(roll)
        return Axes(right: right * c - up * s, up: up * c + right * s, forward: forward)
    }

    /// From its axes; they must be at right angles to each other.
    init(position: Vec3, axes: Axes, focal: Double, width: Double, height: Double) {
        let f = axes.forward
        let yaw = atan2(f.x, f.z), pitch = asin((-f.y).clamped(to: -1...1))
        let level = Vec3(cos(yaw), 0, -sin(yaw))
        self.init(position: position, yaw: yaw, pitch: pitch, roll: atan2(-axes.right.dot(f.cross(level)), axes.right.dot(level)),
                  focal: focal, width: width, height: height)
    }

    /// How far a point lies in front of the camera, m.
    public func depth(of p: Vec3) -> Double { (p - position).dot(axes.forward) }

    public func project(_ p: Vec3) -> Vec2? { Projector(self).project(p) }

    /// The place on the ground that is seen there; nil above the horizon.
    public func ground(at p: Vec2) -> Vec2? { place(at: p, height: 0).map { Vec2($0.x, $0.z) } }

    /// The point at a given height above the ground that is seen there.
    public func place(at p: Vec2, height: Double) -> Vec3? {
        let ray = direction(to: p), drop = height - position.y
        guard abs(ray.y) > 1e-9 else { return nil }
        let k = drop / ray.y
        guard k > 0, k < 1e4 else { return nil }
        return position + ray * k
    }

    /// The direction in which something seen there lies; its share along the line of sight is 1.
    public func direction(to p: Vec2) -> Vec3 {
        let a = axes, q = straightened(p)
        return a.forward + a.right * ((q.x - width / 2) / focal) - a.up * ((q.y - height / 2) / focal)
    }

    /// Where a lens that keeps straight lines straight would show it.
    func straightened(_ p: Vec2) -> Vec2 {
        guard bend != 0 else { return p }
        let middle = Vec2(width / 2, height / 2), d = p - middle, reach = max(width, height) / 2
        var q = d
        for _ in 0..<6 { q = d / (1 + bend * q.lengthSquared / (reach * reach)) }
        return middle + q
    }

    /// Picture to ground, as a plane-to-plane mapping (which leaves out what the lens bends).
    public var imageToCourt: Homography? {
        let a = axes, c = position, cx = width / 2, cy = height / 2
        // A point (x, z) on the ground: right, up and forward parts are linear in x, z and 1.
        let r = [a.right.x, a.right.z, -a.right.dot(c)], u = [a.up.x, a.up.z, -a.up.dot(c)], f = [a.forward.x, a.forward.z, -a.forward.dot(c)]
        let rows = (0..<3).map { focal * r[$0] + cx * f[$0] } + (0..<3).map { -focal * u[$0] + cy * f[$0] } + f
        return Homography(rows).inverse
    }

    /// The same camera with the court's ends swapped: the court looks the same from both.
    public var fromOtherEnd: CourtCamera {
        var c = self
        c.position = Vec3(-position.x, position.y, CourtModel.length - position.z)
        c.yaw = atan2(-sin(yaw), -cos(yaw))
        return c
    }

    /// For another size of the same picture.
    public func scaled(to newWidth: Double) -> CourtCamera {
        var c = self
        let k = newWidth / width
        c.width *= k; c.height *= k; c.focal *= k
        return c
    }

    /// Across the long side of the picture, degrees.
    public var fieldOfViewDegrees: Double { Angle.degrees(2 * atan(max(width, height) / 2 / focal)) }

    /// Projects many points: the axes are worked out only once.
    struct Projector {
        let axes: Axes, position: Vec3, focal: Double, cx: Double, cy: Double, bend: Double
        init(_ c: CourtCamera) {
            axes = c.axes; position = c.position; focal = c.focal; cx = c.width / 2; cy = c.height / 2
            bend = c.bend / (max(cx, cy) * max(cx, cy))
        }
        func project(_ p: Vec3) -> Vec2? {
            let d = p - position, z = d.dot(axes.forward)
            guard z > 0.05 else { return nil }
            let x = focal * d.dot(axes.right) / z, y = -focal * d.dot(axes.up) / z
            // Far outside the picture the lens formula would run away.
            let k = 1 + (bend * (x * x + y * y)).clamped(to: -0.2...0.2)
            return Vec2(cx + x * k, cy + y * k)
        }
    }
}

extension CourtModel {
    /// The top of the net: 0.914 m in the middle, 1.07 m at the posts, which stand 0.914 m outside the court.
    public static func netHeight(atX x: Double) -> Double {
        0.914 + (1.07 - 0.914) * min(1, abs(x) / (doublesHalfWidth + 0.914))
    }
}
