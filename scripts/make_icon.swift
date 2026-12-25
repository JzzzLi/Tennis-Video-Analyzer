// Draws the app icon from scratch with Core Graphics.
//   swift scripts/make_icon.swift <out-dir>
// writes <out-dir>/AppIcon.iconset/ (macOS sizes) and <out-dir>/AppIcon-ios-1024.png (full-bleed, for iPhone).
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

func draw(size: Int, fullBleed: Bool) -> CGImage {
    let s = CGFloat(size)
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, 
                        // The iPhone icon must not have transparency.
                        bitmapInfo: (fullBleed ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)!
    ctx.translateBy(x: 0, y: s); ctx.scaleBy(x: 1, y: -1)   // y down
    let inset = fullBleed ? 0 : s * 0.098
    let rect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = fullBleed ? 0 : rect.width * 0.225
    let shape = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Court-green gradient background.
    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    let colors = [CGColor(red: 0.13, green: 0.55, blue: 0.40, alpha: 1), CGColor(red: 0.05, green: 0.33, blue: 0.27, alpha: 1)] as CFArray
    let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.maxX, y: rect.maxY), options: [])

    // Court lines in perspective (baseline, singles sidelines, service line, centre line).
    let w = rect.width, x0 = rect.minX, y0 = rect.minY
    func p(_ u: CGFloat, _ v: CGFloat) -> CGPoint { CGPoint(x: x0 + u * w, y: y0 + v * w) }
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.85))
    ctx.setLineWidth(w * 0.018)
    ctx.setLineCap(.round)
    let lines: [(CGPoint, CGPoint)] = [
        (p(0.08, 0.90), p(0.92, 0.90)),   // baseline
        (p(0.08, 0.90), p(0.30, 0.42)),   // left sideline
        (p(0.92, 0.90), p(0.70, 0.42)),   // right sideline
        (p(0.22, 0.60), p(0.78, 0.60)),   // service line
        (p(0.50, 0.60), p(0.50, 0.42)),   // centre service line
    ]
    for (a, b) in lines { ctx.move(to: a); ctx.addLine(to: b) }
    ctx.strokePath()
    // Net.
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.95))
    ctx.setLineWidth(w * 0.026)
    ctx.move(to: p(0.26, 0.42)); ctx.addLine(to: p(0.74, 0.42)); ctx.strokePath()

    // Motion arc (swing path).
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.55))
    ctx.setLineWidth(w * 0.03)
    ctx.addArc(center: p(0.44, 0.58), radius: w * 0.30, startAngle: .pi * 0.92, endAngle: .pi * 1.55, clockwise: false)
    ctx.strokePath()

    // Ball with seam.
    let c = p(0.62, 0.30), r = w * 0.17
    ctx.setShadow(offset: CGSize(width: 0, height: w * 0.02), blur: w * 0.04, color: CGColor(gray: 0, alpha: 0.35))
    ctx.setFillColor(CGColor(red: 0.86, green: 0.95, blue: 0.22, alpha: 1))
    ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)); ctx.clip()
    ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.95))
    ctx.setLineWidth(r * 0.12)
    ctx.addArc(center: CGPoint(x: c.x - r * 1.25, y: c.y), radius: r * 0.95, startAngle: -.pi / 2.6, endAngle: .pi / 2.6, clockwise: false)
    ctx.strokePath()
    ctx.addArc(center: CGPoint(x: c.x + r * 1.25, y: c.y), radius: r * 0.95, startAngle: .pi - .pi / 2.6, endAngle: .pi + .pi / 2.6, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()
    ctx.restoreGState()
    return ctx.makeImage()!
}

func writePNG(_ img: CGImage, to url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
}

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build")
let iconset = out.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    writePNG(draw(size: base, fullBleed: false), to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    writePNG(draw(size: base * 2, fullBleed: false), to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
writePNG(draw(size: 1024, fullBleed: true), to: out.appendingPathComponent("AppIcon-ios-1024.png"))
print("Icons written to \(out.path)")
