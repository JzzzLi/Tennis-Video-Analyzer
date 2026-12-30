import Foundation

/// What takes the video once more when it is known where the strokes are.
extension AnalysisPipeline {
    /// How long before and after a hit close looks are taken, and how far apart, s.
    private static let lookFrom = -1.0, lookUntil = 0.05, lookEvery = 1.0 / 13

    /// Stage 2 with everything there is to know: listens to the hits if nobody has yet, takes close looks at the player's body before
    /// every hit where they are missing, and evaluates it all. Nothing is looked at twice: it is kept in the scan.
    ///
    /// Without the video (moved, deleted) it makes do with what the scan has.
    /// - Parameter drawn: who knows where a drawn player is: there is no body to look at in the video.
    /// - Returns: the scan with what is new, and the report.
    public static func complete(_ scan: ScanResult, url: URL, settings: AnalysisSettings, drawn: PoseProvider? = nil,
                                progress: ProgressHandler? = nil) async throws -> (scan: ScanResult, report: AnalysisReport) {
        var scan = scan
        if scan.sounds == nil, FileManager.default.isReadableFile(atPath: url.path) { scan.sounds = await HitSound.peaks(in: url) ?? [] }
        let report = try analyze(scan: scan, settings: settings)
        guard drawn != nil || FileManager.default.isReadableFile(atPath: url.path) else { return (scan, report) }
        let jobs = subjects(report, seen: Set((scan.looks ?? []).map(\.frame)))
        guard !jobs.isEmpty else { return (scan, report) }
        var looks = scan.looks ?? []
        for (i, job) in jobs.enumerated() {
            if Task.isCancelled { throw TennisKitError.cancelled }
            progress?(AnalysisProgress(stage: "Measuring how your body turns", fraction: Double(i) / Double(jobs.count)))
            // A video that can't be read here has to do without.
            guard let new = drawn == nil ? try? await CloseLook.look(at: job, in: url) : drawn?.looks(at: job.map { ($0.frame, $0.time) }) else { break }
            looks += new
        }
        scan.looks = looks.sorted { $0.frame < $1.frame }
        return (scan, try analyze(scan: scan, settings: settings))
    }

    /// The pictures worth a close look, stroke by stroke: from before the player turns away to the hit.
    /// - Parameter seen: frames that have been looked at before.
    static func subjects(_ report: AnalysisReport, seen: Set<Int>) -> [[CloseLook.Subject]] {
        let times = report.timeline.map(\.t), factor = max(0.01, report.settings.slowMotionFactor)
        var taken = seen
        func frame(at time: Double) -> Int? {
            guard let after = times.firstIndex(where: { $0 >= time }) else { return times.indices.last }
            return after > 0 && time - times[after - 1] < times[after] - time ? after - 1 : after
        }
        return report.strokes.filter { !$0.type.isOverhead }.compactMap { stroke in
            var frames: [Int] = []
            let before = taken
            for k in 0...Int((lookUntil - lookFrom) / lookEvery) {
                let time = stroke.contactTime + (lookFrom + Double(k) * lookEvery) * factor
                guard time >= (times.first ?? 0) - 0.01, let f = frame(at: time), frames.last != f else { continue }
                // One from an earlier evaluation, with the hit a little earlier or later, will do as well.
                let near = 0.55 * lookEvery * factor
                let isSeen = [-2, -1, 0, 1, 2].contains { before.contains(f + $0) && times.indices.contains(f + $0) && abs(times[f + $0] - times[f]) <= near }
                if !isSeen { frames.append(f); taken.insert(f) }
            }
            // Body height: the trunk doesn't get shorter when leaning, only when leaning towards the camera or away from it.
            let trunks = frames.compactMap { f in report.timeline[f].skeleton.flatMap { s in s[.neck].flatMap { a in s[.root].map { a.distance(to: $0) } } } }
            guard let trunk = Stats.percentile(trunks, 70), trunk > 1 else { return nil }
            return frames.enumerated().compactMap { i, f in
                report.timeline[f].skeleton.map { CloseLook.Subject(frame: f, time: times[f], skeleton: $0, height: trunk / BodyModel.torsoRatio, isMirrored: i % 2 == 1) }
            }
        }.filter { !$0.isEmpty }
    }
}
