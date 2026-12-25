import CoreVideo
import Foundation
import ImageIO
import Testing
@testable import TennisKit

/// The fast frame reduction has to give exactly what the plain formula gives, whichever way the phone was held.
@Suite struct FramePlanesTests {
    static let orientations: [CGImagePropertyOrientation] = [.up, .down, .left, .right]
    static let sizes = [(1280, 720), (641, 363), (3000, 1700)]

    @Test(arguments: orientations, [0, 1, 2])
    func sameAsPlainFormula(orientation: CGImagePropertyOrientation, size: Int) throws {
        let (w, h) = Self.sizes[size]
        let picture = try Self.noise(width: w, height: h, seed: UInt64(size + 1))
        for colors in [nil, HDRColors(.hlg)] {
            let fast = try #require(FramePlanes.make(from: picture, orientation: orientation, targetWidth: 960, hdrColors: colors))
            let plain = Self.plain(picture, orientation: orientation, targetWidth: 960, hdrColors: colors)
            #expect(fast.width == plain.width && fast.height == plain.height && fast.scale == plain.scale)
            #expect(fast.luma == plain.luma)
            #expect(fast.yellow == plain.yellow)
        }
    }

    /// One sample after the other, as directly as it can be written down.
    static func plain(_ pb: CVPixelBuffer, orientation: CGImagePropertyOrientation, targetWidth: Int, hdrColors: HDRColors?) -> FramePlanes {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let rawW = CVPixelBufferGetWidth(pb), rawH = CVPixelBufferGetHeight(pb), row = CVPixelBufferGetBytesPerRow(pb)
        let src = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
        let map = OrientationMapper(orientation: orientation, rawWidth: Double(rawW), rawHeight: Double(rawH))
        let outW = max(16, min(targetWidth, Int(map.displayWidth)))
        let s = map.displayWidth / Double(outW)
        let outH = max(16, Int((map.displayHeight / s).rounded()))
        let k = max(1, min(3, Int(s.rounded()))), step = s / Double(k)
        var luma: [UInt8] = [], yellow: [UInt8] = []
        for oy in 0..<outH {
            for ox in 0..<outW {
                var sum = (r: 0, g: 0, b: 0)
                for ky in 0..<k {
                    for kx in 0..<k {
                        let (x, y) = map.rawPoint(displayX: Double(ox) * s + (Double(kx) + 0.5) * step, displayY: Double(oy) * s + (Double(ky) + 0.5) * step)
                        let p = src + min(rawH - 1, max(0, Int(y))) * row + min(rawW - 1, max(0, Int(x))) * 4
                        sum = (sum.r + Int(p[2]), sum.g + Int(p[1]), sum.b + Int(p[0]))
                    }
                }
                var c = (r: sum.r / (k * k), g: sum.g / (k * k), b: sum.b / (k * k))
                if let hdrColors { c = hdrColors.convert(r: c.r, g: c.g, b: c.b) }
                luma.append(UInt8(min(255, (299 * c.r + 587 * c.g + 114 * c.b) / 1000)))
                yellow.append(UInt8(min(255, FramePlanes.yellowness(r: c.r, g: c.g, b: c.b))))
            }
        }
        return FramePlanes(width: outW, height: outH, scale: s, luma: luma, yellow: yellow)
    }

    /// A picture of random colours.
    static func noise(width: Int, height: Int, seed: UInt64) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &made)
        let pb = try #require(made)
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        let row = CVPixelBufferGetBytesPerRow(pb), base = CVPixelBufferGetBaseAddress(pb)!
        var x = seed
        for y in 0..<height {
            let line = (base + y * row).assumingMemoryBound(to: UInt32.self)
            for i in 0..<width {
                x ^= x << 13; x ^= x >> 7; x ^= x << 17
                line[i] = UInt32(truncatingIfNeeded: x)
            }
        }
        return pb
    }
}
