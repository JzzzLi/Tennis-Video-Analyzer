import CoreGraphics
import Foundation
import Testing
@testable import TennisKit

/// What was measured is marked where it was measured: on the body, in the right picture, and as far as the number says.
@Suite("Marks on the body") struct HighlightTests {

    static let filmed: [CameraView] = [.back, .sideBack, .side, .front]

    /// A rally, or a few serves.
    static func analyzed(_ view: CameraView, _ hand: Side = .right, serves: Bool) throws -> (player: SyntheticPlayer, report: AnalysisReport) {
        let (player, report) = try SyntheticAnalysisTests.analyze(serves ? .servePractice(view: view, handedness: hand) : .demoRally(view: view, handedness: hand))
        return (player, report)
    }

    private static func ring(_ h: BodyHighlight) -> Vec2? { h.shapes.lazy.compactMap { if case let .ring(p, _) = $0 { return p } else { return nil } }.first }
    private static func distance(_ h: BodyHighlight) -> (from: Vec2, to: Vec2)? { h.shapes.lazy.compactMap { if case let .distance(a, b) = $0 { return (a, b) } else { return nil } }.first }
    private static func angles(_ h: BodyHighlight) -> [Double] { h.shapes.compactMap { if case let .angle(a, b, c) = $0 { return Angle.interior(a, b, c) } else { return nil } } }

    @Test("Everything that was measured on the body can be shown on it", arguments: filmed, [Side.right, .left])
    func everything(view: CameraView, hand: Side) throws {
        for serves in [false, true] {
            let report = try Self.analyzed(view, hand, serves: serves).report
            var seen = 0, missing: [String] = []
            for stroke in report.strokes {
                let h = try #require(report.playerHeight(around: stroke))
                for m in stroke.metrics where m.key.markText != nil {
                    guard let time = report.sightTime(m.key, of: stroke) else { continue }
                    #expect(time > stroke.startTime - 2 && time < stroke.endTime + 0.6, "\(m.key) at \(time), the hit at \(stroke.contactTime)")
                    guard let mark = report.highlight(m.key, of: stroke) else { missing.append("\(stroke.type) \(m.key)"); continue }
                    seen += 1
                    #expect(mark.isMeasured && abs(mark.time - time) < 0.02 && !mark.shapes.isEmpty)
                    // At the player, or at the ball above.
                    let now = try #require(report.timelineIndex(at: time)), box = try #require(report.timeline[now].skeleton?.boundingBox), body = box.insetBy(dx: -0.8 * h, dy: -0.3 * h)
                    let place = CGPoint(x: mark.spot.x, y: max(mark.spot.y, body.minY + 1))
                    #expect(body.contains(place), "\(m.key) is marked at \(mark.spot), the body is in \(body)")
                }
            }
            #expect(missing.count <= seen / 25, "\(missing) can't be shown, \(seen) can")
        }
    }

    /// The lines are drawn from the joints and the number comes from the measuring: they have to agree.
    @Test("The marks are as long and as wide as the numbers say", arguments: filmed)
    func sizes(view: CameraView) throws {
        for serves in [false, true] {
            let report = try Self.analyzed(view, serves: serves).report
            var heights = 0
            for stroke in report.strokes {
                let h = try #require(report.playerHeight(around: stroke))
                func mark(_ key: MetricKey) -> (value: Double, mark: BodyHighlight)? { stroke.metric(key).flatMap { m in report.highlight(key, of: stroke).map { (m.value, $0) } } }
                // From the ground up: the lower end is where the player stands, or a jump below.
                for key in [MetricKey.contactHeight, .ballContactHeight, .tossHeight, .serveFinishHeight] {
                    guard let (value, m) = mark(key), let line = Self.distance(m), let s = report.timeline[report.timelineIndex(at: m.time)!].skeleton else { continue }
                    let ankles = Side.allCases.compactMap { s[.ankle($0)]?.y }, sole = (ankles.max() ?? .nan) + BodyModel.ankleHeightRatio * h
                    #expect(line.from.y - sole > -0.12 * h && line.from.y - sole < 0.32 * h, "\(key): from \((line.from.y - sole) / h) below the feet")
                    #expect(abs((line.from.y - line.to.y) / h - value) < 0.02)
                    heights += 1
                }
                if let (value, m) = mark(.trunkTilt) { #expect(abs((Self.angles(m).first ?? .nan) - value) < 3) }
                if let (value, m) = mark(.kneeFlexion) {
                    let legs = Self.angles(m), mean = legs.reduce(0, +) / Double(max(1, legs.count))
                    #expect((1...2).contains(legs.count))
                    // Where the picture doesn't show how far the knees are bent, the small drawing does.
                    if case let .knee(angle)? = m.diagram { #expect(angle == value && mean > value + 11) } else { #expect(abs(mean - value) < 16, "\(legs) for \(value)°") }
                }
                if view == .side, let (value, m) = mark(.contactInFront), let line = Self.distance(m) {
                    #expect(abs(abs(line.to.x - line.from.x) / h - abs(value)) < 0.05)
                }
                if view == .side, let (value, m) = mark(.trophyElbowAngle) { #expect(abs((Self.angles(m).first ?? .nan) - value) < 25) }
            }
            #expect(heights >= report.strokes.count)
        }
    }

    /// Against the three-dimensional model: the hands and the ball were really there.
    @Test("Hands and balls are marked where they really were", arguments: filmed)
    func places(view: CameraView) throws {
        let (player, report) = try Self.analyzed(view, serves: true)
        let ball = SyntheticBall(player: player), hand = Joint.wrist(player.scenario.handedness), other = Joint.wrist(player.scenario.handedness.opposite)
        var checked: [MetricKey: Int] = [:]
        for stroke in report.strokes {
            let h = try #require(report.playerHeight(around: stroke)), truth = try #require(player.scenario.strokes.min { abs($0.contactTime - stroke.contactTime) < abs($1.contactTime - stroke.contactTime) })
            func check(_ key: MetricKey, _ place: (Double) -> Vec3?, within limit: Double) {
                guard let m = report.highlight(key, of: stroke), let p = Self.ring(m), let real = place(m.time).flatMap({ player.camera.project($0) }) else { return }
                checked[key, default: 0] += 1
                #expect(p.distance(to: real) < limit * h, "\(key) of the serve at \(stroke.contactTime): \(p.distance(to: real) / h) body heights off")
            }
            check(.tossHeight, { player.pose(at: $0)[other] }, within: 0.08)
            check(.serveFinishHeight, { player.pose(at: $0)[hand] }, within: 0.1)
            check(.ballContactHeight, { _ in player.pose(at: truth.contactTime).racketHead }, within: 0.12)
            check(.tossPeak, { _ in stride(from: truth.contactTime - truth.tossTime, to: truth.contactTime, by: 0.005).compactMap { ball.position(at: $0) }.max { $0.y < $1.y } }, within: 0.12)
        }
        #expect(checked.count == 4 && checked.values.allSatisfy { $0 >= 3 }, "\(checked)")
    }

    @Test("At other moments only the part of the body is marked, without a number")
    func otherMoments() throws {
        let report = try Self.analyzed(.back, serves: false).report, stroke = try #require(report.strokes.first { $0.type == .forehand && $0.metric(.kneeFlexion) != nil && $0.metric(.shoulderTurn) != nil })
        for key in [MetricKey.kneeFlexion, .shoulderTurn, .trunkTilt] {
            let own = try #require(report.sightTime(key, of: stroke)), other = own + (own < stroke.contactTime ? 0.15 : -0.15)
            #expect(try #require(report.highlight(key, of: stroke, at: own)).isMeasured)
            let there = try #require(report.highlight(key, of: stroke, at: other))
            #expect(!there.isMeasured && there.diagram == nil && !there.shapes.isEmpty)
        }
        // A height that belongs to one moment says nothing at another one.
        #expect(report.highlight(.contactHeight, of: stroke) != nil && report.highlight(.contactHeight, of: stroke, at: stroke.contactTime + 0.2) == nil)
        // Times have no place in a picture.
        #expect(MetricKey.allCases.filter { $0.markText == nil } == MetricKey.allCases.filter { [.ballSpeed, .tossTime, .driveTime, .backswingTime, .forwardSwingTime, .serveRhythm].contains($0) })
    }

    /// Results from before it was known in which picture something was measured show it at the key moment it belongs to.
    @Test("Older results can be shown as well")
    func olderResults() throws {
        for serves in [false, true] {
            let report = try Self.analyzed(.sideBack, serves: serves).report
            var old = report
            for i in old.strokes.indices { for j in old.strokes[i].metrics.indices { old.strokes[i].metrics[j].sight = nil } }
            var shown = 0, all = 0
            for stroke in old.strokes {
                for m in stroke.metrics where report.highlight(m.key, of: stroke) != nil {
                    all += 1
                    if let h = old.highlight(m.key, of: stroke) { shown += 1; #expect(h.time >= stroke.startTime - 0.1 && h.time <= stroke.endTime + 0.1) }
                }
            }
            #expect(shown > all * 3 / 4, "\(shown) of \(all)")
        }
    }

    /// What was found out about the ball lies in one picture everything was carried over to, not in the one that is shown.
    @Test("With a camera that follows the player the marks follow too", arguments: [false, true])
    func movingCamera(serves: Bool) throws {
        var scenario: SyntheticScenario = serves ? .servePractice(view: .back, handedness: .right) : .demoRally(view: .back, handedness: .right)
        scenario.imageWidth = 1920; scenario.imageHeight = 1080
        let player = SyntheticPlayer(scenario: scenario, camera: FilmingTests.simulated(6, 1.8, -6, field: 70), baseYaw: 0, basePosition: .zero, isOpponent: false)
        var settings = AnalysisSettings()
        settings.playerHeightCm = scenario.heightMeters * 100
        let still = SyntheticScan.make(player: player, court: true), (moved, looks) = MovingCameraTests.followed(still)
        let a = try AnalysisPipeline.analyze(scan: still, settings: settings), b = try AnalysisPipeline.analyze(scan: moved, settings: settings)
        var checked: [MetricKey: Int] = [:]
        for y in b.strokes {
            guard let x = a.strokes.first(where: { abs($0.contactTime - y.contactTime) < 0.02 }) else { continue }
            let h = try #require(b.playerHeight(around: y))
            for key in [MetricKey.contactHeight, .ballContactHeight, .tossPeak, .tossDrop, .tossInFront, .swingLowToHigh, .backswingSize] {
                guard let m = a.highlight(key, of: x), let n = b.highlight(key, of: y), abs(m.time - n.time) < 0.01, let p = Self.ring(m), let q = Self.ring(n), let i = b.timelineIndex(at: n.time) else { continue }
                checked[key, default: 0] += 1
                let there = try #require(looks[i].apply(p))
                #expect(q.distance(to: there) < 0.12 * h, "\(key) at \(y.contactTime): \(q) instead of \(there)")
            }
        }
        #expect(checked.values.reduce(0, +) >= 2 * b.strokes.count, "\(checked)")
    }
}
