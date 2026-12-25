import Foundation

/// Where a video was filmed from, and what to do differently to have the next one measured more exactly.
///
/// The limits come from filming the same simulated strokes from about 180 places around the baseline, with different
/// lenses and frame rates, and comparing what the app measured with the truth.
public struct FilmingCheck: Sendable, Equatable {

    /// The best place: a back corner of the court, on either side. Meters from the middle of the baseline, to the side and back.
    public static let best = (aside: 6.0, behind: 6.0)
    /// And how high the camera should be there, m.
    public static let bestHeight = 1.6...3.0

    /// Where the camera stood, m.
    public struct Place: Sendable, Equatable {
        /// From the middle of the court, + = to the right, looking to the net.
        public var aside: Double
        /// Behind the baseline; negative = in front of it.
        public var behind: Double
        public var height: Double

        public init(aside: Double, behind: Double, height: Double) { self.aside = aside; self.behind = behind; self.height = height }
        public init(_ camera: CourtCamera) { self.init(aside: camera.position.x, behind: -camera.position.z, height: camera.position.y) }

        /// "6 m behind the baseline, 4 m right of the middle, 1.6 m high"
        public func text(_ unit: SpeedUnit) -> String {
            let back = abs(behind) < 0.75 ? "level with the baseline" : "\(FilmingCheck.length(abs(behind), unit)) \(behind > 0 ? "behind" : "in front of") the baseline"
            let side = abs(aside) < 0.75 ? "in the middle" : "\(FilmingCheck.length(abs(aside), unit)) \(aside > 0 ? "right" : "left") of the middle"
            return "\(back), \(side), \(FilmingCheck.length(height, unit, exact: true)) high"
        }
    }

    public enum Hint: String, CaseIterable, Sendable, Identifiable {
        // The most useful ones first.
        case showCourt, turnSideways, stepBack, fromBehind, holdStill, faster, toTheSide, behindBaseline, higher, normalLens, comeCloser, sharper
        public var id: String { rawValue }
    }

    public var place: Place?
    public var frameRate: Double
    /// What to change, the most useful first.
    public var hints: [Hint]

    /// - Parameters:
    ///   - camera: nil if the lines of the court were not found.
    ///   - player: where the player was at the hits, on the ground (x across, y along the court); by default the middle of the baseline.
    ///   - moves: the camera was turned or zoomed while it filmed.
    public init(video: VideoInfo, camera: CourtCamera?, player: Vec2 = .zero, moves: Bool = false) {
        var found = Set<Hint>()
        if moves { found.insert(.holdStill) }
        frameRate = video.frameRate
        if let camera {
            let place = Place(camera), away = Vec2(player.x - camera.position.x, player.y - camera.position.z), distance = max(0.1, away.length)
            self.place = place
            // From where the player is seen: 0° = from straight behind, 90° = from the side, 180° = from the net.
            let angle = abs(Angle.degrees(atan2(away.x, away.y)))
            if angle > 100 { found.insert(.fromBehind) } else if angle > 82 { found.insert(.behindBaseline) } else if angle < 23 { found.insert(.toTheSide) }
            if distance < 4.5 { found.insert(.stepBack) }
            // How much of the picture's height the player takes up.
            if 1.75 * camera.focal / distance < 0.2 * camera.height { found.insert(.comeCloser) }
            if place.height < 1.2 { found.insert(.higher) }
            if camera.fieldOfViewDegrees > 88 { found.insert(.normalLens) }
        } else {
            found.insert(.showCourt)
            if let field = video.fieldOfViewDegrees, field > 88 { found.insert(.normalLens) }
        }
        if video.displayHeight > video.displayWidth { found.insert(.turnSideways) }
        if video.frameRate < 50 { found.insert(.faster) }
        if min(video.displayWidth, video.displayHeight) < 1000 { found.insert(.sharper) }
        hints = Hint.allCases.filter(found.contains)
    }

    public init(_ report: AnalysisReport) {
        let hits = report.strokes.compactMap { $0.shot?.contact }
        self.init(video: report.video, camera: report.court, player: hits.isEmpty ? .zero : hits.reduce(.zero, +) / Double(hits.count), moves: report.motion != nil)
    }

    /// What to do, in a few words.
    public func title(_ hint: Hint, _ unit: SpeedUnit) -> String {
        switch hint {
        case .showCourt: return "Get the court’s lines into the picture"
        case .turnSideways: return "Turn the phone sideways"
        case .stepBack: return "Step back to about \(Self.length(Self.best.behind, unit))"
        case .fromBehind: return "Film from behind the baseline"
        case .holdStill: return "Put the camera down somewhere"
        case .faster: return "Film at 60 pictures a second or more"
        case .toTheSide: return "Step about \(Self.length(max(3, Self.best.aside - abs(place?.aside ?? 0)), unit)) to the side"
        case .behindBaseline: return "Step \(Self.length(4, unit)) or more back, behind the baseline"
        case .higher: return "Raise the camera to head height or more"
        case .normalLens: return "Use the normal lens (1×)"
        case .comeCloser: return "Come closer, or zoom in"
        case .sharper: return "Film in 1080p or 4K"
        }
    }

    /// Why that helps.
    public func reason(_ hint: Hint) -> String {
        switch hint {
        case .showCourt: return "Without them the app can only guess how far away the ball is. The near half of the court and the net are enough."
        case .turnSideways: return "Upright, the ball leaves the picture right after the hit."
        case .stepBack: return "So close, your feet, your racket or the ball leave the picture."
        case .fromBehind: return "From the net side it is hard to see how fast a ball flies towards the camera."
        case .holdStill: return "This one was moved. The app follows it, but a tripod or a holder on the fence makes ball speeds more exact."
        case .faster: return "This video has \(Int(frameRate.rounded())). The fastest moment of a swing then falls between two pictures, and hand speeds come out too low."
        case .toTheSide: return "From right behind you, your body hides the ball just as it leaves the racket."
        case .behindBaseline: return "From exactly beside you it is hard to see how far the ball flies."
        case .higher: return "From low down, the lines of the court lie almost on top of each other, and distances get less exact."
        case .normalLens: return "The wide 0.5× lens makes you and the ball small and bends the lines at the edges."
        case .comeCloser: return "You are small in this picture, and the ball is only a few dots."
        case .sharper: return "In this video the ball is only a few dots wide."
        }
    }

    /// "6 m", or "20 ft" for those who think in miles.
    public static func length(_ meters: Double, _ unit: SpeedUnit, exact: Bool = false) -> String {
        if unit == .mph { return String(format: "%.0f ft", meters / 0.3048) }
        return String(format: exact ? "%.1f m" : "%.0f m", meters)
    }
}
