import Foundation

/// Footwork: where the player is on court over time, how fast they move, how far they run.
///
/// With a court calibration the feet are mapped onto the court plane exactly (homography).
/// Without one, the distance to the camera is estimated from the player's apparent size and the
/// lens' field of view (pinhole model), which gives approximate ground positions.
public enum MovementAnalyzer {

    /// - Parameters:
    ///   - camera: where the camera stands at the court, if that is known.
    ///   - height: the player's, m.
    public static func analyze(kin: Kinematics, video: VideoInfo, settings: AnalysisSettings, camera: CourtCamera? = nil, height heightM: Double,
                               timeScale: Double) -> (summary: MovementSummary, groundPositions: [Vec2?]) {
        let n = kin.frameCount
        let fs = kin.sampleRate
        guard n > 3 else { return (.empty, []) }

        // Where the player stands in the image: below the hips, on the row of the lower foot. The other one may be in the
        // air (so are both in a jump), and to a camera at head height a raised foot looks metres further away.
        var low = [Double](repeating: .nan, count: n)
        for f in 0..<n where kin.heightPx[f].isFinite {
            if let y = Side.allCases.compactMap({ kin.series.point(.ankle($0), f)?.y }).max() { low[f] = y + BodyModel.ankleHeightRatio * kin.heightPx[f] }
        }
        let parts = zip([0] + kin.series.breaks, kin.series.breaks + [n]).map { $0..<$1 }.filter { !$0.isEmpty }
        let row = parts.flatMap { Signal.runningPercentile(Array(low[$0]), halfWindow: max(1, Int((0.2 * fs).rounded())), percentile: 80) }
        var feet = [Vec2?](repeating: nil, count: n)
        for f in 0..<n where row[f].isFinite {
            if let hips = kin.series.point(.root, f) { feet[f] = Vec2(hips.x, row[f]) }
        }

        var method = "perspective"
        var ground = [Vec2?](repeating: nil, count: n)
        if let camera {
            method = "court"
            for f in 0..<n { if let p = feet[f] { ground[f] = camera.ground(at: p) } }
        } else if let h = settings.court?.imageToCourt {
            method = "court"
            for f in 0..<n { if let p = feet[f] { ground[f] = h.apply(p) } }
        } else {
            let longSide = max(video.displayWidth, video.displayHeight)
            let focal = (longSide / 2) / tan(Angle.radians(settings.lensFieldOfViewDegrees) / 2)
            let cx = video.displayWidth / 2
            for f in 0..<n {
                guard let p = feet[f], kin.heightPx[f].isFinite, kin.heightPx[f] > 10 else { continue }
                let z = focal * heightM / kin.heightPx[f]      // distance from camera (m)
                let x = (p.x - cx) * z / focal                 // lateral offset (m)
                ground[f] = Vec2(x, z)
            }
        }

        // Smooth the ground track heavily (positions are noisy) and differentiate, but not across cuts in the video.
        func smooth(_ x: [Double], cutoff: Double) -> [Double] {
            parts.flatMap { Signal.lowPass(Signal.fillGaps(Array(x[$0]), maxGap: Int(0.5 * fs)), cutoff: cutoff, sampleRate: fs) }
        }
        func rate(_ x: [Double]) -> [Double] { parts.flatMap { Signal.derivative(Array(x[$0]), times: Array(kin.times[$0])) } }
        let gx = smooth(ground.map { $0?.x ?? .nan }, cutoff: 1.6), gz = smooth(ground.map { $0?.y ?? .nan }, cutoff: method == "court" ? 1.6 : 1.0)
        let vx = rate(gx), vz = rate(gz), cuts = Set(kin.series.breaks)
        var speed = [Double](repeating: .nan, count: n)
        for f in 0..<n where vx[f].isFinite && vz[f].isFinite { speed[f] = (vx[f] * vx[f] + vz[f] * vz[f]).squareRoot() }
        // Where the player comes into view or is lost, the smoothing has nothing to go by on one side. The distance
        // to the camera, which is only as good as the player's size in the picture, then runs away by metres.
        if method != "court" {
            let edge = Int((0.4 * fs).rounded())
            for run in Signal.finiteRuns(speed) {
                for f in run where f - run.lowerBound < edge || run.upperBound - 1 - f < edge { speed[f] = .nan }
            }
        }

        var distance = 0.0
        for f in 1..<n where !cuts.contains(f) && gx[f].isFinite && gx[f - 1].isFinite && gz[f].isFinite && gz[f - 1].isFinite {
            if speed[f].isFinite && speed[f] > 0.35 {
                distance += Vec2(gx[f], gz[f]).distance(to: Vec2(gx[f - 1], gz[f - 1]))
            }
        }
        let finite = speed.filter(\.isFinite)
        let maxSpeed = min(Stats.percentile(finite, 99) ?? 0, 9.5)
        let moving = finite.filter { $0 > 0.8 }
        let avgMoving = Stats.mean(moving) ?? 0

        // Positions for the heat map (court frame only).
        var courtPositions: [Vec2] = []
        if method == "court" {
            let step = max(1, Int(fs / 5))
            for f in stride(from: 0, to: n, by: step) where gx[f].isFinite && gz[f].isFinite {
                courtPositions.append(Vec2(gx[f], gz[f]))
            }
        }
        // Moments without a speed are left out: a zero would mean that the player stood still.
        let known = speed.indices.filter { speed[$0].isFinite }
        let series = Signal.downsample(times: known.map { kin.times[$0] * timeScale }, values: known.map { speed[$0] }, maxPoints: 600)
        let smoothed = (0..<n).map { f -> Vec2? in (gx[f].isFinite && gz[f].isFinite) ? Vec2(gx[f], gz[f]) : nil }
        return (MovementSummary(distanceMeters: distance, maxSpeed: maxSpeed, averageMovingSpeed: avgMoving,
                                method: method, splitStepRate: nil, courtPositions: courtPositions, speedSeries: series),
                smoothed)
    }
}
