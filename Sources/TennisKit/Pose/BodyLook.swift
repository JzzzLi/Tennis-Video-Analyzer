import Foundation
import CoreGraphics
import CoreImage
import Vision
import simd

/// What a close look at one picture says about how the player's trunk lies in space.
public struct BodyLook: Codable, Sendable, Equatable {
    /// The analysed frame.
    public var frame: Int
    /// How the line from the left to the right shoulder lies to the camera, degrees: 0 = the back squarely to it, ±180 = the chest;
    /// positive = the right side is nearer. Nil if the player wasn't recognized.
    public var shoulders: Double?
    /// The same for the hips.
    public var hips: Double?

    public init(frame: Int, shoulders: Double?, hips: Double?) {
        self.frame = frame
        self.shoulders = shoulders
        self.hips = hips
    }

    /// What a close look usually shows of a trunk that lies at `phi`. A back that is nearly square to the camera seems to be turned
    /// further from it than it is: by some 17 degrees at 20, by 9 at 50. A chest is seen as it is.
    static func seen(_ phi: Double) -> Double { abs(phi) < 90 ? phi + (phi < 0 ? -22 : 22) * (1 - abs(phi) / 90) : phi }
}

/// Takes close looks at the player: finds the body in space (Apple's Vision, on this device) in pictures cut out around them.
enum CloseLook {
    /// Whom to look at, and in which picture.
    struct Subject: Sendable {
        var frame: Int
        /// s of video time.
        var time: Double
        /// As it lies in that picture.
        var skeleton: Skeleton
        /// Body height, pixels.
        var height: Double
        /// Every body looks a little different to the model in a mirror. Half of the looks are taken that way, which evens it out.
        var isMirrored: Bool
    }

    /// The side of the cut-out, body heights, and how much of it lies above the middle of the trunk.
    private static let side = 1.4, above = 0.47
    /// A neck that is further from the player's, in body heights, is somebody else's.
    private static let farthest = 0.15

    /// Looks at the player in a few pictures that lie close together, in order of time.
    static func look(at subjects: [Subject], in url: URL) async throws -> [BodyLook] {
        guard let first = subjects.first, let last = subjects.last else { return [] }
        let reader = try await VideoFrameReader.open(url: url, range: max(0, first.time - 0.001)...(last.time + 0.1))
        let info = reader.info, early = 0.4 / max(1, info.frameRate)
        var cutOuts: [(subject: Subject, cut: CutOut)] = [], next = 0
        while next < subjects.count, let frame = autoreleasepool(invoking: { reader.nextFrame() }) {
            if frame.time < subjects[next].time - early { continue }
            let subject = subjects[next]
            next += 1
            // (A picture that is missing now must not be mixed up with the one after it.)
            guard frame.time < subject.time + 2 * early else { continue }
            autoreleasepool { if let cut = CutOut(frame.pixelBuffer, around: subject, info: info) { cutOuts.append((subject, cut)) } }
        }
        reader.cancel()
        let all = cutOuts
        var found = [BodyLook?](repeating: nil, count: all.count)
        found.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: all.count) { i in
                autoreleasepool { out[i] = look(at: all[i].subject, in: all[i].cut) }
            }
        }
        return found.compactMap { $0 }
    }

    private static func look(at subject: Subject, in cut: CutOut) -> BodyLook {
        for isAlone in [false, true] {
            // Usually the player is found right away. In front of a crowd it may be somebody else: then the player has to be all there is to see.
            guard let image = cut.drawn(mirrored: subject.isMirrored, only: isAlone ? subject : nil),
                  let body = recognize(image, mirrored: subject.isMirrored), let neck = subject.skeleton[.neck] else { continue }
            if cut.place(body.neck).distance(to: neck) < farthest * subject.height { return BodyLook(frame: subject.frame, shoulders: body.shoulders, hips: body.hips) }
        }
        return BodyLook(frame: subject.frame, shoulders: nil, hips: nil)
    }

    /// - Returns: the directions of shoulders and hips as in `BodyLook`, and the neck (0…1 from the upper left corner, as in the picture before mirroring).
    private static func recognize(_ image: CGImage, mirrored: Bool) -> (shoulders: Double, hips: Double, neck: Vec2)? {
        let request = VNDetectHumanBodyPose3DRequest()
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil, let body = request.results?.first else { return nil }
        typealias Name = VNHumanBodyPose3DObservation.JointName
        /// Where a joint is, seen from the camera: x to the right, y up, z towards it.
        func place(_ j: Name) -> simd_float4? { (try? body.recognizedPoint(j)).map { (body.cameraOriginMatrix * $0.position).columns.3 } }
        /// In a mirror left and right change places.
        func direction(_ left: Name, _ right: Name) -> Double? {
            guard let l = place(mirrored ? right : left), let r = place(mirrored ? left : right) else { return nil }
            return Angle.degrees(Double(atan2(r.z - l.z, (r.x - l.x) * (mirrored ? -1 : 1))))
        }
        guard let shoulders = direction(.leftShoulder, .rightShoulder), let hips = direction(.leftHip, .rightHip), shoulders.isFinite, hips.isFinite,
              let neck = try? body.pointInImage(.centerShoulder) else { return nil }
        return (shoulders, hips, Vec2(mirrored ? 1 - neck.x : neck.x, 1 - neck.y))
    }

    /// The part of a picture around the player.
    private struct CutOut {
        private let image: CGImage
        /// Where it was, in the coordinates of the joints, and how many pixels of the picture there are to one of them.
        private let origin: Vec2, scale: Double

        private static let painter = CIContext(options: [.cacheIntermediates: false])
        private static let colors = CGColorSpace(name: CGColorSpace.sRGB)!

        init?(_ buffer: CVPixelBuffer, around subject: Subject, info: VideoInfo) {
            guard let neck = subject.skeleton[.neck], let root = subject.skeleton[.root], subject.height > 1, info.displayWidth > 0 else { return nil }
            let whole = CIImage(cvPixelBuffer: buffer).oriented(info.orientation), all = whole.extent
            scale = all.width / info.displayWidth
            let middle = (neck + root) / 2, side = CloseLook.side * subject.height
            let square = CGRect(x: (middle.x - side / 2) * scale, y: (middle.y - side * CloseLook.above) * scale, width: side * scale, height: side * scale)
                .integral.intersection(CGRect(origin: .zero, size: all.size))
            guard square.width > 32, square.height > 32,
                  let cut = Self.painter.createCGImage(whole, from: CGRect(x: all.minX + square.minX, y: all.maxY - square.maxY, width: square.width, height: square.height),
                                                       format: .RGBA8, colorSpace: Self.colors) else { return nil }
            image = cut
            origin = Vec2(square.minX / scale, square.minY / scale)
        }

        /// A point of the cut-out (0…1 from its upper left corner) in the coordinates of the joints.
        func place(_ p: Vec2) -> Vec2 { origin + Vec2(p.x * Double(image.width), p.y * Double(image.height)) / scale }

        /// The cut-out as it is, or in a mirror; with everything around the player painted over if asked.
        func drawn(mirrored: Bool, only subject: Subject?) -> CGImage? {
            let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: Self.colors,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            if mirrored { context.translateBy(x: all.width, y: 0); context.scaleBy(x: -1, y: 1) }
            if let subject {
                context.setFillColor(gray: 0.5, alpha: 1)
                context.fill(all)
                for part in outline(of: subject) {
                    context.saveGState()
                    context.addPath(part)
                    context.clip()
                    context.draw(image, in: all)
                    context.restoreGState()
                }
            } else { context.draw(image, in: all) }
            return context.makeImage()
        }

        /// The player's outline, roughly and with room to spare, from the joints.
        private func outline(of subject: Subject) -> [CGPath] {
            let h = 1.3 * subject.height * scale, body = subject.skeleton
            func at(_ j: Joint) -> CGPoint? { body[j].map { CGPoint(x: ($0.x - origin.x) * scale, y: Double(image.height) - ($0.y - origin.y) * scale) } }
            var parts: [CGPath] = []
            func limb(_ a: Joint, _ b: Joint, _ width: Double) {
                guard let p = at(a), let q = at(b) else { return }
                let line = CGMutablePath()
                line.addLines(between: [p, q])
                parts.append(line.copy(strokingWithWidth: width * h, lineCap: .round, lineJoin: .round, miterLimit: 1))
            }
            func spot(_ p: CGPoint) { parts.append(CGPath(ellipseIn: CGRect(x: p.x - 0.1 * h, y: p.y - 0.1 * h, width: 0.2 * h, height: 0.2 * h), transform: nil)) }
            for s in Side.allCases {
                limb(.shoulder(s), .elbow(s), 0.17); limb(.elbow(s), .wrist(s), 0.15)
                limb(.hip(s), .knee(s), 0.2); limb(.knee(s), .ankle(s), 0.17)
                for end in [Joint.wrist(s), .ankle(s)] { at(end).map(spot) }
            }
            limb(.neck, .root, 0.36)
            if let neck = at(.neck), let root = at(.root) {
                let top = CGPoint(x: neck.x + 0.4 * (neck.x - root.x), y: neck.y + 0.4 * (neck.y - root.y))
                spot(top)
                spot(at(.nose) ?? top)
            }
            return parts
        }
    }
}
