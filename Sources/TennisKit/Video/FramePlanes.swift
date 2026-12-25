import Foundation
import CoreVideo
import ImageIO

/// A small, upright (display-oriented) version of a frame with the two channels the ball
/// detector needs: luminance and "ball-yellowness". Built from scratch from BGRA pixels.
public struct FramePlanes: Sendable {
    public let width: Int
    public let height: Int
    /// Display pixels per plane pixel.
    public let scale: Double
    public var luma: [UInt8]
    public var yellow: [UInt8]

    public init(width: Int, height: Int, scale: Double, luma: [UInt8], yellow: [UInt8]) {
        self.width = width
        self.height = height
        self.scale = scale
        self.luma = luma
        self.yellow = yellow
    }

    /// Optic-yellow score of an sRGB colour. Tennis balls are strongly yellow-green:
    /// high red and green, low blue, and green at least ~85 % of red (which rejects skin and clay).
    @inlinable public static func yellowness(r: Int, g: Int, b: Int) -> Int {
        guard g * 100 >= r * 85, max(r, g) > 90 else { return 0 }
        return max(0, min(r, g) - b)
    }

    /// Downsample a BGRA pixel buffer into display orientation (and ordinary colours, if it is HDR).
    public static func make(from pb: CVPixelBuffer, orientation: CGImagePropertyOrientation, targetWidth: Int, hdrColors: HDRColors? = nil) -> FramePlanes? {
        guard CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let rawW = CVPixelBufferGetWidth(pb), rawH = CVPixelBufferGetHeight(pb)
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        let map = OrientationMapper(orientation: orientation, rawWidth: Double(rawW), rawHeight: Double(rawH))
        let dispW = map.displayWidth, dispH = map.displayHeight
        let outW = max(16, min(targetWidth, Int(dispW)))
        let s = dispW / Double(outW)
        let outH = max(16, Int((dispH / s).rounded()))
        let k = max(1, min(3, Int(s.rounded())))          // samples per axis
        let step = s / Double(k)

        // Turned or not, the frame is a grid: where a sample lies in memory is the sum of a part that only
        // depends on its column and one that only depends on its row.
        func place(_ i: Int) -> Double { Double(i / k) * s + (Double(i % k) + 0.5) * step }
        func offset(_ x: Double, _ y: Double) -> Int {
            let (rx, ry) = map.rawPoint(displayX: x, displayY: y)
            return min(rawH - 1, max(0, Int(ry))) * bpr + min(rawW - 1, max(0, Int(rx))) * 4
        }
        let origin = offset(place(0), place(0))
        let columns = (0..<outW * k).map { offset(place($0), place(0)) - origin }
        let rows = (0..<outH * k).map { offset(place(0), place($0)) }

        var luma = [UInt8](repeating: 0, count: outW * outH)
        var yellow = [UInt8](repeating: 0, count: outW * outH)
        nonisolated(unsafe) let src = base.assumingMemoryBound(to: UInt8.self)
        let band = 32, n = k * k
        luma.withUnsafeMutableBufferPointer { lumaOut in
            yellow.withUnsafeMutableBufferPointer { yellowOut in
                nonisolated(unsafe) let lumaOut = lumaOut, yellowOut = yellowOut
                DispatchQueue.concurrentPerform(iterations: (outH + band - 1) / band) { part in
                    columns.withUnsafeBufferPointer { columns in
                        for oy in (part * band)..<min(outH, (part + 1) * band) {
                            var column = 0
                            for idx in (oy * outW)..<((oy + 1) * outW) {
                                var sr = 0, sg = 0, sb = 0
                                for ky in 0..<k {
                                    let line = src + rows[oy * k + ky]
                                    for kx in 0..<k {
                                        let p = line + columns[column + kx]
                                        sb += Int(p[0]); sg += Int(p[1]); sr += Int(p[2])
                                    }
                                }
                                column += k
                                var r = sr / n, g = sg / n, b = sb / n
                                if let hdrColors { (r, g, b) = hdrColors.convert(r: r, g: g, b: b) }
                                lumaOut[idx] = UInt8(min(255, (299 * r + 587 * g + 114 * b) / 1000))
                                yellowOut[idx] = UInt8(min(255, yellowness(r: r, g: g, b: b)))
                            }
                        }
                    }
                }
            }
        }
        return FramePlanes(width: outW, height: outH, scale: s, luma: luma, yellow: yellow)
    }
}
