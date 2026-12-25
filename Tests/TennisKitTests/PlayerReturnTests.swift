import CoreGraphics
import Foundation
import Testing
@testable import TennisKit

/// Players leave the picture, to pick up balls or for a wide shot, and come back.
@Suite("Out of the picture and back") struct PlayerReturnTests {

    static func settings(_ player: SyntheticPlayer) -> AnalysisSettings {
        var s = AnalysisSettings()
        s.playerHeightCm = player.scenario.heightMeters * 100
        s.lensFieldOfViewDegrees = player.camera.fieldOfViewDegrees
        return s
    }

    /// Between the serves the player is gone for longer than any short interruption.
    @Test("Every serve counts, also after walking out of the picture", arguments: [CameraView.back, .sideBack, .side])
    func ballsPickedUpBetweenServes(view: CameraView) throws {
        let player = SyntheticPlayer(scenario: .servePractice(view: view)), contacts = player.scenario.strokes.map(\.contactTime)
        var scan = SyntheticScan.make(player: player)
        let whole = try AnalysisPipeline.analyze(scan: scan, settings: Self.settings(player))
        var away: [ClosedRange<Double>] = []
        for (a, b) in zip(contacts, contacts.dropFirst()) where b - a > 4.4 { away.append((a + 1.1)...(b - 1.6)) }
        #expect(away.count >= 3 && away.allSatisfy { $0.upperBound - $0.lowerBound > 1.55 })
        for (f, t) in scan.times.enumerated() where away.contains(where: { $0.contains(t) }) {
            // The player is the tallest; an opponent far away stays.
            guard let i = scan.people[f].indices.max(by: { (scan.people[f][$0].boundingBox?.height ?? 0) < (scan.people[f][$1].boundingBox?.height ?? 0) }) else { continue }
            scan.people[f].remove(at: i)
        }
        let report = try AnalysisPipeline.analyze(scan: scan, settings: Self.settings(player))
        #expect(report.strokes.count == contacts.count && report.strokes.allSatisfy { $0.type == .serve }, "\(report.strokes.map { "\($0.type.rawValue)@\($0.contactTime)" })")
        for (a, b) in zip(whole.strokes, report.strokes) {
            #expect(abs(a.contactTime - b.contactTime) < 0.05 && abs(a.score - b.score) < 12, "\(b.score) instead of \(a.score) at \(a.contactTime)")
        }
        // The opponent does not stand in for the player.
        for range in away { #expect(report.frames(from: range.lowerBound + 0.1, to: range.upperBound - 0.1).allSatisfy { $0.skeleton == nil }) }
        #expect(report.movement.speedParts.count == away.count + 1)
    }

    /// A body of a given size at a given place.
    static func body(at x: Double, _ y: Double, height: Double, frame: Int) -> Skeleton {
        let player = SyntheticPlayer(scenario: .servePractice(view: .back))
        var s = player.observedSkeleton(at: 0.4, frameIndex: frame) ?? Skeleton()
        guard let box = s.boundingBox else { return s }
        let k = height / Double(box.height)
        s.points = s.points.map { Vec2(x + ($0.x - Double(box.midX)) * k, y + ($0.y - Double(box.midY)) * k) }
        return s
    }

    /// Two players of the same size, one at each end: when the player is away and the other one is lost and found
    /// again, the other one still is the other one.
    @Test func theOtherPlayerIsNotTheReturn() {
        let tracker = PlayerTracker(frameRate: 30)
        let away = 300..<460
        for f in 0..<600 {
            var seen: [Skeleton] = []
            if !away.contains(f) { seen.append(Self.body(at: f < away.lowerBound ? 300 : 340, 400, height: 210, frame: f)) }
            if !(340..<410).contains(f) { seen.append(Self.body(at: 980, 380, height: 160, frame: f)) }
            tracker.add(frame: f, candidates: seen)
        }
        let main = tracker.mainPlayer()
        #expect(main.count == 440 && !main.keys.contains { away.contains($0) })
        #expect(main.values.allSatisfy { ($0.rootPoint?.x ?? 0) < 600 })
        // Pointing at the other one gives the other one, the whole time.
        let other = tracker.mainPlayer(hint: (frame: 100, point: Vec2(980, 400)))
        #expect(other.count == 530 && other.values.allSatisfy { ($0.rootPoint?.x ?? 0) > 600 })
    }

    /// Somebody much smaller or larger, or only there for a moment, is not the player coming back.
    @Test func passersByAreNotTheReturn() {
        let tracker = PlayerTracker(frameRate: 30)
        for f in 0..<600 {
            var seen: [Skeleton] = []
            if f < 200 || f >= 500 { seen.append(Self.body(at: 600, 400, height: 210, frame: f)) }
            if (260..<330).contains(f) { seen.append(Self.body(at: 300, 250, height: 90, frame: f)) }
            if (350..<420).contains(f) { seen.append(Self.body(at: 700, 500, height: 420, frame: f)) }
            if (440..<448).contains(f) { seen.append(Self.body(at: 900, 400, height: 205, frame: f)) }
            tracker.add(frame: f, candidates: seen)
        }
        let main = tracker.mainPlayer()
        #expect(main.count == 300)
        #expect(main.keys.filter { (200..<500).contains($0) }.sorted() == [])
    }
}
