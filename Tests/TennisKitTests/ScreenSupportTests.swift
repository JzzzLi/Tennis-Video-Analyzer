import CoreGraphics
import Foundation
import Testing
@testable import TennisKit

/// What the screens show beyond the plain numbers: close-ups, cues, averages, and the frame that belongs to a picture.
@Suite("For the screens") struct ScreenSupportTests {

    // MARK: Numbers

    @Test func minusSigns() {
        #expect(LengthUnit.whole(-0.4) == "0")
        #expect(LengthUnit.whole(-15.6) == "−16")
        #expect(LengthUnit.whole(15.4) == "15")
        #expect(!LengthUnit.whole(-3).contains("-"))
    }

    /// What is shown as "at most 8 cm" is met by 8 cm and missed by 9 cm, whatever lies behind the rounding.
    @Test func targetsAreMetAsShown() {
        func head(_ cm: Double) -> Metric { Metric(key: .headStability, value: cm / 180, score: 98, idealHigh: 8.1 / 180) }
        #expect(head(9.0).text(height: 1.8) == "9 cm" && head(9.0).idealText(height: 1.8) == "≤ 8 cm")
        #expect(head(7).isOnTarget(height: 1.8) == true && head(8.4).isOnTarget(height: 1.8) == true)
        #expect(head(8.6).isOnTarget(height: 1.8) == false)
        func knee(_ degrees: Double) -> Metric { Metric(key: .kneeFlexion, value: degrees, score: 98, idealLow: 95, idealHigh: 135) }
        #expect(knee(136).isOnTarget(height: 1.8) == false && knee(94.8).isOnTarget(height: 1.8) == true)
        #expect(Metric(key: .splitStep, value: 1, score: 100, idealLow: 1).isOnTarget(height: 1.8) == true)
        #expect(Metric(key: .jump, value: 0.1).isOnTarget(height: 1.8) == nil)
    }

    /// Values no player can reach are wrong measurements: they are neither shown nor scored.
    @Test func impossibleValues() {
        let fine: [MetricKey: Double] = [.kneeFlexion: 112, .legDrive: 0.22, .intoCourt: 0.3]
        var wrong = fine
        wrong[.legDrive] = 0.6; wrong[.intoCourt] = 1.4
        let a = QualityScorer.assess(type: .serve, values: fine, view: .side), b = QualityScorer.assess(type: .serve, values: wrong, view: .side)
        #expect(a.metrics.contains { $0.key == .legDrive } && a.metrics.contains { $0.key == .intoCourt })
        #expect(!b.metrics.contains { $0.key == .legDrive || $0.key == .intoCourt })
        #expect(b.metrics.contains { $0.key == .kneeFlexion })
        #expect(b.measuredShare < a.measuredShare)
        #expect(!QualityScorer.isPlausible(.nan, .kneeFlexion, type: .serve))
        // The limits must leave room for everything that is a target.
        for (key, range) in QualityScorer.limits {
            guard let r = QualityScorer.rubric(key, for: .serve) else { continue }
            if r.ideal.lowerBound.isFinite { #expect(range.contains(r.ideal.lowerBound), "\(key.rawValue)") }
        }
    }

    // MARK: Rhythm and repeatability

    @Test func averageRhythm() throws {
        typealias R = ServeSummary.Rhythm
        #expect(ServeSummary.averageRhythm([]) == nil)
        #expect(ServeSummary.averageRhythm([R(release: 1, ballPeak: 0.4, load: 0.4, drop: 0.2)]) == nil)
        let two = try #require(ServeSummary.averageRhythm([R(release: 1.0, ballPeak: nil, load: 0.40, drop: 0.2), R(release: 0.8, ballPeak: 0.3, load: 0.36, drop: 0.1)]))
        let release = try #require(two.release), drop = try #require(two.drop)
        #expect(abs(release - 0.9) < 1e-9 && abs(two.load - 0.38) < 1e-9 && abs(drop - 0.15) < 1e-9)
        #expect(two.ballPeak == 0.3)
        // Seen in only one of three: no average that the other two would contradict.
        let three = try #require(ServeSummary.averageRhythm([R(release: nil, ballPeak: nil, load: 0.4, drop: nil), R(release: nil, ballPeak: nil, load: 0.4, drop: nil),
                                                             R(release: 1.3, ballPeak: 0.6, load: 0.4, drop: nil)]))
        #expect(three.release == nil && three.ballPeak == nil && three.drop == nil)
    }

    /// Every dot of the repeatability drawing stays on its line.
    @Test func spreadsReachTheirValues() throws {
        let summary = try #require(ServeSummary(try SyntheticAnalysisTests.analyze(.servePractice(view: .side)).1.strokes))
        #expect(!summary.spreads.isEmpty)
        for s in summary.spreads {
            #expect(s.values.allSatisfy { abs($0.value - s.average) <= s.reach }, "\(s.key.rawValue)")
            #expect((0...100).contains(s.steadiness))
        }
    }

    // MARK: Key moments

    @Test("Every key moment has a cue and a picture", arguments: [CameraView.back, .sideBack, .side])
    func momentsAreExplained(view: CameraView) throws {
        for scenario in [SyntheticScenario.demoRally(view: view), .servePractice(view: view)] {
            let report = try SyntheticAnalysisTests.analyze(scenario).1
            let picture = CGRect(origin: .zero, size: report.video.displaySize).insetBy(dx: -0.5, dy: -0.5)
            for s in report.strokes {
                #expect(s.keyMoments.contains { $0.kind == .contact })
                for m in s.keyMoments {
                    #expect(!Coaching.cue(for: m.kind, type: s.type).isEmpty, "\(m.kind.rawValue) of a \(s.type.rawValue)")
                    let part = try #require(report.closeUp(of: s, at: m.time, aspect: 0.75), "\(m.kind.rawValue) at \(m.time)")
                    #expect(picture.contains(part) && abs(part.width / part.height - 0.75) < 0.01)
                    // The player is in it.
                    let body = try #require(report.nearestSkeleton(to: m.time, within: 0.2)?.rootPoint)
                    #expect(part.contains(CGPoint(x: body.x, y: body.y)))
                }
            }
        }
    }

    /// Next to each other, both players are drawn at the same size, however far away the camera was.
    @Test func comparisonAtTheSameSize() throws {
        let near = try SyntheticAnalysisTests.analyze(.demoRally(view: .side)).1, far = try SyntheticAnalysisTests.analyze(.demoRally(view: .back)).1
        let a = try #require(near.strokes.first { $0.type == .forehand }), b = try #require(far.strokes.first { $0.type == .forehand })
        var compared = 0
        for aspect in [0.6, 0.8, 1.0, 1.2] {
            let parts = AnalysisReport.closeUps((near, a), (far, b), aspect: aspect)
            let first = try #require(near.playerHeight(around: a)) / Double(parts.a.height), second = try #require(far.playerHeight(around: b)) / Double(parts.b.height)
            // Only where one of them already shows all of its video may they differ.
            let size = near.video.displaySize, other = far.video.displaySize
            let full = parts.a.width > size.width - 1 || parts.a.height > size.height - 1 || parts.b.width > other.width - 1 || parts.b.height > other.height - 1
            #expect(abs(first / second - 1) < (full ? 0.35 : 0.02), "\(first) and \(second) at \(aspect)")
            if !full { compared += 1 }
            for (part, report) in [(parts.a, near), (parts.b, far)] {
                #expect(CGRect(origin: .zero, size: report.video.displaySize).insetBy(dx: -0.5, dy: -0.5).contains(part))
                #expect(abs(part.width / part.height - aspect) < 0.01)
            }
        }
        #expect(compared >= 2)
    }

    // MARK: Drawing on the right picture

    /// The body drawn over a picture has to be the one measured in that picture, not in the next one.
    @Test func frameOfThePictureOnScreen() throws {
        let report = try SyntheticAnalysisTests.analyze(.demoRally(view: .side)).1
        let length = 1 / report.video.frameRate
        for i in stride(from: 5, to: report.timeline.count - 1, by: 37) {
            let t = report.timeline[i].t, next = report.timeline[i + 1].t
            #expect(report.timelineFrame(at: t)?.t == t)
            #expect(report.timelineFrame(at: t + 0.0003)?.t == t, "what the player asks for when it stops at a picture")
            if next - t < 1.5 * length {
                #expect(report.timelineFrame(at: t + 0.8 * length)?.t == t, "still the same picture")
                #expect(report.timelineFrame(at: next)?.t == next)
            }
        }
        #expect(report.timelineFrame(at: -1)?.t == report.timeline.first?.t)
        #expect(report.timelineFrame(at: 1e6)?.t == report.timeline.last?.t)
    }

    // MARK: Running speed

    /// Just before the player is lost, the body found in the picture often has the wrong size. That is no sprint,
    /// and where there is no player there is no speed, not a speed of zero.
    @Test func losingThePlayerIsNoSprint() throws {
        let player = SyntheticPlayer(scenario: .servePractice(view: .sideBack))
        var scan = SyntheticScan.make(player: player), settings = AnalysisSettings()
        settings.playerHeightCm = player.scenario.heightMeters * 100
        settings.lensFieldOfViewDegrees = player.camera.fieldOfViewDegrees
        let before = try AnalysisPipeline.analyze(scan: scan, settings: settings).movement
        #expect(before.speedParts.count == 1 && before.maxSpeed > 0.5)
        let gap = 16.0...18.0
        for (f, t) in scan.times.enumerated() where t > gap.lowerBound - 0.35 && t < gap.upperBound {
            guard t < gap.lowerBound else { scan.people[f] = []; continue }
            let size = 1 - 0.2 * (t - gap.lowerBound + 0.35) / 0.35
            for i in scan.people[f].indices {
                guard let foot = scan.people[f][i][.leftAnkle] else { continue }
                scan.people[f][i].points = scan.people[f][i].points.map { foot + ($0 - foot) * size }
            }
        }
        let after = try AnalysisPipeline.analyze(scan: scan, settings: settings).movement
        #expect(after.maxSpeed < 1.15 * before.maxSpeed, "\(after.maxSpeed) instead of \(before.maxSpeed) m/s")
        #expect(after.distanceMeters < 1.1 * before.distanceMeters)
        #expect(after.speedParts.count == 2)
        #expect(!after.speedSeries.contains { gap.contains($0.t) })
        #expect(after.speedParts.flatMap { $0 }.count == after.speedSeries.count)
    }

    // MARK: Saved files

    /// Results saved by earlier versions lack what was added since; they still have to open.
    @Test func resultsOfEarlierVersionsOpen() throws {
        let report = try SyntheticAnalysisTests.analyze(.servePractice(view: .side)).1
        var json = try #require(JSONSerialization.jsonObject(with: ReportFormatter.jsonData(report)) as? [String: Any])
        json["version"] = 2
        var strokes = try #require(json["strokes"] as? [[String: Any]])
        for i in strokes.indices { for key in ["moments", "serve", "measuredShare"] { strokes[i][key] = nil } }
        json["strokes"] = strokes
        let old = try ReportFormatter.decodeReport(JSONSerialization.data(withJSONObject: json))
        #expect(old.version == 2 && old.strokes.count == report.strokes.count)
        for s in old.strokes {
            #expect(s.serve == nil && s.keyMoments.map(\.kind) == [.start, .racketBack, .contact, .finish])
            #expect(ServeSummary.rhythm(of: s, slowMotion: 1) == nil)
        }
        #expect(ServeSummary(old.strokes)?.serves.count == report.strokes.count)
    }

    /// The caption of a clip begins at the player's side, wherever that is in the picture.
    @Test("The caption on a picture is never cut off", arguments: [(60.0, 100.0, 18.0), (330, 100, 18), (-30, 8, 18), (390, 299, 18), (200, 150, 60)])
    func captionStaysInside(x: Double, y: Double, size: Double) throws {
        /// White is the text, half black the ground it stands on; the picture is green.
        func picture(at p: CGPoint, _ size: Double, width: Int) throws -> (white: Int, ground: CGRect) {
            let height = 300, ctx = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 4 * width, space: CGColorSpaceCreateDeviceRGB(),
                                                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.translateBy(x: 0, y: CGFloat(height)); ctx.scaleBy(x: 1, y: -1)
            OverlayRenderer.drawLabel(ctx, text: "Serve  99/100  155 km/h", at: p, fontSize: size, inside: CGRect(x: 0, y: 0, width: width, height: height))
            let bytes = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
            var white = 0, ground = CGRect.null
            for row in 0..<height {
                for column in 0..<width {
                    let red = bytes[4 * (row * width + column)], green = bytes[4 * (row * width + column) + 1]
                    if red > 200 { white += 1 }
                    if red > 200 || green < 200 { ground = ground.union(CGRect(x: column, y: row, width: 1, height: 1)) }
                }
            }
            return (white, ground)
        }
        let seen = try picture(at: CGPoint(x: x, y: y), size, width: 400)
        // With room on all sides, at the size that fits.
        #expect(seen.ground.minX >= 1 && seen.ground.minY >= 1 && seen.ground.maxX <= 399 && seen.ground.maxY <= 299, "\(seen.ground)")
        if size == 18 {
            let whole = try picture(at: CGPoint(x: 300, y: 150), 18, width: 900)
            #expect(abs(seen.white - whole.white) <= whole.white / 10, "\(seen.white) of \(whole.white) bright points")
            #expect(abs(seen.ground.width - whole.ground.width) <= 2)
            // Where there is room it stays where it is wanted.
            if x == 60 { #expect(abs(seen.ground.minX - (60 - 0.4 * 18)) <= 1.5) }
        } else {
            #expect(seen.ground.width > 300, "smaller than it has to be: \(seen.ground.width)")
        }
    }
}
