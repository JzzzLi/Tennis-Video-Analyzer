import Foundation
import Testing
@testable import TennisKit

/// Runs Apple's real pose detector (through the zooming provider) on a rendered demo video and compares
/// it with the known joint positions. The figures are cartoons, so this checks the plumbing (regions,
/// coordinates, following, speed) rather than the detector's accuracy on people. Only runs when asked:
///   TENNIS_DEMO_VIDEO=<demo-back.mov> TENNIS_VIEW=back ./scripts/test.sh --filter visionOnDemo
@Test(.enabled(if: ProcessInfo.processInfo.environment["TENNIS_DEMO_VIDEO"] != nil))
func visionOnDemo() async throws {
    let env = ProcessInfo.processInfo.environment
    let view = CameraView(rawValue: env["TENNIS_VIEW"] ?? "back") ?? .back
    let reader = try await VideoFrameReader.open(url: URL(fileURLWithPath: env["TENNIS_DEMO_VIDEO"]!))
    let truth = SyntheticPoseProvider(player: SyntheticPlayer(scenario: .demoRally(view: view)))
    let zoom = VisionPoseProvider()
    var frames = 0, seconds = 0.0
    var error: [String: [Double]] = [:], seen: [String: Int] = [:]
    while let frame = reader.nextFrame(), frames < 360 {
        frames += 1
        let expected = try truth.poses(for: frame, displaySize: reader.info.displaySize, orientation: reader.info.orientation)
        let start = Date()
        let got = try zoom.poses(for: frame, displaySize: reader.info.displaySize, orientation: reader.info.orientation)
        seconds += Date().timeIntervalSince(start)
        for (i, e) in expected.enumerated() {
            guard let box = e.boundingBox, let root = e.rootPoint else { continue }
            let name = i == 0 ? "player" : "opponent"
            let h = Double(box.height)
            // Same place and same size (the small opponent often stands right behind the player).
            let similar = got.filter { ($0.boundingBox.map { Double($0.height) / h } ?? 0) > 0.6 && ($0.boundingBox.map { Double($0.height) / h } ?? 9) < 1.6 }
            guard let g = similar.min(by: { ($0.rootPoint?.distance(to: root) ?? .infinity) < ($1.rootPoint?.distance(to: root) ?? .infinity) }),
                  let gr = g.rootPoint, gr.distance(to: root) < 0.5 * h else { continue }
            seen[name, default: 0] += 1
            for j in [Joint.root, .neck, .leftAnkle, .rightAnkle] {
                if let a = e[j], let b = g[j] ?? g[j.mirrored] { error[name, default: []].append(min(a.distance(to: b), g[j.mirrored].map { a.distance(to: $0) } ?? .infinity) / h) }
            }
        }
    }
    print("\(view.rawValue): \(frames) frames, \(String(format: "%.1f", 1000 * seconds / Double(frames))) ms per frame")
    for (name, n) in seen.sorted(by: { $0.key < $1.key }) {
        print("  \(name): found in \(100 * n / frames)% of frames, median joint error \(String(format: "%.1f", 100 * (Stats.median(error[name] ?? []) ?? .nan)))% of body height")
    }
}
