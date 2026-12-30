import AVFoundation
import CoreTransferable
import Foundation
import Observation
import TennisKit
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// One analysed video, as stored on disk (`session.json` in the session's folder). Results are
/// kept in `report.json`; the raw per-frame detections in `scan.json`, so changing a setting
/// re-runs the analysis in a moment without decoding the video again.
struct SessionRecord: Codable, Identifiable, Equatable {
    enum Status: String, Codable { case analyzing, review, ready, failed }

    var id: UUID
    var createdAt: Date
    var title: String
    var videoFileName: String
    struct Play: Codable, Equatable {
        let folder: UUID
        let fullScanVersion: Int?
        var mode: PlayCut.Mode?
        var review: PlayReview?
        /// Only Game cuts have a scorecard. Older games open with an empty one.
        var match: MatchCard?

        var isGame: Bool { (mode ?? review?.options.mode) == .game }
    }
    var play: Play?

    func rallyCalls(in report: AnalysisReport, cut: PlayCut? = nil) -> [Int: RallyCall] {
        let saved = play?.review.flatMap { $0.timeline?.cut(smooth: $0.options.smooth) }
        return RallyCall.detect(in: report, cut: cut, savedCut: saved)
    }

    /// A new play-only import waits for the player's approval before any shortened movie is made.
    var pendingReview: PlayReview?
    var settings: AnalysisSettings
    var status: Status
    var errorMessage: String?
    var isDemo: Bool = false
    /// Demo sessions: the camera position their video is drawn from, and what it shows (nil = a rally).
    var demoView: CameraView?
    var demoKind: DemoSession.Kind?
    /// When the video was filmed, if the file says so.
    var recordedAt: Date?

    /// When the player was on court: used to order the progress charts.
    var date: Date { recordedAt ?? createdAt }

    // Snapshot of the results, for the session list and the progress charts.
    var cameraView: CameraView?
    var duration: Double?
    var overallScore: Double?
    var strokeCount: Int?
    var byType: [StrokeTypeSummary]?
    var maxHandSpeed: Double?
    var distanceMeters: Double?
    var topSpeed: Double?
    var maxBallSpeed: Double?
    /// The most important thing to work on: for which stroke, the advice, and the name of an exercise.
    var focusType: StrokeType?
    var focusTip: String?
    var focusDrill: String?

    /// Which version of the analysis the results come from, and which one looked at the video itself
    /// (nil = one from before this was written down).
    var reportVersion: Int?
    var scanVersion: Int?
    /// The version an automatic update was last tried with, whether it worked or not, and how often it was.
    var updateTried: Int?
    var updateTries: Int?
    /// How often the app started to read the video again by itself, until it worked.
    var rereadTries: Int?
    /// The court became known after the video was read: read again, more of the ball is found.
    var readingAgainHelps: Bool?
    /// The player's own words about the session.
    var notes: String?
    /// Set if this is somebody to learn from: then it doesn't count as the player's own.
    var roleModel: RoleModel?

    /// The video was looked at by an older version: reading it again finds more.
    var isScanOutdated: Bool { !isDemo && status == .ready && (scanVersion ?? 1) < ScanResult.currentVersion }
    func count(of type: StrokeType) -> Int { byType?.first { $0.type == type }?.count ?? 0 }
    /// Whether the app may still work out the results again by itself.
    func mayUpdate(to version: Int) -> Bool { (updateTried ?? 0) < version || (updateTries ?? 3) < 3 }
}

/// Somebody to learn from. Videos of them are analyzed like any other.
struct RoleModel: Codable, Equatable, Hashable {
    var name: String
    /// Whose video it is, for those that come with the app.
    var credit: ReferenceClip.Credit?

    static let djokovic = RoleModel(name: "Novak Djokovic")
    /// "Djokovic"
    var shortName: String { name.split(separator: " ").last.map(String.init) ?? name }
    /// Their height, cm, where the app knows it.
    var usualHeight: Double? { name == Self.djokovic.name ? 188 : nil }
}

/// What the app shows in its main area.
enum SidebarItem: Hashable {
    case home, progress, compare, filming, learn, storage
    /// On the iPhone and iPad; the Mac has a window of its own for it.
    case settings
    case session(UUID)
}

/// Two strokes to look at side by side.
struct StrokePair: Equatable {
    struct Pick: Hashable { var session: UUID; var stroke: Int }
    enum Side: Hashable {
        case a, b
        var other: Side { self == .a ? .b : .a }
        var letter: String { self == .a ? "A" : "B" }
    }
    var a: Pick?
    var b: Pick?
    /// The kind of stroke to choose from; nil = any.
    var type: StrokeType?

    subscript(_ side: Side) -> Pick? {
        get { side == .a ? a : b }
        set { if side == .a { a = newValue } else { b = newValue } }
    }
}

struct PlayReview: Codable, Equatable, Sendable {
    var options: PlayOptions
    var timeline: RallyTimeline?
}

struct PlayOptions: Codable, Sendable, Equatable {
    var mode = PlayCut.Mode.training
    var pacing = PlayCut.Pacing.balanced
    var smooth = true
    func cut(_ report: AnalysisReport) -> PlayCut {
        PlayCut(report: report, mode: mode, pacing: pacing, smooth: smooth)
    }
    var noPlay: String {
        mode == .game ? "No points with a recognizable serve were found. Try Training or check the camera angle and ball tracking." :
            "No active rallies were found. Check the player and camera settings."
    }
}

/// A video picked by the user, waiting for the setup sheet to be confirmed.
struct PendingImport: Identifiable {
    let id = UUID()
    var playOnly: PlayOptions?
    let stagedURL: URL
    let originalName: String
    let info: VideoInfo?
    var settings: AnalysisSettings
    var roleModel: RoleModel?
}

/// The player's defaults, pre-filled in the setup sheet.
struct PlayerProfile: Codable, Equatable {
    var heightCm: Double? = nil
    var handedness: Handedness = .auto
    var lens: Lens = .wide
    /// Nil = what is usual in this region.
    var speedUnit: SpeedUnit?
    /// Whether the role model is shown next to the player's strokes; nil = yes.
    var showsModel: Bool?

    var unit: SpeedUnit { speedUnit ?? .usual() }

    enum Lens: String, Codable, CaseIterable, Identifiable {
        case ultraWide, wide, tele2, tele3, tele5
        var id: String { rawValue }
        var displayName: String {
            switch self {
            case .ultraWide: return "0.5× (ultra wide)"
            case .wide: return "1× (main camera)"
            case .tele2: return "2×"
            case .tele3: return "3×"
            case .tele5: return "5×"
            }
        }
        /// Field of view across the long side of the picture (iPhone-like lenses).
        var fieldOfView: Double {
            func angle(_ mm: Double) -> Double { LensAngle.fieldOfView(focalLength35mm: mm) ?? LensAngle.mainCamera }
            switch self {
            case .ultraWide: return angle(13)
            case .wide: return LensAngle.mainCamera
            case .tele2: return angle(50)
            case .tele3: return angle(77)
            case .tele5: return angle(120)
            }
        }
        /// The lens that comes closest to a field of view.
        static func nearest(to angle: Double) -> Lens {
            allCases.min { abs($0.fieldOfView - angle) < abs($1.fieldOfView - angle) } ?? .wide
        }
    }
}

@MainActor
@Observable
final class SessionStore {
    private(set) var sessions: [SessionRecord] = []
    var selection: SidebarItem? = .home {
        didSet {
            guard selection != oldValue else { return }
            // However the player gets to the comparison, there is a way back to what they were looking at.
            switch oldValue {
            case .session?, .learn?: cameFrom = selection == .compare ? oldValue : nil
            default: cameFrom = nil
            }
        }
    }
    /// The page to go back to from the comparison. It stays as it is until then.
    private(set) var cameFrom: SidebarItem?
    /// What was looked at there: "Forehand 3, 0:12.4", and which stroke that is.
    var leftOff: (text: String, stroke: StrokePair.Pick?)?
    /// Changes when a page has to open from the start, although it may still be there.
    private(set) var visit = 0
    /// The part of a session to show when it opens next.
    @ObservationIgnored var requestedTab: DetailTab?
    /// The moment of the video it opens at.
    @ObservationIgnored var requestedTime: Double?
    /// What it shows on the body when it opens.
    @ObservationIgnored var requestedSight: BodyMark?
    var comparison = StrokePair()
    /// The moment both strokes stop at when the comparison opens next, or what it shows on both bodies.
    @ObservationIgnored var requestedMoment: KeyMoment.Kind?
    @ObservationIgnored var requestedMark: MetricKey?
    /// Who is imported when the file dialog was opened for a video of somebody to learn from.
    @ObservationIgnored var importsRoleModel: RoleModel?
    /// The session whose video is put back when the file dialog was opened for that.
    @ObservationIgnored var restores: UUID?
    /// Sessions whose results are being brought up to date, and how many were since the app was started.
    private(set) var updating: Set<UUID> = []
    var updatedCount = 0
    /// Videos from before the app learned to see more, being read again: how many are done, of how many.
    private(set) var rereading: (done: Int, all: Int)?
    /// The same for evaluating earlier sessions again, where that takes a look at their videos.
    private(set) var evaluating: (done: Int, all: Int)?
    var rereadCount = 0
    var importRequested = false
    var pendingImport: PendingImport?
    /// A video is being fetched or copied, and it takes long enough to say so.
    private(set) var showsImportProgress = false
    @ObservationIgnored private var importsRunning = 0
    /// Live progress of running analyses, and of videos being written with the overlay.
    private(set) var progress: [UUID: AnalysisProgress] = [:]
    private(set) var exportProgress: [UUID: Double] = [:]
    /// Finished exports waiting to be saved; the first one is in the save dialog while `showsExport`.
    private(set) var finishedExports: [ExportFile] = []
    var showsExport = false
    /// A finished clip or picture, to be looked at, shared or saved.
    var readyExport: ExportFile?
    var alertMessage: String?
    var profile: PlayerProfile { didSet { saveProfile() } }
    /// How large the player wants the parts of the app.
    var layout = LayoutSizes() {
        didSet { if layout != oldValue, let data = try? JSONEncoder().encode(layout) { defaults.set(data, forKey: "layoutSizes") } }
    }
    /// Turning analysis back on restores the previous layout, including large video.
    var showsAnalysis = true
    private var largeVideo = false
    var hidesDetails: Bool {
        get { largeVideo || !showsAnalysis }
        set {
            largeVideo = newValue
            if !newValue { showsAnalysis = true }
        }
    }
    /// Larger or smaller, from the menu: whatever page is in front does it.
    var sizeCommand: SizeCommand?

    @ObservationIgnored private var jobs: [JobKey: Job] = [:]
    /// When the running analyses started (for the time-remaining estimate).
    @ObservationIgnored private(set) var startedAt: [UUID: Date] = [:]
    @ObservationIgnored private var reportCache: [UUID: AnalysisReport] = [:]
    @ObservationIgnored private var thumbnails: [UUID: CGImage] = [:]
    /// Bumped whenever a report changes, so views showing it refresh.
    private(set) var reportRevision: [UUID: Int] = [:]
    private let root: URL
    private let stagingRoot: URL
    private let exportRoot: URL
    private var temporaryFolders: [URL] { [stagingRoot, exportRoot, PickedMovie.folder] }
    private let defaults: UserDefaults

    init() {
        let fm = FileManager.default
        // Tests keep their sessions and settings apart from the real ones.
        let testData = ProcessInfo.processInfo.environment["TENNIS_DATA_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        defaults = testData == nil ? .standard : UserDefaults(suiteName: "local.tennisanalyzer.tests") ?? .standard
        let base = testData ?? (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        root = base.appendingPathComponent("TennisAnalyzer/Sessions", isDirectory: true)
        let temporary = testData ?? fm.temporaryDirectory
        stagingRoot = temporary.appendingPathComponent("TennisAnalyzerImports", isDirectory: true)
        exportRoot = temporary.appendingPathComponent("TennisAnalyzerExports", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        for folder in [stagingRoot, exportRoot, PickedMovie.folder] {
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            // Copies of videos can be large: remove what an interrupted import or export has left behind.
            for file in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
                let made = (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate
                if let made, made.timeIntervalSinceNow < -86_400 { try? fm.removeItem(at: file) }
            }
        }
        if let data = defaults.data(forKey: "playerProfile"),
           let p = try? JSONDecoder().decode(PlayerProfile.self, from: data) {
            profile = p
        } else {
            profile = PlayerProfile()
        }
        if let data = defaults.data(forKey: "layoutSizes"), let sizes = try? JSONDecoder().decode(LayoutSizes.self, from: data) { layout = sizes }
        loadSessions()
    }

    // MARK: Somebody to learn from

    /// Videos that come with the app. They can't be changed or deleted.
    private(set) var library: [SessionRecord] = []
    @ObservationIgnored private var libraryFolders: [UUID: URL] = [:]
    @ObservationIgnored private var libraryReports: [UUID: AnalysisReport] = [:]
    @ObservationIgnored private var modelCache: [String: ModelStroke] = [:]

    /// The player's own sessions.
    var own: [SessionRecord] { sessions.filter { $0.roleModel == nil } }
    /// Everything there is of somebody to learn from: what comes with the app, and what the player has added.
    var models: [SessionRecord] { library + sessions.filter { $0.roleModel != nil && $0.status == .ready && ($0.strokeCount ?? 0) > 0 && hasVideo($0.id) } }
    func isBuiltIn(_ id: UUID) -> Bool { libraryFolders[id] != nil }

    /// Reads the videos that come with the app.
    func loadLibrary() async {
        // Tests bring their own.
        let chosen = ProcessInfo.processInfo.environment["TENNIS_REFERENCE_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        guard library.isEmpty, let root = chosen ?? Bundle.main.resourceURL?.appendingPathComponent("Reference", isDirectory: true) else { return }
        let found = await Task.detached(priority: .userInitiated) { () -> [(folder: URL, clip: ReferenceClip, report: AnalysisReport)] in
            ReferenceClip.all(in: root).compactMap { folder, clip in
                guard let data = try? Data(contentsOf: folder.appendingPathComponent(ReferenceClip.reportName)), var report = try? ReportFormatter.decodeReport(data) else { return nil }
                if report.version < AnalysisReport.currentVersion { QualityScorer.rescore(&report) }
                return (folder, clip, report)
            }
        }.value
        guard library.isEmpty else { return }
        library = found.map { folder, clip, report in
            libraryFolders[clip.id] = folder
            libraryReports[clip.id] = report
            var record = SessionRecord(id: clip.id, createdAt: clip.recordedAt ?? report.createdAt, title: clip.title, videoFileName: clip.video,
                                       settings: report.settings, status: .ready, recordedAt: clip.recordedAt)
            record.apply(Outcome(report: report, scanVersion: ScanResult.currentVersion))
            record.roleModel = RoleModel(name: clip.player, credit: clip.credit)
            return record
        }
    }

    /// The stroke of a role model that shows best how one of this kind looks: a clear one, filmed from about the same
    /// direction if there is one.
    func model(for type: StrokeType, view: CameraView, name: String? = nil) -> ModelStroke? {
        let candidates = models.filter { $0.count(of: type) > 0 && (name == nil || $0.roleModel?.name == name) }
        guard !candidates.isEmpty else { return nil }
        let key = "\(type)|\(view)|\(name ?? "")|" + candidates.map { "\($0.id)\(reportRevision[$0.id] ?? 0)" }.joined()
        if let known = modelCache[key] { return known }
        let ring: [CameraView] = [.back, .sideBack, .side, .sideFront, .front]
        func apart(_ v: CameraView) -> Int { abs((ring.firstIndex(of: v) ?? 1) - (ring.firstIndex(of: view) ?? 1)) }
        var best: (ModelStroke, Double)?, all: [String: [StrokeResult]] = [:]
        for record in candidates {
            guard let report = report(for: record.id) else { continue }
            for stroke in report.strokes where stroke.type == type {
                all[record.roleModel?.name ?? "", default: []].append(stroke)
                let value = ModelComparison.clarity(of: stroke, in: report) * [1, 0.75, 0.5, 0.4, 0.3][apart(report.cameraView)]
                if value > best?.1 ?? -1 { best = (ModelStroke(record: record, report: report, stroke: stroke, videoURL: videoURL(for: record), averages: [:]), value) }
            }
        }
        guard var out = best?.0 else { return nil }
        // Of this player only, if there are several to learn from.
        for k in MetricKey.allCases { out.averages[k] = ModelComparison.average(k, of: all[out.record.roleModel?.name ?? ""] ?? []) }
        if modelCache.count > 40 { modelCache.removeAll() }
        modelCache[key] = out
        return out
    }

    /// Opens the player's stroke next to the role model's.
    func compareWithModel(_ stroke: StrokeResult, of session: UUID, view: CameraView, at moment: KeyMoment.Kind? = nil, showing mark: MetricKey? = nil) {
        guard let model = model(for: stroke.type, view: view) else { return }
        compare(StrokePair(a: .init(session: session, stroke: stroke.id), b: .init(session: model.record.id, stroke: model.stroke.id), type: stroke.type), at: moment, showing: mark)
    }

    /// Opens two strokes side by side, both stopped at a moment, or at what is to be shown on both bodies.
    func compare(_ pair: StrokePair, at moment: KeyMoment.Kind? = nil, showing mark: MetricKey? = nil) {
        comparison = pair
        requestedMoment = moment
        requestedMark = mark
        selection = .compare
    }

    func setRoleModel(_ id: UUID, name: String?) {
        guard var r = record(id), !isBuiltIn(id) else { return }
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        r.roleModel = name.isEmpty ? nil : RoleModel(name: name)
        save(r)
    }

    // MARK: Files

    func folder(for id: UUID) -> URL { libraryFolders[id] ?? root.appendingPathComponent(id.uuidString, isDirectory: true) }
    private func activeFolder(_ record: SessionRecord) -> URL {
        let root = folder(for: record.id)
        return record.play.map { root.appendingPathComponent($0.folder.uuidString) } ?? root
    }
    private func activeFolder(_ id: UUID) -> URL {
        if let record = record(id) { return activeFolder(record) }
        return folder(for: id)
    }
    func videoURL(for record: SessionRecord) -> URL {
        activeFolder(record).appendingPathComponent(record.play == nil ? record.videoFileName : "play.mov")
    }
    private func recordURL(_ id: UUID) -> URL { folder(for: id).appendingPathComponent("session.json") }
    private func reportURL(_ id: UUID) -> URL { activeFolder(id).appendingPathComponent("report.json") }
    private func scanURL(_ id: UUID) -> URL { activeFolder(id).appendingPathComponent("scan.json") }

    /// Where everything is kept: a folder for each session, with the app's copy of the video and what was measured in it.
    var sessionsFolder: URL { root }
    /// Sessions whose video isn't there any more, removed to save space, in the app or in the Finder. Their results still are.
    private(set) var withoutVideo: Set<UUID> = []
    func hasVideo(_ id: UUID) -> Bool { !withoutVideo.contains(id) }

    /// Notices what was changed in the folder outside the app.
    func lookForFiles() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return }
        for r in sessions where !isBusy(r.id) && !fm.fileExists(atPath: folder(for: r.id).path) { forget(r.id) }
        let missing = Set(sessions.filter { !isBusy($0.id) && !fm.fileExists(atPath: videoURL(for: $0).path) }.map(\.id))
        if missing != withoutVideo { withoutVideo = missing }
    }

    /// Videos to learn from are of no use without the pictures, and examples are quicker to draw again.
    func canRemoveVideo(_ r: SessionRecord) -> Bool {
        !isBuiltIn(r.id) && r.play == nil && !r.isDemo && r.roleModel == nil && r.status == .ready && hasVideo(r.id) && !isBusy(r.id) && exportProgress[r.id] == nil
    }

    /// Deletes the app's copy of a video and keeps everything that was measured in it.
    func removeVideo(_ id: UUID) async {
        guard let record = record(id), canRemoveVideo(record) else { return }
        // Its card keeps its picture.
        _ = await thumbnail(for: id)
        guard canRemoveVideo(record) else { return }
        do {
            try FileManager.default.removeItem(at: videoURL(for: record))
        } catch {
            alertMessage = "Couldn't remove the video: \(error.localizedDescription)"
            return
        }
        withoutVideo.insert(id)
        for side in [StrokePair.Side.a, .b] where comparison[side]?.session == id { comparison[side] = nil }
        // As long as anything has the file open, the disk doesn't get its space back.
        await Stills.shared.forget(videoURL(for: record))
    }

    /// Puts a removed video back, from the original.
    func restoreVideo(_ id: UUID, from url: URL) async {
        await importing {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            guard var record = record(id), record.play == nil, !isBuiltIn(id), let was = report(for: id)?.video else { return }
            guard let info = try? await VideoFrameReader.info(for: url) else {
                alertMessage = "This file doesn't look like a video that can be read."
                return
            }
            // What was measured has to fit the pictures.
            func about(_ v: VideoInfo) -> String {
                "\(Format.length(v.duration)), \(Int(v.displayWidth)) × \(Int(v.displayHeight))" + (v.recordedAt.map { ", filmed on \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "")
            }
            let isSameTime = info.recordedAt.flatMap { a in was.recordedAt.map { abs(a.timeIntervalSince($0)) < 2 } } ?? true
            guard isSameTime, abs(info.duration - was.duration) < 0.15, abs(info.displayWidth - was.displayWidth) < 2, abs(info.displayHeight - was.displayHeight) < 2 else {
                alertMessage = "This isn’t the video that was analyzed as “\(record.title)” (\(about(was))), but another one or another version of it (\(about(info)))."
                return
            }
            let name = "video." + (url.pathExtension.isEmpty ? "mov" : url.pathExtension), target = folder(for: id).appendingPathComponent(name)
            do {
                try await Task.detached(priority: .userInitiated) {
                    let fm = FileManager.default
                    if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                    try fm.copyItem(at: url, to: target)
                }.value
            } catch {
                try? FileManager.default.removeItem(at: target)
                alertMessage = "Couldn't copy the video: \(error.localizedDescription)"
                return
            }
            record.videoFileName = name
            save(record)
            await Stills.shared.forget(target)
            withoutVideo.remove(id)
        }
    }

    #if os(macOS)
    /// Shows a session's video in the Finder, or the folder with all of them.
    func showInFinder(_ id: UUID? = nil) {
        if let id, let r = record(id) {
            NSWorkspace.shared.activateFileViewerSelecting([hasVideo(id) ? videoURL(for: r) : folder(for: id)])
        } else {
            NSWorkspace.shared.open(root)
        }
    }
    #endif

    /// How much space everything takes.
    func measureStorage() async -> StorageUsage {
        lookForFiles()
        let folders = sessions.map { (id: $0.id, folder: folder(for: $0.id), video: $0.videoFileName) }
        let root = root, temporary = temporaryFolders, app = Bundle.main.bundleURL.pathExtension == "app" ? [Bundle.main.bundleURL] : Array(libraryFolders.values)
        return await Task.detached(priority: .userInitiated) { StorageUsage(root: root, sessions: folders, temporary: temporary, app: app) }.value
    }

    /// Nothing is being imported or exported, so whatever lies in the temporary folders is left over.
    var canClearTemporaryFiles: Bool { pendingImport == nil && importsRunning == 0 && readyExport == nil && finishedExports.isEmpty && exportProgress.isEmpty }

    func clearTemporaryFiles() {
        guard canClearTemporaryFiles else { return }
        let fm = FileManager.default
        for folder in temporaryFolders {
            for file in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: file) }
        }
    }

    private func loadSessions() {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var loaded: [SessionRecord] = []
        for dir in dirs {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("session.json")),
                  var record = try? JSONDecoder.iso.decode(SessionRecord.self, from: data) else { continue }
            if record.status == .analyzing {
                // The app quit while analysing. Earlier results are still there.
                let hasReport = fm.fileExists(atPath: activeFolder(record).appendingPathComponent("report.json").path)
                record.status = hasReport ? (record.pendingReview == nil ? .ready : .review) : .failed
                record.errorMessage = hasReport ? nil : "The analysis was interrupted. Run it again."
            }
            loaded.append(record)
        }
        sessions = loaded.sorted { $0.createdAt > $1.createdAt }
        lookForFiles()
    }

    private func save(_ record: SessionRecord) {
        guard !isBuiltIn(record.id) else { return }
        if let i = sessions.firstIndex(where: { $0.id == record.id }) { sessions[i] = record } else {
            sessions.insert(record, at: 0)
        }
        if let data = try? JSONEncoder.iso.encode(record) {
            try? data.write(to: recordURL(record.id), options: .atomic)
        }
    }

    private func saveProfile() {
        if let data = try? JSONEncoder().encode(profile) { defaults.set(data, forKey: "playerProfile") }
    }

    func record(_ id: UUID?) -> SessionRecord? { sessions.first { $0.id == id } ?? library.first { $0.id == id } }

    /// Opens a session, on a certain part of it if asked.
    func open(_ id: UUID, tab: DetailTab? = nil) {
        requestedTab = tab
        visit += 1
        selection = .session(id)
    }

    /// Puts a stroke next to the best other one of its kind in the same video, else to the role model's.
    func compareNext(to pick: StrokePair.Pick) {
        guard let report = report(for: pick.session), let stroke = report.strokes.first(where: { $0.id == pick.stroke }) else { return }
        let type = stroke.type == .unknown ? nil : stroke.type
        let other = bestPick(in: pick.session, of: stroke.type, except: pick) ?? type.flatMap { model(for: $0, view: report.cameraView) }.map { .init(session: $0.record.id, stroke: $0.stroke.id) }
        comparison = StrokePair(a: pick, b: other == pick ? nil : other, type: type)
    }

    /// From the comparison back to where it was opened.
    func goBack() { if let cameFrom { selection = cameFrom } }

    /// The name of the page to go back to.
    var cameFromTitle: String? {
        switch cameFrom {
        case .session(let id)?: return record(id)?.title
        case .learn?: return "Learn from \(models.first?.roleModel?.shortName ?? "a Pro")"
        default: return nil
        }
    }

    /// Opens what shows a feature best: the latest session that has something to show there, else an example.
    func openExample(tab: DetailTab?, of kind: DemoSession.Kind, where fits: (SessionRecord) -> Bool) {
        if let mine = own.first(where: { !$0.isDemo && $0.status == .ready && fits($0) }) { return open(mine.id, tab: tab) }
        if let demo = sessions.first(where: { $0.isDemo && $0.status != .failed && ($0.demoKind ?? .rally) == kind }) { return open(demo.id, tab: tab) }
        requestedTab = tab
        createDemo(kind, view: .side)
    }

    func setNotes(_ id: UUID, _ text: String) {
        guard var r = record(id), (r.notes ?? "") != text else { return }
        r.notes = text.isEmpty ? nil : text
        save(r)
    }

    func setMatch(_ id: UUID, cut: UUID, card: MatchCard) {
        guard var r = record(id), r.play?.folder == cut, r.play?.isGame == true, r.play?.match != card else { return }
        r.play?.match = card
        save(r)
    }

    /// The full report (loaded from disk on first use).
    func report(for id: UUID) -> AnalysisReport? {
        _ = reportRevision[id]   // registers the dependency for SwiftUI
        if let r = libraryReports[id] { return r }
        if let r = reportCache[id] { return r }
        guard let data = try? Data(contentsOf: reportURL(id)), let r = try? ReportFormatter.decodeReport(data) else { return nil }
        if reportCache.count >= 4 { reportCache.removeAll() }     // long videos have large reports
        reportCache[id] = r
        return r
    }

    /// A picture for the session's card: the player hitting the best stroke. Kept as a small file.
    func thumbnail(for id: UUID) async -> CGImage? {
        if let image = thumbnails[id] { return image }
        guard let record = record(id) else { return nil }
        let file = thumbnailURL(id), video = videoURL(for: record), report = report(for: id), isKept = !isBuiltIn(id)
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            if let source = CGImageSourceCreateWithURL(file as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) { return image }
            let best = report?.strokes.max { $0.score < $1.score }
            let time = best?.contactTime ?? (report?.video.duration ?? record.duration ?? 2) / 2
            let crop = best.flatMap { report?.closeUp(of: $0, at: time, aspect: 16.0 / 9) }
            guard let image = await Stills.shared.image(video, at: time, crop: crop, size: report?.video.displaySize, longSide: 640) else { return nil }
            if isKept, report != nil, let out = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
                CGImageDestinationFinalize(out)
            }
            return image
        }.value
        // Before the results are there it is only a picture from the middle of the video.
        if report != nil { thumbnails[id] = image }
        return image
    }

    private func thumbnailURL(_ id: UUID) -> URL { activeFolder(id).appendingPathComponent("thumbnail.jpg") }

    private func forgetThumbnail(_ id: UUID) {
        // Without the video there would be no new one.
        guard hasVideo(id) else { return }
        thumbnails[id] = nil
        try? FileManager.default.removeItem(at: thumbnailURL(id))
    }

    // MARK: Keeping old results up to date

    /// Works out the results of sessions analyzed by an older version again, one after the other, from what was
    /// detected in the video back then. Settings, corrections and notes stay as they are.
    func updateOldResults() async {
        let version = AnalysisReport.currentVersion, soon = Set(videosToReadAgain.map(\.id))
        let old = sessions.filter { $0.status == .ready && ($0.reportVersion ?? 0) < version && $0.mayUpdate(to: version) && !soon.contains($0.id) }
        defer { evaluating = nil }
        for (i, record) in old.enumerated() {
            // With the video it takes a while: a closer look at every stroke belongs to it.
            evaluating = old.contains { !$0.isDemo && hasVideo($0.id) } ? (i, old.count) : nil
            await updateResults(record.id, version: version)
        }
    }

    /// Sessions whose video the app reads again by itself: those an older version looked at, as long as it doesn't take
    /// long. The others offer it.
    private var videosToReadAgain: [SessionRecord] {
        var left = 600.0        // seconds of video
        return sessions.filter { r in
            guard r.isScanOutdated, (r.rereadTries ?? 0) < 2, let duration = r.duration, duration <= left, !isBusy(r.id),
                  FileManager.default.fileExists(atPath: videoURL(for: r).path) else { return false }
            left -= duration
            return true
        }
    }

    /// Reads them again, one after the other. Settings, corrections and notes stay as they are; until the new results are
    /// there, and if it is cancelled, the earlier ones remain.
    func readOldVideosAgain() async {
        let old = videosToReadAgain.map(\.id)
        guard !old.isEmpty, rereading == nil else { return }
        defer { rereading = nil }
        for (i, id) in old.enumerated() {
            rereading = (i, old.count)
            guard var record = record(id), !isBusy(id) else { continue }
            // Written down first: should this ever crash the app, it isn't tried forever.
            record.rereadTries = (record.rereadTries ?? 0) + 1
            save(record)
            runFullAnalysis(id)
            while isBusy(id) { try? await Task.sleep(nanoseconds: 200_000_000) }
            if self.record(id)?.isScanOutdated == false { rereadCount += 1 }
        }
    }

    private func updateResults(_ id: UUID, version: Int) async {
        let scanFile = scanURL(id), reportFile = reportURL(id)
        guard var record = record(id), !isBusy(id), !updating.contains(id), record.mayUpdate(to: version),
              FileManager.default.fileExists(atPath: scanFile.path) else { return }
        // Written down first: should this ever crash the app, it isn't tried forever. (It may also just have been quit meanwhile.)
        record.updateTries = record.updateTried == version ? (record.updateTries ?? 1) + 1 : 1
        record.updateTried = version
        save(record)
        updating.insert(id)
        defer { updating.remove(id) }
        let chosen = record.settings, video = videoToLookAt(record)
        let result = await Task.detached(priority: .utility) { try? await Self.evaluate(scanFile, video: video, settings: chosen) }.value
        // Whatever the player did in the meantime comes first.
        guard let result, var now = self.record(id), !isBusy(id), now.settings == chosen, now.play == record.play,
              let data = try? ReportFormatter.jsonData(result.report, pretty: false),
              (try? data.write(to: reportFile, options: .atomic)) != nil else { return }
        now.settings = result.report.settings
        now.apply(result)
        reportCache[id] = result.report
        reportRevision[id, default: 0] += 1
        forgetThumbnail(id)
        save(now)
        updatedCount += 1
    }

    // MARK: Import

    /// Shows that a video is on its way while `work` fetches or copies it.
    func importing(_ work: () async -> Void) async {
        importsRunning += 1
        Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if importsRunning > 0 { showsImportProgress = true }
        }
        await work()
        importsRunning -= 1
        if importsRunning == 0 { showsImportProgress = false }
    }

    /// A video that was just picked: the missing one of a session, or a new one.
    func take(_ url: URL, for session: UUID?) async {
        if let session { await restoreVideo(session, from: url) } else { await stageImport(from: url) }
    }

    /// Copies the picked file to a staging area (the original may be security-scoped or temporary)
    /// and opens the setup sheet.
    func stageImport(from url: URL) async {
        await importing { await stage(url) }
    }

    private func stage(_ url: URL) async {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
        let staged = stagingRoot.appendingPathComponent("\(UUID().uuidString).\(ext)")
        let isInbox = Self.isInbox(url)
        do {
            // Away from the main thread: from a memory card this can take minutes.
            try await Task.detached(priority: .userInitiated) {
                if isInbox {
                    // A copy iOS made for this app when the video was shared to it: nobody else cleans it up.
                    try FileManager.default.moveItem(at: url, to: staged)
                } else {
                    try FileManager.default.copyItem(at: url, to: staged)
                }
            }.value
        } catch {
            try? FileManager.default.removeItem(at: staged)
            alertMessage = "Couldn't read the video: \(error.localizedDescription)"
            return
        }
        let info = try? await VideoFrameReader.info(for: staged)
        if info == nil {
            alertMessage = "This file doesn't look like a video that can be read."
            try? FileManager.default.removeItem(at: staged)
            return
        }
        var settings = AnalysisSettings()
        settings.playerHeightCm = profile.heightCm
        settings.handedness = profile.handedness
        settings.lensFieldOfViewDegrees = info?.fieldOfViewDegrees ?? profile.lens.fieldOfView
        // High-frame-rate clips: analyse up to 120 fps (plenty for swing timing).
        settings.maxAnalysisFPS = 120
        let model = importsRoleModel
        importsRoleModel = nil
        if let model {
            settings.playerHeightCm = model.usualHeight
            settings.handedness = .auto
        }
        pendingImport = PendingImport(stagedURL: staged, originalName: url.deletingPathExtension().lastPathComponent,
                                      info: info, settings: settings, roleModel: model)
    }

    /// Whether an angle is what an earlier version stored when nobody had chosen a lens. Those took phones to see wider than they do.
    nonisolated static func isOldDefaultLens(_ angle: Double, for video: VideoInfo?) -> Bool {
        if angle == 70 || angle == 65 { return true }
        guard let now = video?.fieldOfViewDegrees else { return false }
        let before = 2 * atan(0.92 / 0.82 * tan(now / 2 * .pi / 180)) * 180 / .pi
        return abs(angle - before) < 0.01
    }

    private static func isInbox(_ url: URL) -> Bool {
        #if os(iOS)
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return false }
        let inbox = documents.appendingPathComponent("Inbox", isDirectory: true).standardizedFileURL.path
        return url.standardizedFileURL.path.hasPrefix(inbox + "/")
        #else
        return false
        #endif
    }

    func discardPendingImport() {
        if let p = pendingImport { try? FileManager.default.removeItem(at: p.stagedURL) }
        pendingImport = nil
    }

    /// Creates the session and starts analysing it.
    func startAnalysis(_ pending: PendingImport, title: String? = nil) {
        pendingImport = nil
        let id = UUID()
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
            let name = "video." + (pending.stagedURL.pathExtension.isEmpty ? "mov" : pending.stagedURL.pathExtension)
            try fm.moveItem(at: pending.stagedURL, to: folder(for: id).appendingPathComponent(name))
            let name0 = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let record = SessionRecord(id: id, createdAt: Date(), title: name0.isEmpty ? pending.originalName : name0, videoFileName: name,
                                       pendingReview: pending.playOnly.map { PlayReview(options: $0) },
                                       settings: pending.settings, status: .analyzing, recordedAt: pending.info?.recordedAt,
                                       duration: pending.info?.duration, roleModel: pending.roleModel)
            save(record)
            selection = .session(id)
            runFullAnalysis(id)
        } catch {
            alertMessage = "Couldn't save the video: \(error.localizedDescription)"
        }
    }

    // MARK: Slow work

    private enum JobKey: Hashable { case analysis(UUID), export(UUID) }
    private struct Job { let token = UUID(); let stop: @Sendable () -> Void }

    /// Does slow work for a session away from the main thread, then hands the result over. `stop` ends it.
    /// Work of the same kind that was still going on for the session is stopped, and its result ignored.
    private func start<T: Sendable>(_ key: JobKey, _ work: @escaping @Sendable (@escaping AnalysisPipeline.ProgressHandler) async throws -> T,
                                    then: @escaping @MainActor (Result<T, Error>) -> Void) {
        jobs[key]?.stop()
        let awake = KeepAwake()
        let (messages, sender) = AsyncStream.makeStream(of: AnalysisProgress.self, bufferingPolicy: .bufferingNewest(1))
        let task = Task.detached(priority: .userInitiated) {
            defer { sender.finish() }
            return try await work { sender.yield($0) }
        }
        let job = Job { task.cancel() }
        jobs[key] = job
        Task {
            for await p in messages where jobs[key]?.token == job.token { show(p, for: key) }
            let result = await task.result
            awake.end()
            guard jobs[key]?.token == job.token else { return }
            jobs[key] = nil
            show(nil, for: key)
            then(result)
        }
    }

    private func show(_ p: AnalysisProgress?, for key: JobKey) {
        switch key {
        case .analysis(let id): progress[id] = p
        case .export(let id): exportProgress[id] = p?.fraction
        }
    }

    private static func wasCancelled(_ error: Error) -> Bool {
        if case TennisKitError.cancelled = error { return true }
        return error is CancellationError
    }

    // MARK: Analysis

    /// Results, and the version that looked at the video.
    struct Outcome: Sendable {
        var report: AnalysisReport
        var scanVersion: Int?
        var readingAgainHelps = false
    }

    /// The video of a session, if it is there and shows a real player.
    private func videoToLookAt(_ record: SessionRecord) -> URL? {
        !record.isDemo && Self.drawnPlayer == nil && hasVideo(record.id) ? videoURL(for: record) : nil
    }

    /// Works out the results from the detections saved in a file. What an earlier version didn't look for yet is taken from the video, and
    /// saved with them.
    private nonisolated static func evaluate(_ scanFile: URL, video: URL?, settings chosen: AnalysisSettings,
                                             progress: AnalysisPipeline.ProgressHandler? = nil) async throws -> Outcome {
        var scan = try JSONDecoder().decode(ScanResult.self, from: Data(contentsOf: scanFile)), settings = chosen
        if isOldDefaultLens(settings.lensFieldOfViewDegrees, for: scan.video) { settings.lensFieldOfViewDegrees = scan.video.fieldOfViewDegrees ?? LensAngle.mainCamera }
        scan.slowMotionFactor = settings.slowMotionFactor
        let report: AnalysisReport
        if let video {
            let before = (sounds: scan.sounds?.count, looks: scan.looks?.count)
            (scan, report) = try await AnalysisPipeline.complete(scan, url: video, settings: settings, progress: progress)
            if before.sounds != scan.sounds?.count || before.looks != scan.looks?.count { try? JSONEncoder().encode(scan).write(to: scanFile, options: .atomic) }
        } else { report = try AnalysisPipeline.analyze(scan: scan, settings: settings) }
        // Behind the net the ball is only looked for where the court is known.
        return Outcome(report: report, scanVersion: scan.version, readingAgainHelps: report.court != nil && scan.ballTracked && scan.faintBalls == nil)
    }

    #if DEBUG
    /// For the run through the app (`Snapshots.flow`): the body detector doesn't take a drawn player for a person.
    nonisolated(unsafe) static var drawnPlayer: PoseProvider?
    #else
    private static let drawnPlayer: PoseProvider? = nil
    #endif

    private func runFullAnalysis(_ id: UUID) {
        guard !isBuiltIn(id) else { return }
        guard var record = record(id) else { return }
        // The drawn player of a demo can only be followed with the help of the script that draws it.
        if record.isDemo { return runDemo(id) }
        guard hasVideo(id) else {
            alertMessage = "This needs the video, but the app’s copy is gone. " + (report(for: id) == nil ? "Delete the session and import the video again." : "Add it again first.")
            return
        }
        record.status = .analyzing
        record.errorMessage = nil
        save(record)
        let url = videoURL(for: record), chosen = record.settings
        let scanFile = scanURL(id), reportFile = reportURL(id)
        progress[id] = AnalysisProgress(stage: "Starting", fraction: 0)
        startedAt[id] = Date()
        start(.analysis(id)) { progress in
            var settings = chosen
            let info = try? await VideoFrameReader.info(for: url)
            if Self.isOldDefaultLens(settings.lensFieldOfViewDegrees, for: info) { settings.lensFieldOfViewDegrees = info?.fieldOfViewDegrees ?? LensAngle.mainCamera }
            let (scan, report) = try await AnalysisPipeline.run(url: url, settings: settings, poseProvider: Self.drawnPlayer, progress: progress)
            try Task.checkCancellation()
            try JSONEncoder().encode(scan).write(to: scanFile, options: .atomic)
            try ReportFormatter.jsonData(report, pretty: false).write(to: reportFile, options: .atomic)
            return Outcome(report: report, scanVersion: scan.version)
        } then: { [weak self] result in
            self?.finish(id, result)
        }
    }

    func saveReview(_ id: UUID, _ review: PlayReview) {
        guard var record = record(id), record.status == .review, record.pendingReview != review else { return }
        record.pendingReview = review
        save(record)
    }

    func useFullVideo(_ id: UUID) {
        guard var record = record(id), record.status == .review else { return }
        record.pendingReview = nil
        record.status = .ready
        save(record)
    }

    /// An earlier cut may have been made with an older detector. Always plan a new cut
    /// from the full recording, without changing the open session during review.
    func fullReportForPlay(_ record: SessionRecord) async throws -> AnalysisReport {
        let root = folder(for: record.id)
        if record.play == nil, let current = report(for: record.id), current.version >= AnalysisReport.currentVersion { return current }
        return try await Task.detached(priority: .userInitiated) {
            let old = try ReportFormatter.decodeReport(Data(contentsOf: root.appendingPathComponent("report.json")))
            if old.version >= AnalysisReport.currentVersion { return old }
            let scan = try JSONDecoder().decode(ScanResult.self, from: Data(contentsOf: root.appendingPathComponent("scan.json")))
            return try AnalysisPipeline.analyze(scan: scan, settings: old.settings)
        }.value
    }

    /// Reuse the full scan, but publish a separate movie, scan and report together.
    func analyzePlay(_ id: UUID, source original: AnalysisReport, review: PlayReview) {
        guard var record = record(id), !isBuiltIn(id), !record.isDemo, !isBusy(id),
              exportProgress[id] == nil, hasVideo(id), let timeline = review.timeline,
              timeline.duration == original.video.duration else { return }
        let cut = timeline.cut(smooth: review.options.smooth)
        guard !cut.parts.isEmpty, cut.duration < original.video.duration else { return }
        if record.pendingReview != nil { record.pendingReview = review }
        let previous = record.play
        let previousMovie = videoURL(for: record)
        let match = review.options.mode == .game ? previous?.match?.recut(
            from: previous?.review?.timeline?.cut(smooth: false).parts ?? [], to: cut.parts) : nil
        let edit = SessionRecord.Play(folder: UUID(), fullScanVersion: previous?.fullScanVersion ?? record.scanVersion,
                                      mode: review.options.mode, review: review, match: match)
        let folder = folder(for: id).appendingPathComponent(edit.folder.uuidString, isDirectory: true)
        let root = self.folder(for: id)
        let url = root.appendingPathComponent(record.videoFileName), originalScan = root.appendingPathComponent("scan.json")
        record.status = .analyzing
        save(record)
        progress[id] = AnalysisProgress(stage: "Joining rallies", fraction: 0)
        startedAt[id] = Date()
        start(.analysis(id)) { progress -> Outcome in
            let fm = FileManager.default
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            do {
                let movie = folder.appendingPathComponent("play.mov")
                try await cut.export(from: url, to: movie) {
                    progress(AnalysisProgress(stage: "Joining rallies", fraction: 0.8 * $0))
                }
                try Task.checkCancellation()
                progress(AnalysisProgress(stage: "Analyzing play only", fraction: 0.82))
                let info = try await VideoFrameReader.info(for: movie)
                let scan = try JSONDecoder().decode(ScanResult.self, from: Data(contentsOf: originalScan))
                let (kept, settings) = try cut.analysisInput(scan: scan, settings: original.settings, video: info)
                let report = try AnalysisPipeline.analyze(scan: kept, settings: settings)
                // A manually chosen rally is still useful for playback and movement even
                // when the stroke detector has no confident contacts in those frames.
                try Task.checkCancellation()
                progress(AnalysisProgress(stage: "Saving play only", fraction: 0.96))
                try JSONEncoder().encode(kept).write(to: folder.appendingPathComponent("scan.json"), options: .atomic)
                try ReportFormatter.jsonData(report, pretty: false).write(to: folder.appendingPathComponent("report.json"), options: .atomic)
                try Task.checkCancellation()
                return Outcome(report: report, scanVersion: kept.version)
            } catch {
                try? fm.removeItem(at: folder)
                throw error
            }
        } then: { [weak self] result in
            guard let self, var current = self.record(id) else { return }
            if case .success(let outcome) = result {
                current.pendingReview = nil
                current.play = edit
                current.status = .ready
                current.settings = outcome.report.settings
                current.apply(outcome)
                do {
                    try JSONEncoder.iso.encode(current).write(to: self.recordURL(id), options: .atomic)
                } catch {
                    try? FileManager.default.removeItem(at: folder)
                    self.finish(id, .failure(error))
                    return
                }
                self.save(current)
                if let previous {
                    Task { await Stills.shared.forget(previousMovie) }
                    try? FileManager.default.removeItem(at: root.appendingPathComponent(previous.folder.uuidString))
                }
            }
            self.finish(id, result)
        }
    }

    func restoreFullSession(_ id: UUID) {
        guard var record = record(id), let edit = record.play, !isBusy(id), exportProgress[id] == nil else { return }
        let movie = videoURL(for: record)
        let root = folder(for: id)
        do {
            let report = try ReportFormatter.decodeReport(Data(contentsOf: root.appendingPathComponent("report.json")))
            record.play = nil
            guard FileManager.default.fileExists(atPath: videoURL(for: record).path) else {
                throw TennisKitError.invalidInput("The full recording is missing.")
            }
            let outcome = Outcome(report: report, scanVersion: edit.fullScanVersion)
            record.settings = report.settings
            record.apply(outcome)
            // Commit the switch before removing the derived files.
            try JSONEncoder.iso.encode(record).write(to: recordURL(id), options: .atomic)
            withoutVideo.remove(id)
            save(record)
            finish(id, .success(outcome))
            if report.version < AnalysisReport.currentVersion {
                Task { await updateResults(id, version: AnalysisReport.currentVersion) }
            }
            Task { await Stills.shared.forget(movie) }
            try FileManager.default.removeItem(at: root.appendingPathComponent(edit.folder.uuidString))
        } catch { alertMessage = error.localizedDescription }
    }

    private func finish(_ id: UUID, _ result: Result<Outcome, Error>) {
        guard var record = record(id) else { return }
        switch result {
        case .success(let outcome):
            reportCache[id] = outcome.report
            reportRevision[id, default: 0] += 1
            forgetThumbnail(id)
            record.status = .ready
            record.errorMessage = nil
            record.settings = outcome.report.settings
            record.apply(outcome)
        case .failure(let error):
            let cancelled = Self.wasCancelled(error)
            if let earlier = report(for: id) {
                // The earlier results are still good.
                record.status = .ready
                record.errorMessage = nil
                record.settings = earlier.settings
                if !cancelled { alertMessage = "The new analysis didn't finish, so the earlier results were kept. \(error.localizedDescription)" }
            } else {
                record.status = .failed
                record.errorMessage = cancelled ? "Analysis cancelled." : error.localizedDescription
            }
        }
        if record.status == .ready, record.pendingReview != nil { record.status = .review }
        save(record)
    }

    func cancel(_ id: UUID) {
        jobs[.analysis(id)]?.stop()
        // Nor does the app start with it again by itself.
        if var record = record(id), record.rereadTries != nil { record.rereadTries = 2; save(record) }
    }
    func cancelExport(_ id: UUID) { jobs[.export(id)]?.stop() }
    func isBusy(_ id: UUID) -> Bool { progress[id] != nil }

    /// Re-runs only the fast analysis stage with new settings (falls back to a full run if the
    /// saved detections are missing or the change needs a new scan).
    func reanalyze(_ id: UUID, settings chosen: AnalysisSettings) {
        guard !isBuiltIn(id) else { return }
        guard var record = record(id) else { return }
        let old = record.settings, settings = chosen
        // What was detected depends on these; everything else only changes how it is interpreted.
        let needsScan = !record.isDemo && hasVideo(id) && (record.isScanOutdated || (settings.trackBall && !old.trackBall) || settings.maxAnalysisFPS != old.maxAnalysisFPS
            || settings.slowMotionFactor != old.slowMotionFactor
            || settings.playerHint != old.playerHint || settings.playerHintTime != old.playerHintTime)
        record.settings = settings
        save(record)
        let scanFile = scanURL(id), reportFile = reportURL(id)
        guard !needsScan, FileManager.default.fileExists(atPath: scanFile.path) else {
            runFullAnalysis(id)
            return
        }
        progress[id] = AnalysisProgress(stage: "Updating analysis", fraction: 0.5)
        let video = videoToLookAt(record)
        start(.analysis(id)) { progress in
            let outcome = try await Self.evaluate(scanFile, video: video, settings: settings, progress: progress)
            try Task.checkCancellation()
            try ReportFormatter.jsonData(outcome.report, pretty: false).write(to: reportFile, options: .atomic)
            return outcome
        } then: { [weak self] in self?.finish(id, $0) }
    }

    func retry(_ id: UUID) { runFullAnalysis(id) }

    /// Corrects one stroke's type (the analysis is re-run so scores use the right rubric).
    func setStrokeType(_ id: UUID, stroke: StrokeResult, to type: StrokeType) {
        guard var settings = record(id)?.settings else { return }
        settings.correctType(at: stroke.detectedTime ?? stroke.contactTime, to: type)
        reanalyze(id, settings: settings)
    }

    func rename(_ id: UUID, to title: String) {
        guard var r = record(id) else { return }
        r.title = title
        save(r)
    }

    func delete(_ id: UUID) {
        guard !isBuiltIn(id), let record = record(id) else { return }
        forget(id)
        try? FileManager.default.removeItem(at: folder(for: id))
        let video = videoURL(for: record)
        Task { await Stills.shared.forget(video) }
    }

    /// Takes a session off the list, and stops whatever is being done with it.
    private func forget(_ id: UUID) {
        for key in [JobKey.analysis(id), .export(id)] {
            jobs[key]?.stop()
            jobs[key] = nil
            show(nil, for: key)
        }
        reportCache[id] = nil
        thumbnails[id] = nil
        reportRevision[id] = nil
        withoutVideo.remove(id)
        sessions.removeAll { $0.id == id }
        if comparison.a?.session == id { comparison.a = nil }
        if comparison.b?.session == id { comparison.b = nil }
        if cameFrom == .session(id) { cameFrom = nil }
        if selection == .session(id) { selection = .home }
    }

    // MARK: Demo

    /// Draws and analyzes a simulated player, so that the app can be explored without a video.
    func createDemo(_ kind: DemoSession.Kind = .rally, view: CameraView) {
        let id = UUID()
        do {
            try FileManager.default.createDirectory(at: folder(for: id), withIntermediateDirectories: true)
        } catch {
            alertMessage = error.localizedDescription
            return
        }
        var settings = AnalysisSettings()
        settings.playerHeightCm = 180
        save(SessionRecord(id: id, createdAt: Date(), title: "\(kind == .serves ? "Serves" : "Rally"), \(view.shortName.lowercased())",
                           videoFileName: "video.mov", settings: settings, status: .analyzing, isDemo: true, demoView: view, demoKind: kind))
        selection = .session(id)
        runDemo(id)
    }

    /// Draws the demo video of a session (again) and analyses it.
    private func runDemo(_ id: UUID) {
        guard var record = record(id) else { return }
        withoutVideo.remove(id)
        record.status = .analyzing
        record.errorMessage = nil
        save(record)
        let view = record.demoView ?? record.cameraView ?? .back, kind = record.demoKind ?? .rally
        let url = videoURL(for: record), scanFile = scanURL(id), reportFile = reportURL(id)
        progress[id] = AnalysisProgress(stage: "Drawing the example video", fraction: 0)
        startedAt[id] = Date()
        start(.analysis(id)) { progress in
            let (scan, report) = try await DemoSession.generate(kind, view: view, to: url, progress: progress)
            try Task.checkCancellation()
            try JSONEncoder().encode(scan).write(to: scanFile, options: .atomic)
            try ReportFormatter.jsonData(report, pretty: false).write(to: reportFile, options: .atomic)
            return Outcome(report: report, scanVersion: scan.version)
        } then: { [weak self] in self?.finish(id, $0) }
    }

    // MARK: Export

    /// The report as a file (JSON) or the strokes as a table (CSV).
    func exportReport(_ id: UUID, json: Bool) {
        guard let record = record(id), let report = report(for: id) else { return }
        do {
            let file = try newExport(record.title.safeFileName, json ? .json : .commaSeparatedText)
            try (json ? ReportFormatter.jsonData(report) : Data(ReportFormatter.csv(report).utf8)).write(to: file.url, options: .atomic)
            offer(file)
        } catch {
            alertMessage = "Export failed: \(error.localizedDescription)"
        }
    }

    /// Writes a copy with the overlays selected in Share.
    func exportVideo(_ id: UUID, named suffix: String = "analysis", options: OverlayVideoExporter.Options = .init()) {
        guard let record = record(id), let report = report(for: id) else { return }
        let video = videoURL(for: record), file: ExportFile
        do { file = try newExport("\(record.title.safeFileName) \(suffix)", .quickTimeMovie) } catch {
            alertMessage = "Export failed: \(error.localizedDescription)"
            return
        }
        exportProgress[id] = 0
        // A saved, clean cut can be copied before Share finishes dismissing.
        // Leave room for that transition before presenting the preview sheet.
        let earliestPreview = ContinuousClock.now + .milliseconds(600)
        start(.export(id)) { progress in
            try await OverlayVideoExporter.export(videoURL: video, report: report, to: file.url, options: options) {
                progress(AnalysisProgress(stage: "Writing the video", fraction: $0))
            }
            if ContinuousClock.now < earliestPreview { try await Task.sleep(until: earliestPreview, clock: .continuous) }
        } then: { [weak self] result in
            switch result {
            case .success: self?.present(file)
            case .failure(let error):
                file.discard()
                if !Self.wasCancelled(error) { self?.alertMessage = "Export failed: \(error.localizedDescription)" }
            }
        }
    }

    /// A picture drawn by the app.
    func exportPicture(_ id: UUID, _ image: CGImage) {
        guard let record = record(id) else { return }
        do {
            let file = try newExport("\(record.title.safeFileName) summary", .png)
            guard let out = CGImageDestinationCreateWithURL(file.url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(out, image, nil)
            CGImageDestinationFinalize(out)
            present(file)
        } catch {
            alertMessage = "Export failed: \(error.localizedDescription)"
        }
    }

    /// Shows a finished clip or picture. If another one is still open, it makes room.
    private func present(_ file: ExportFile) {
        readyExport?.discard()
        readyExport = file
    }

    func closeReadyExport() {
        readyExport?.discard()
        readyExport = nil
    }

    private func newExport(_ name: String, _ type: UTType) throws -> ExportFile {
        let folder = exportRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return ExportFile(url: folder.appendingPathComponent(name).appendingPathExtension(for: type), name: name, type: type)
    }

    /// Opens the save dialog for a finished file (after the one that may be open).
    private func offer(_ file: ExportFile) {
        finishedExports.append(file)
        showsExport = true
    }

    /// The save dialog is done with its file: saved, failed or cancelled.
    func exportHandled(error: Error? = nil) {
        if let error { alertMessage = "Couldn't save the file: \(error.localizedDescription)" }
        guard !finishedExports.isEmpty else { return }
        finishedExports.removeFirst().discard()
        if !finishedExports.isEmpty { Task { showsExport = true } }
    }
}

/// A finished file, to be saved where the user wants it.
struct ExportFile: Transferable, Sendable, Identifiable {
    var id: URL { url }
    let url: URL
    let name: String
    let type: UTType

    /// Removes the app's own copy.
    func discard() { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { SentTransferredFile($0.url) }
        FileRepresentation(exportedContentType: .commaSeparatedText) { SentTransferredFile($0.url) }
        FileRepresentation(exportedContentType: .quickTimeMovie) { SentTransferredFile($0.url) }
        FileRepresentation(exportedContentType: .png) { SentTransferredFile($0.url) }
    }
}

/// Keeps the device working while a video is analysed: the screen of a phone stays on, and a Mac does not
/// slow the app down when its window is covered.
@MainActor
private final class KeepAwake {
    private static var running = 0
    private let activity: NSObjectProtocol

    init() {
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Analyzing a video")
        Self.running += 1
        Self.update()
    }

    func end() {
        ProcessInfo.processInfo.endActivity(activity)
        Self.running -= 1
        Self.update()
    }

    private static func update() {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = running > 0
        #endif
    }
}

private extension SessionRecord {
    mutating func apply(_ outcome: SessionStore.Outcome) {
        let report = outcome.report
        reportVersion = report.version
        scanVersion = outcome.scanVersion ?? 1
        readingAgainHelps = outcome.readingAgainHelps ? true : nil
        if (scanVersion ?? 1) >= ScanResult.currentVersion { rereadTries = nil }
        cameraView = report.cameraView
        duration = report.video.duration
        overallScore = report.strokes.isEmpty ? nil : report.summary.overallScore
        strokeCount = report.strokes.count
        byType = report.summary.byType
        maxHandSpeed = report.summary.maxHandSpeed
        distanceMeters = report.movement.distanceMeters
        topSpeed = report.movement.maxSpeed
        maxBallSpeed = report.summary.maxBallSpeed
        let focus = QualityScorer.workPoints(report.strokes, limit: 1).first
        focusType = focus?.type
        focusTip = focus?.tip
        focusDrill = focus?.drill?.title
    }
}

extension CameraView {
    /// For tight places.
    var shortName: String {
        switch self {
        case .auto: return "Automatic"
        case .back: return "From behind"
        case .sideBack: return "Side-back"
        case .side: return "From the side"
        case .sideFront: return "Side-front"
        case .front: return "From the front"
        }
    }
}

extension String {
    var safeFileName: String {
        let bad = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        return components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
    }
}

extension JSONEncoder {
    static let iso: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
}

extension JSONDecoder {
    static let iso: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
