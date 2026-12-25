import CoreMedia
import CoreVideo
import Foundation

/// Turns the colours of HDR video into ordinary ones (Rec. 709, what SDR video uses).
///
/// Phones film in HDR by default: iPhones in HLG, some others in PQ, both with the wide BT.2020 colours.
/// Read as they are, the ball is a third less yellow and skin turns yellowish, which misleads everything
/// that looks at colours. The formulas are those of ITU-R BT.2100; ordinary white is placed where
/// ITU-R BT.2408 puts it (75 % HLG, 203 nits), and brighter highlights are squeezed in above.
public struct HDRColors: Sendable {
    public enum Curve: Sendable { case hlg, pq }

    /// 8-bit code value → light, with ordinary white = 1.
    let light: [Float]
    /// √light (0 ... `range`) → 8-bit Rec. 709 code value.
    let code: [UInt8]
    static let range: Float = 4
    static let steps = 4096

    public init(_ curve: Curve) {
        light = (0...255).map { i in
            let e = Double(i) / 255
            switch curve {
            case .hlg:
                let a = 0.17883277, b = 0.28466892, c = 0.55991073
                func scene(_ e: Double) -> Double { e <= 0.5 ? e * e / 3 : (exp((e - c) / a) + b) / 12 }
                return Float(scene(e) / scene(0.75))
            case .pq:
                let m1 = 2610.0 / 16384, m2 = 2523.0 / 32, c1 = 3424.0 / 4096, c2 = 2413.0 / 128, c3 = 2392.0 / 128
                let p = pow(e, 1 / m2)
                return Float(10_000 * pow(max(0, p - c1) / (c2 - c3 * p), 1 / m1) / 203)
            }
        }
        // HLG carries the light of the scene, which cameras code with about its square root; PQ the light
        // of the screen, which has a gamma of 2.4.
        let power = curve == .hlg ? 1.0 : 2 / 2.4
        code = (0..<Self.steps).map { i in
            let y = pow(Double(i) / Double(Self.steps - 1) * Double(Self.range), power)
            let s = y <= 0.8 ? y : 0.8 + 0.2 * (1 - exp((0.8 - y) / 0.2))
            return UInt8((s * 255).rounded())
        }
    }

    /// The conversion a video needs, or nil for ordinary video.
    init?(format: CMFormatDescription) {
        guard let transfer = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String else { return nil }
        switch transfer as CFString {
        case kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG: self.init(.hlg)
        case kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ: self.init(.pq)
        default: return nil
        }
    }

    @inline(__always)
    private static func convert(_ r: Int, _ g: Int, _ b: Int, _ light: UnsafePointer<Float>, _ code: UnsafePointer<UInt8>) -> (UInt8, UInt8, UInt8) {
        let r = light[r], g = light[g], b = light[b]
        // BT.2020 → Rec. 709 primaries.
        let x = SIMD3<Float>(1.6605 * r - 0.5876 * g - 0.0728 * b,
                             -0.1246 * r + 1.1329 * g - 0.0083 * b,
                             -0.0182 * r - 0.1006 * g + 1.1187 * b)
        let root = x.clamped(lowerBound: .zero, upperBound: SIMD3(repeating: range * range)).squareRoot()
        let i = SIMD3<Int32>(root * (Float(steps - 1) / range), rounding: .toNearestOrEven)
        return (code[Int(i.x)], code[Int(i.y)], code[Int(i.z)])
    }

    /// One colour, 0–255 each.
    public func convert(r: Int, g: Int, b: Int) -> (r: Int, g: Int, b: Int) {
        let c = light.withUnsafeBufferPointer { l in code.withUnsafeBufferPointer { Self.convert(r, g, b, l.baseAddress!, $0.baseAddress!) } }
        return (Int(c.0), Int(c.1), Int(c.2))
    }

    /// A whole BGRA picture, in place, using all cores. The buffer must be ours to change.
    public func convert(_ pb: CVPixelBuffer) {
        guard CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_32BGRA else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), row = CVPixelBufferGetBytesPerRow(pb)
        nonisolated(unsafe) let pixels = base.assumingMemoryBound(to: UInt8.self)
        let band = 32
        DispatchQueue.concurrentPerform(iterations: (h + band - 1) / band) { k in
            light.withUnsafeBufferPointer { l in
                code.withUnsafeBufferPointer { c in
                    for y in (k * band)..<min(h, (k + 1) * band) {
                        var p = pixels + y * row
                        for _ in 0..<w {
                            let q = Self.convert(Int(p[2]), Int(p[1]), Int(p[0]), l.baseAddress!, c.baseAddress!)
                            p[0] = q.2; p[1] = q.1; p[2] = q.0
                            p += 4
                        }
                    }
                }
            }
        }
        for (key, value) in Self.ordinaryColors { CVBufferSetAttachment(pb, key, value, .shouldPropagate) }
    }

    /// The colour description of ordinary HD video.
    static let ordinaryColors: [(CFString, CFString)] = [
        (kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2),
        (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2),
        (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2),
    ]
}
