import Foundation

/// A video of somebody to learn from that comes with the app. Its folder holds `clip.json` (this), the video, and
/// `report.json`, the finished analysis, which `tennis-cli reference` works out.
public struct ReferenceClip: Codable, Sendable, Equatable {
    /// Who filmed it, and under which terms it may be shown.
    public struct Credit: Codable, Sendable, Hashable {
        /// The name its author gave it.
        public var title: String
        public var author: String
        public var license: String
        public var licenseURL: URL?
        public var source: URL?
        /// What was done to it.
        public var changes: String?
    }

    public var id: UUID
    public var title: String
    public var player: String
    /// The day it was filmed, "2012-09-04".
    public var date: String?
    public var video: String
    public var heightCm: Double
    public var hand: Handedness
    public var view: CameraView?
    public var content: VideoContent?
    /// Where the player is at some moment, if somebody else might be followed.
    public var playerPlace: Vec2?
    public var playerTime: Double?
    /// All strokes in the video, each with the exact moment of the hit. Without them the app finds them by itself.
    public var strokes: [AnalysisSettings.KnownStroke]?
    /// Where the lines of the court are in one of its pictures, if they were marked by hand.
    public var court: CourtCalibration?
    /// How much the lens takes in across the long side of the picture, degrees, where no court tells: from the stands people film
    /// with a long one.
    public var fieldOfView: Double?
    /// False if the ball is a blur in front of the crowd, so that nothing useful comes from looking for it.
    public var ball: Bool?
    public var credit: Credit?

    /// The settings it is analysed with.
    public var settings: AnalysisSettings {
        var s = AnalysisSettings()
        s.playerHeightCm = heightCm
        s.handedness = hand
        s.cameraView = view ?? .auto
        s.content = content
        s.playerHint = playerPlace
        s.playerHintTime = playerTime
        s.knownStrokes = strokes
        s.court = court
        if let fieldOfView { s.lensFieldOfViewDegrees = fieldOfView }
        s.trackBall = ball ?? true
        return s
    }

    public var recordedAt: Date? {
        guard let date else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: date)
    }

    public static let fileName = "clip.json", reportName = "report.json"

    /// All clips in the folders inside `root`, in the order of the folders' names.
    public static func all(in root: URL) -> [(folder: URL, clip: ReferenceClip)] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(fileName)), let clip = try? JSONDecoder().decode(ReferenceClip.self, from: data) else { return nil }
            return (folder, clip)
        }
    }
}
