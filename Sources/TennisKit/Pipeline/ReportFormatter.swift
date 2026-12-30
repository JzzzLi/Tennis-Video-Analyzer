import Foundation

/// Plain-text and CSV renderings of a report (CLI output and exports).
public enum ReportFormatter {

    public static func text(_ r: AnalysisReport) -> String {
        var s = ""
        func line(_ x: String = "") { s += x + "\n" }
        let kmh = 3.6
        /// "≈" where at least one of the speeds is only roughly known.
        func about(_ strokes: [StrokeResult]) -> String { strokes.contains { $0.ballSpeed != nil && $0.ballSpeedIsRough != false } ? "≈ " : "" }
        line("TENNIS ANALYSIS — \(r.video.fileName)")
        line(String(repeating: "=", count: 60))
        line(String(format: "Video: %.1f s, %.0f fps analyzed, %.0f×%.0f", r.video.duration, r.analyzedFrameRate,
                    r.video.displayWidth, r.video.displayHeight))
        line("Camera: \(r.cameraView.displayName)\(r.settings.cameraView == .auto ? String(format: " (auto, %.0f%% confident)", r.cameraViewConfidence * 100) : "")")
        line("Player: \(r.handedness == .right ? "right" : "left")-handed\(r.handednessDetected ? " (auto)" : ""), height \(Int(r.heightMeters * 100)) cm\(r.heightAssumed ? " (assumed)" : "")")
        line(String(format: "Player visible in %.0f%% of frames", r.playerCoverage * 100))
        line()
        let sm = r.summary
        line(String(format: "OVERALL SCORE: %.0f/100 (%@) — %d strokes", sm.overallScore, QualityScorer.grade(sm.overallScore), sm.strokeCount))
        let review = r.scoreSummary
        if let technique = review.technique {
            line("Measured technique \(Int(technique.rounded()))/100. Ratings limited by evidence on \(review.evidenceCount) strokes and likely misses on \(review.missCount).")
        }
        for c in sm.categoryScores { line(String(format: "  %-20@ %3.0f", c.category.displayName as NSString, c.score)) }
        line()
        if !sm.byType.isEmpty {
            line("BY STROKE TYPE")
            for t in sm.byType {
                var x = String(format: "  %-16@ ×%-3d score %3.0f", t.type.displayName as NSString, t.count, t.averageScore)
                if t.maxHandSpeed > 0 { x += String(format: "   hand speed avg %.1f m/s (max %.1f)", t.averageHandSpeed, t.maxHandSpeed) }
                if let b = t.averageBallSpeed { x += "   ball \(about(r.strokes.filter { $0.type == t.type }))" + String(format: "%.0f km/h", b * kmh) }
                if let c = t.consistency { x += String(format: "   consistency %.0f", c) }
                line(x)
            }
            line()
        }
        if let sv = ServeSummary(r.strokes) {
            line("SERVES")
            var x = String(format: "  %d serve%@, average score %.0f, best #%d (%.0f)", sv.serves.count, (sv.serves.count == 1 ? "" : "s") as NSString, sv.averageScore, sv.best.id, sv.best.score)
            if let v = sv.averageSpeed, let top = sv.topSpeed { x += "   ball \(about(sv.serves))" + String(format: "%.0f km/h on average, %.0f at most", v * kmh, top * kmh) }
            if sv.landingsKnown > 0 { x += "   in: \(sv.landingsIn) of \(sv.landingsKnown)" }
            line(x)
            let beats = sv.serves.compactMap { ServeSummary.rhythm(of: $0, slowMotion: r.settings.slowMotionFactor) }
            if let load = Stats.mean(beats.map(\.load)) {
                var b = "  Seconds before the hit: "
                if let up = Stats.mean(beats.compactMap(\.release)) { b += String(format: "ball let go %.2f, ", up) }
                b += String(format: "deepest knee bend %.2f", load)
                if let drop = Stats.mean(beats.compactMap(\.drop)) { b += String(format: ", racket drop %.2f", drop) }
                line(b)
            }
            for d in sv.spreads {
                let spread = d.key.formatSpread(d.deviation, height: r.heightMeters, speed: .kmh)
                line(String(format: "  %-30@ %10@  ± %-9@ %@", d.key.displayName as NSString, d.key.format(d.average, height: r.heightMeters, speed: .kmh) as NSString,
                            spread as NSString, ServeSummary.word(for: d.steadiness).lowercased() as NSString))
            }
            line()
        }
        let mv = r.movement
        line("MOVEMENT (\(mv.method == "court" ? "court-calibrated" : "estimated from perspective"))")
        line(String(format: "  distance %.1f m, top speed %.1f m/s (%.0f km/h), avg moving speed %.1f m/s",
                    mv.distanceMeters, mv.maxSpeed, mv.maxSpeed * kmh, mv.averageMovingSpeed))
        if let sp = mv.splitStepRate { line(String(format: "  split step before %.0f%% of strokes", sp * 100)) }
        line()
        if !sm.topTips.isEmpty {
            line("TOP PRIORITIES")
            for (i, t) in sm.topTips.enumerated() { line("  \(i + 1). \(t)") }
            line()
        }
        if !sm.strengths.isEmpty {
            line("STRENGTHS")
            for t in sm.strengths { line("  • \(t)") }
            line()
        }
        line("STROKES")
        for st in r.strokes {
            var head = String(format: "#%-3d %6.2fs  ", st.id, st.contactTime) + padded(st.type.displayName, 16) + String(format: " score %3.0f", st.score)
            head += st.peakHandSpeed > 0 ? String(format: "  hand %.1f m/s", st.peakHandSpeed) : "  hand not measurable"
            if let share = st.measuredShare, share < 0.6 { head += String(format: "  (only %.0f%% of the checks measurable)", share * 100) }
            if let b = st.ballSpeedText(.kmh) { head += "  ball \(b)" }
            line(head)
            let detail = r.scoreBreakdown(for: st)
            if let technique = detail.technique {
                line("        Measured technique \(Int(technique.rounded()))/100")
                for phase in detail.phases {
                    let score = phase.score.map { String(Int($0.rounded())) } ?? "unmeasured"
                    line("        \(phase.category.displayName(for: st.type)) \(score)  (−\(phase.pointsLost) points)")
                }
                if let good = detail.strength { line("        On target · \(good.name) \(good.text(height: r.heightMeters))") }
                if let focus = detail.priority { line("        Work on · \(focus.name) \(focus.text(height: r.heightMeters))") }
            }
            if let note = st.scoreNote { line("        " + note) }
            if let way = flight(st) { line("        " + way) }
            for m in st.metrics {
                let value = m.text(height: r.heightMeters)
                var row = "        " + padded(m.name, 34) + String(repeating: " ", count: max(1, 11 - value.count)) + value
                if let sc = m.score { row += String(format: "   %3.0f", sc) } else { row += "     –" }
                if let ideal = m.idealText(height: r.heightMeters) { row += "   ideal \(ideal)" }
                if m.reliability < 0.5 { row += "   (low confidence from this angle)" }
                line(row)
            }
            for g in UnmeasuredGroup.all(st.unmeasured ?? []) { line("        not measured: \(g.names) (\(g.reason))") }
            for t in st.tips { line("        → \(t)") }
        }
        if !r.warnings.isEmpty {
            line()
            line("NOTES")
            for w in r.warnings { line("  ! \(w)") }
        }
        return s
    }

    /// Filled up with spaces, but never cut off.
    private static func padded(_ s: String, _ width: Int) -> String { s + String(repeating: " ", count: max(0, width - s.count)) }

    /// "The ball: hit 1.51 m high, 0.31 m over the net, landed in, 6.5 m before the baseline, after 0.72 s"
    static func flight(_ st: StrokeResult) -> String? {
        guard let shot = st.shot else { return nil }
        var parts = [String(format: "hit %.2f m high", shot.contactHeight)]
        switch shot.clearsNet {
        case true?: if let c = shot.netClearance { parts.append(String(format: "%.2f m over the net", max(0, c))) }
        case false?: parts.append("too low for the net")
        case nil: parts.append("too close to the net's edge to tell")
        }
        if let p = shot.landing, p.y > CourtModel.netY, shot.clearsNet != false {
            var spot = st.landedIn.map { $0 ? "landed in" : "landed out" } ?? (shot.isLandingRough || shot.clearsNet == nil ? "not sure if in" : "landed on or near a line")
            let left = CourtModel.length - p.y
            if st.type != .serve { spot += String(format: left >= 0 ? ", %.1f m before the baseline" : ", %.1f m behind the baseline", abs(left)) }
            if !shot.bounceSeen { spot += " (calculated)" }
            parts.append(spot)
        }
        if let t = shot.flightTime { parts.append(String(format: "after %.2f s", t)) }
        return "The ball: " + parts.joined(separator: ", ")
    }

    /// One row per stroke, one column per metric; then the ball's flight. Places are in metres on the court: across from its
    /// middle (plus = right, looking to the net), along from the player's baseline (the net is at 11.89, the far baseline at 23.77).
    public static func csv(_ r: AnalysisReport) -> String {
        let keys = MetricKey.allCases
        var rows = [(["id", "type", "contact_time_s", "score", "peak_hand_speed_mps", "ball_speed_mps"] + keys.map(\.rawValue)
                     + ["ball_speed_is_rough", "ball_hit_height_m", "over_net_m", "landing_across_m", "landing_along_m", "landed_in", "bounce_seen", "flight_time_s", "technique_score", "rating_limit", "visible_share"]).joined(separator: ",")]
        for s in r.strokes {
            var cols = [String(s.id), s.type.rawValue, String(format: "%.3f", s.contactTime), String(format: "%.1f", s.score),
                        s.peakHandSpeed > 0 ? String(format: "%.2f", s.peakHandSpeed) : "", s.ballSpeed.map { String(format: "%.2f", $0) } ?? ""]
            for k in keys { cols.append(s.metric(k).map { String(format: "%.4f", $0.value) } ?? "") }
            func m(_ v: Double?) -> String { v.map { String(format: "%.2f", $0) } ?? "" }
            cols += [s.ballSpeed == nil ? "" : String(s.ballSpeedIsRough ?? true), m(s.shot?.contactHeight), m(s.shot?.netClearance), m(s.shot?.landing?.x), m(s.shot?.landing?.y),
                     s.landedIn.map(String.init) ?? "", s.shot.map { String($0.bounceSeen) } ?? "", m(s.shot?.flightTime)]
            let detail = r.scoreBreakdown(for: s)
            cols += [m(detail.technique), detail.limit?.cause.rawValue ?? "", m(s.measuredShare)]
            rows.append(cols.joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }

    public static func jsonData(_ r: AnalysisReport, pretty: Bool = true) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : []
        e.dateEncodingStrategy = .iso8601
        e.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return try e.encode(r)
    }

    public static func decodeReport(_ data: Data) throws -> AnalysisReport {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        d.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        var report = try d.decode(AnalysisReport.self, from: data)
        // Reports since v10 use the same stroke rubric. Fill in missing
        // display targets without changing any saved measurements or scores.
        if (10...AnalysisReport.currentVersion).contains(report.version) {
            for i in report.strokes.indices {
                let type = report.strokes[i].type
                for j in report.strokes[i].metrics.indices {
                    let m = report.strokes[i].metrics[j]
                    if m.score != nil, let rule = QualityScorer.rubric(m.key, for: type) {
                        QualityScorer.setTarget(&report.strokes[i].metrics[j], rubric: rule)
                    }
                }
            }
        }
        return report
    }
}
