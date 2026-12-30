#if DEBUG && os(macOS)
import SwiftUI
import AppKit
import Vision
import TennisKit

/// Takes clicks although its window isn't the active one.
private final class ClickableHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Behaves like the window in front, without taking the screen from whoever works at this Mac.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}

/// Development aid: draws the app's screens into PNG files, in windows outside the visible desktop.
///
///     TENNIS_DATA_DIR=/tmp/t TENNIS_SNAPSHOTS=/tmp/t/png .build/debug/TennisAnalyzer
///
/// Creates demo sessions in the (empty) data directory if there are none, so nothing real is touched.
@MainActor
enum Snapshots {
    static var folder: URL? {
        let env = ProcessInfo.processInfo.environment
        guard env["TENNIS_DATA_DIR"] != nil, let dir = env["TENNIS_SNAPSHOTS"] else { return nil }
        return URL(fileURLWithPath: dir, isDirectory: true)
    }

    static var flowVideo: URL? { ProcessInfo.processInfo.environment["TENNIS_FLOW"].map { URL(fileURLWithPath: $0) } }

    static func run(into folder: URL) async {
        actAsInFront()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let only = ProcessInfo.processInfo.environment["TENNIS_ONLY"].flatMap { $0.isEmpty ? nil : $0.split(separator: ",").map(String.init) }
        func wanted(_ name: String) -> Bool { only?.contains { name.hasPrefix($0) || $0.hasPrefix(name) } ?? true }
        func exactly(_ name: String) -> Bool { only?.contains { name.hasPrefix($0) } ?? true }

        let store = SessionStore()
        let wide = CGSize(width: 1320, height: 860), narrow = CGSize(width: 393, height: 852)
        /// Pages longer than the window, seen as a whole.
        func long(_ width: CGFloat, _ height: CGFloat) -> CGSize { CGSize(width: width, height: height) }
        if store.sessions.isEmpty {
            if wanted("welcome") {
                await shoot("welcome", size: wide, in: folder) { ContentView().environment(store) }
                await shoot("welcome-narrow", size: long(393, 2300), in: folder) { NavigationStack { HomeView() }.environment(store) }
            }
            for (kind, view) in [(DemoSession.Kind.rally, CameraView.back), (.rally, .side), (.serves, .back), (.serves, .side)] { store.createDemo(kind, view: view) }
            while store.sessions.contains(where: { store.isBusy($0.id) }) { try? await Task.sleep(nanoseconds: 200_000_000) }
        }
        if only?.contains("update") == true { return await update(store, into: folder) }
        if only?.contains("score-export") == true, let game = store.sessions.first(where: { $0.play?.isGame == true && $0.demoKind != nil }) {
            return await scoreExport(store, game, into: folder)
        }
        if only?.contains("scoreboard") == true, let game = store.sessions.first(where: { $0.play?.isGame == true }) {
            return await scoreboard(store, game, into: folder)
        }
        if let mine = only?.filter({ $0.hasPrefix("mine") }), !mine.isEmpty { return await own(store, mine, into: folder) }
        // Examples, or the same sessions passed off as the player's own.
        func isServes(_ r: SessionRecord) -> Bool { r.demoKind == .serves || (r.byType ?? []).allSatisfy { $0.type == .serve } }
        guard let serves = store.sessions.first(where: { isServes($0) && ($0.demoView ?? $0.cameraView) == .side }),
              let rally = store.sessions.first(where: { !isServes($0) && ($0.demoView ?? $0.cameraView) == .side }) else { return }

        if exactly("home") {
            store.selection = .home
            await shoot("home", size: wide, in: folder) { ContentView().environment(store) }
            await shoot("home-long", size: long(1100, 1800), in: folder) { HomeView().environment(store) }
            await shoot("home-narrow", size: long(393, 3000), in: folder) { NavigationStack { HomeView() }.environment(store) }
        }
        for record in store.sessions {
            let name = "\(record.demoKind == .serves ? "serves" : "rally")-\(record.demoView?.rawValue ?? "")"
            for t in DetailTab.allCases where t != .serve || record.demoKind == .serves {
                if exactly("session-\(name)-\(t.rawValue)") {
                    store.open(record.id, tab: t)
                    await shoot("session-\(name)-\(t.rawValue)", size: wide, in: folder) { ContentView().environment(store) }
                }
                if exactly("long-\(name)-\(t.rawValue)") {
                    store.requestedTab = t
                    await shoot("long-\(name)-\(t.rawValue)", size: long(1160, t == .serve ? 4600 : 2300), in: folder) { NavigationStack { SessionDetailView(id: record.id) }.environment(store) }
                }
                if exactly("narrow-\(name)-\(t.rawValue)") {
                    store.requestedTab = t
                    await shoot("narrow-\(name)-\(t.rawValue)", size: narrow, in: folder) { NavigationStack { SessionDetailView(id: record.id) }.environment(store) }
                }
                if exactly("scroll-\(name)-\(t.rawValue)") {
                    store.requestedTab = t
                    await shoot("scroll-\(name)-\(t.rawValue)", size: long(393, t == .serve ? 5600 : 3200), in: folder) { NavigationStack { SessionDetailView(id: record.id) }.environment(store) }
                }
            }
        }
        if wanted("compare") {
            store.comparison = StrokePair()
            store.selection = .compare
            if exactly("compare") { await shoot("compare", size: long(1320, 1500), in: folder) { ContentView().environment(store) } }
            if exactly("compare-narrow") { await shoot("compare-narrow", size: long(393, 1400), in: folder) { NavigationStack { CompareView() }.environment(store) } }
        }
        if wanted("share"), let report = store.report(for: serves.id) {
            for kind in [ShareSheet.Kind.clip, .picture] {
                await shoot("share-\(kind.rawValue)", size: CGSize(width: 620, height: 760), in: folder) { ShareSheet(record: serves, report: report, stroke: nil, kind: kind).environment(store) }
            }
            if let best = report.strokes.max(by: { $0.score < $1.score }) {
                let still = await Stills.shared.image(store.videoURL(for: serves), at: best.contactTime, crop: report.closeUp(of: best, at: best.contactTime, aspect: SummaryPicture.stillAspect), size: report.video.displaySize, longSide: 1200)
                if let image = SummaryPicture(record: serves, report: report, unit: .kmh, still: still).rendered() {
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("share-summary.png"))
                }
            }
        }
        if wanted("filming") {
            store.selection = .filming
            await shoot("filming", size: long(1320, 1500), in: folder) { ContentView().environment(store) }
            await shoot("filming-narrow", size: long(393, 2300), in: folder) { NavigationStack { FilmingGuideView() }.environment(store) }
        }
        if wanted("progress") {
            store.selection = .progress
            await shoot("progress", size: wide, in: folder) { ContentView().environment(store) }
            await shoot("progress-demos", size: CGSize(width: 900, height: 1250), in: folder) { ProgressOverviewView(includeDemos: true).environment(store) }
        }
        // Other shapes: a phone held sideways, and a video that was filmed upright.
        if wanted("shape"), let report = store.report(for: rally.id) {
            var upright = report
            upright.video.displayWidth = 720; upright.video.displayHeight = 1280
            for (name, size) in [("phone-sideways", CGSize(width: 852, height: 345)), ("phone", CGSize(width: 393, height: 700)), ("mac", CGSize(width: 1100, height: 760)), ("small-mac", CGSize(width: 760, height: 620))] {
                await shoot("shape-\(name)", size: size, in: folder) { NavigationStack { ReadySessionView(record: rally, report: report) }.environment(store) }
                await shoot("shape-\(name)-upright-video", size: size, in: folder) { NavigationStack { ReadySessionView(record: rally, report: upright) }.environment(store) }
            }
        }
        let info = try? await VideoFrameReader.info(for: store.videoURL(for: serves))
        let pending = PendingImport(stagedURL: store.videoURL(for: serves), originalName: "My serves", info: info, settings: AnalysisSettings())
        if exactly("import") { await shoot("import", size: CGSize(width: 600, height: 1000), in: folder) { ImportSetupView(pending: pending).environment(store) } }
        if exactly("import-narrow") {
            SheetSize.isFree = true
            await shoot("import-narrow", size: CGSize(width: 393, height: 1350), in: folder) { ImportSetupView(pending: pending).environment(store) }
            if let report = store.report(for: serves.id) {
                await shoot("share-narrow", size: CGSize(width: 393, height: 1250), in: folder) { ShareSheet(record: serves, report: report, stroke: nil, kind: .clip).environment(store) }
            }
            SheetSize.isFree = false
        }
        if exactly("ready") {
            // Closing the sheet removes the file together with its folder, so it gets one of its own.
            let own = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            let file = own.appendingPathComponent("clip.mov")
            try? FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: store.videoURL(for: serves), to: file)
            await shoot("ready", size: CGSize(width: 560, height: 620), in: folder) { ReadyExportView(file: ExportFile(url: file, name: "My serves, serve 2", type: .quickTimeMovie)).environment(store) }
            try? FileManager.default.removeItem(at: own)
        }
        if wanted("settings") { await shoot("settings", size: CGSize(width: 600, height: 1000), in: folder) { SessionSettingsView(record: rally).environment(store) } }
        if wanted("profile") { await shoot("profile", size: CGSize(width: 460, height: 520), in: folder) { ProfileForm().environment(store) } }
        if wanted("court") {
            await shoot("court", size: CGSize(width: 900, height: 680), in: folder) {
                CourtMarkupView(videoURL: store.videoURL(for: rally), info: info, settings: .constant(rally.settings), start: [])
            }
        }
        if wanted("analyzing") {
            var record = serves
            record.status = .analyzing
            await shoot("analyzing", size: CGSize(width: 900, height: 640), in: folder) { NavigationStack { AnalyzingView(record: record, progress: AnalysisProgress(stage: "Following the player", fraction: 0.42)) }.environment(store) }
            record.status = .failed
            record.errorMessage = "No player could be found in this video."
            await shoot("analyzing-failed", size: CGSize(width: 900, height: 500), in: folder) { NavigationStack { FailedView(record: record) }.environment(store) }
        }
    }

    /// Exercise Share on a saved Game fixture, including the real video writer.
    private static func scoreExport(_ store: SessionStore, _ game: SessionRecord, into folder: URL) async {
        guard let report = store.report(for: game.id) else { return }
        for name in ["score", "score-analysis", "clean", "analysis"] {
            Places.all = [:]
            await shoot("export-\(name)", size: CGSize(width: 590, height: 700), in: folder, before: { window in
                window.makeKey()
                var toggles: [String] = []
                if name == "clean" || name == "analysis" { toggles.append("export scoreboard") }
                if name == "score-analysis" || name == "analysis" { toggles.append("export analysis") }
                for toggle in toggles {
                    guard let frame = Places.all[toggle] else { return print("Missing \(toggle)") }
                    await click(window, CGPoint(x: frame.midX, y: frame.midY))
                }
                await key(window, "\r", 36)
            }) { ShareSheet(record: game, report: report, stroke: nil).environment(store) }
            while store.exportProgress[game.id] != nil { try? await Task.sleep(nanoseconds: 200_000_000) }
            guard let file = store.readyExport else { return print("EXPORT \(store.alertMessage ?? "No video")") }
            let copy = folder.appendingPathComponent("export-\(name).mov")
            do {
                if FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.removeItem(at: copy) }
                try FileManager.default.copyItem(at: file.url, to: copy)
                print("EXPORT \(file.name) → \(copy.lastPathComponent)")
            } catch { print("EXPORT \(error)") }
            store.closeReadyExport()
        }
    }

    /// Check both layouts of a Game cut. Point entry only runs on a demo fixture.
    private static func scoreboard(_ store: SessionStore, _ game: SessionRecord, into folder: URL) async {
        guard let report = store.report(for: game.id) else { return }
        let time = report.strokes.first?.contactTime ?? 0
        for (name, size) in [("wide", CGSize(width: 1160, height: 810)), ("narrow", CGSize(width: 393, height: 810))] {
            Places.all = [:]
            store.requestedTime = time
            await shoot("game-\(name)-restored", size: size, in: folder, before: { window in
                window.makeKey()
                await picture(of: window, "game-\(name)", in: folder)
                if game.isDemo, let frame = Places.all["point second"] {
                    await click(window, CGPoint(x: frame.midX, y: frame.midY))
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    let saved = SessionStore().record(game.id)?.play?.match
                    print("GAME \(name) saved results \(saved?.results.count ?? 0)")
                }
                // Toggle once in motion and once on the exact frame that was scored.
                if name == "wide" { await key(window, " ", 49) }
                for expected in [false, true] {
                    guard let frame = Places.all["analysis"] else { return print("Missing Analysis switch") }
                    await click(window, CGPoint(x: frame.maxX - 12, y: frame.midY))
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    print("GAME \(name) analysis \(store.showsAnalysis) expected \(expected), board \(Places.all["scoreboard"] != nil)")
                    if !expected { await picture(of: window, "game-\(name)-score", in: folder) }
                }
                if name == "wide" { await key(window, " ", 49) }
            }) { NavigationStack { SessionDetailView(id: game.id) }.environment(store) }
        }
        await shoot("scorecard", size: CGSize(width: 560, height: 760), in: folder) {
            MatchScorecard(card: game.play?.match ?? MatchCard(), calls: RallyCall.detect(in: report), report: report,
                           time: time, save: { _, _ in }).environment(store)
        }
    }

    /// The pages of any sessions there are: `mine:<title>:<tab>:<seconds>[:<width>x<height>]`, seconds from the start of the video.
    private static func own(_ store: SessionStore, _ names: [String], into folder: URL) async {
        await store.updateOldResults()
        await store.loadLibrary()
        for name in names {
            let p = name.split(separator: ":").map(String.init)
            // Other pages with these sessions: mine:page:<learn, home, compare, choose, storage…>:<second of the film>[:<size>[:<kind of stroke>]]
            if p.count >= 4, p[1] == "page" {
                let size = p.count > 4 ? p[4].split(separator: "x").compactMap { Double($0) } : [1100, 2600], box = CGSize(width: size[0], height: size[1])
                FilmCard.preview = Double(p[3]) ?? 0
                LearnView.preview = p.count > 5 ? StrokeType(rawValue: p[5]) : nil
                let file = "mine-page-" + p[2...].joined(separator: "-")
                store.comparison = StrokePair()
                switch p[2] {
                case "learn": await shoot(file, size: box, in: folder) { NavigationStack { LearnView() }.environment(store) }
                case "compare":
                    store.checkComparison()
                    if p.count > 5 { store.compareKind(StrokeType(rawValue: p[5])) }
                    await shoot(file, size: box, in: folder) { NavigationStack { CompareView() }.environment(store) }
                case "compare-marks": await compareMarks(store, box, into: folder)
                case "lines": await lines(store, box, into: folder)
                case "video-marks": await videoMarks(store, box, session: Int(p[3]) ?? 8, into: folder)
                case "choose":
                    store.checkComparison()
                    await shoot(file, size: box, in: folder) { VideoChooser(side: .b, current: store.comparison.b?.session, type: p.count > 5 ? StrokeType(rawValue: p[5]) : nil) { _ in }.environment(store) }
                case "clicks": await clicks(store, box, into: folder)
                case "sizes": await sizes(store, box, into: folder)
                case "back": await back(store, box, into: folder)
                case "phone-back": await phoneBack(store, into: folder)
                case "sheets": await sheets(store, box, into: folder)
                case "grips": await grips(store, box, into: folder)
                case "picture-clicks": await pictureClicks(store, into: folder)
                case "storage-flow": await storageFlow(store, box, into: folder)
                case "storage":
                    // The second number: how many are chosen.
                    let marked = Set(store.sessions.prefix(Int(p[3]) ?? 0).map(\.id))
                    await shoot(file, size: box, in: folder) { NavigationStack { StorageView(marked: marked) }.environment(store) }
                case "app-storage", "app-compare":
                    store.selection = p[2] == "app-storage" ? .storage : .compare
                    let wait = UInt64(p[3]) ?? 0
                    await shoot(file, size: box, in: folder, before: { _ in try? await Task.sleep(nanoseconds: wait * 1_000_000_000) }) { ContentView().environment(store) }
                default:
                    store.selection = p[2] == "app" ? .learn : .home
                    await shoot(file, size: box, in: folder) { ContentView().environment(store) }
                }
                continue
            }
            guard p.count >= 4, let record = (store.sessions + store.library).first(where: { $0.title.replacingOccurrences(of: " ", with: "") + String($0.strokeCount ?? 0) == p[1] || $0.title == p[1] }) else { print("not found: \(name)"); continue }
            if ["import", "mark"].contains(p[2]) { await setup(store, record, p, into: folder); continue }
            // Every measurement of a stroke, shown on the body: mine:<title>:marks:<stroke>[:<width of a picture>]
            if p[2] == "marks", let report = store.report(for: record.id), let stroke = report.strokes.first(where: { $0.id == Int(p[3]) }) {
                let width = p.count > 4 ? Double(p[4]) ?? 170 : 170
                for m in stroke.metrics { print("MARK \(p[1]) \(stroke.id) \(m.key.rawValue) \(m.text(height: report.heightMeters)) at \(m.sight.map { String(format: "%.3f (%+.2f s)", $0.time, $0.time - stroke.contactTime) } ?? "–")\(report.highlight(m.key, of: stroke) == nil ? " nothing to show" : "")") }
                let shown = stroke.metrics.filter { report.highlight($0.key, of: stroke) != nil }, columns = 7
                await shoot("mine-\(p[1])-marks-\(p[3])", size: CGSize(width: CGFloat(columns) * (width + 12) + 12, height: CGFloat((shown.count + columns - 1) / columns) * (width * 4 / 3 + 34) + 12), in: folder) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: 12, alignment: .top), count: columns), spacing: 10) {
                        ForEach(shown) { m in
                            VStack(alignment: .leading, spacing: 2) {
                                StrokeStill(report: report, videoURL: store.videoURL(for: record), stroke: stroke, time: 0, mark: m.key)
                                Text(m.name).font(.caption).lineLimit(1)
                            }
                        }
                    }
                    .padding(12)
                }
                continue
            }
            guard let tab = DetailTab(rawValue: p[2]), let time = Double(p[3]) else { print("not found: \(name) in \(store.sessions.map { $0.title.replacingOccurrences(of: " ", with: "") + String($0.strokeCount ?? 0) })"); continue }
            let size = p.count > 4 ? p[4].split(separator: "x").compactMap { Double($0) } : [1320, 860]
            store.requestedTab = tab; store.requestedTime = time
            await shoot("mine-\(p[1])-\(p[2])-\(p[3])\(p.count > 4 ? "-" + p[4] : "")", size: CGSize(width: size[0], height: size[1]), in: folder) {
                NavigationStack { SessionDetailView(id: record.id) }.environment(store)
            }
        }
    }

    /// The import sheet and the marking of the court with the video of a session: `mine:<title>:import:<0 or 1 = more options open>`,
    /// `mine:<title>:mark:<pixels the clicks are off>`.
    private static func setup(_ store: SessionStore, _ record: SessionRecord, _ p: [String], into folder: URL) async {
        let url = store.videoURL(for: record), info = try? await VideoFrameReader.info(for: url)
        let size = p.count > 4 ? p[4].split(separator: "x").compactMap { Double($0) } : p[2] == "import" ? [600, 1500] : [1000, 640]
        let name = "mine-\(p[1])-\(p[2])-\(p[3])\(p.count > 4 ? "-" + p[4] : "")", box = CGSize(width: size[0], height: size[1])
        SheetSize.isFree = true
        defer { SheetSize.isFree = false; ExpandableDefaults.isOpen = false }
        if p[2] == "import" {
            ExpandableDefaults.isOpen = p[3] == "1"
            var settings = AnalysisSettings()
            settings.playerHeightCm = 179
            settings.lensFieldOfViewDegrees = info?.fieldOfViewDegrees ?? LensAngle.mainCamera
            var pending = PendingImport(stagedURL: url, originalName: record.title, info: info, settings: settings)
            if p[3] == "model" { pending.roleModel = .djokovic; pending.settings.playerHeightCm = RoleModel.djokovic.usualHeight }
            return await shoot(name, size: box, in: folder, before: { _ in try? await Task.sleep(nanoseconds: 3_500_000_000) }) { ImportSetupView(pending: pending).environment(store) }
        }
        // Clicks where the found court says the points are, a little off.
        guard let info, let off = Double(p[3]) else { return }
        let survey = await CourtFinder.survey(url, info: info)
        guard let truth = survey.camera else { return print("no court in \(p[1])") }
        final class Kept { var settings = AnalysisSettings() }
        let kept = Kept()
        kept.settings.lensFieldOfViewDegrees = info.fieldOfViewDegrees ?? LensAngle.mainCamera
        let wanted = Array(truth.landmarksInPicture().sorted { $0.id < $1.id }.prefix(4))
        print("MARK \(p[1]): " + wanted.map { "\($0.landmark.name) (\(Int($0.spot.x)), \(Int($0.spot.y)))" }.joined(separator: "; "))
        await shoot(name, size: box, in: folder, before: { window in
            window.makeKey()
            print("window is key: \(window.isKeyWindow), parts: \(CourtMarkupView.frames)")
            for (i, m) in wanted.enumerated() {
                // The map: pick the point, if it isn't the one asked for.
                await click(window, MarkingMap.spot(of: m.landmark, in: CourtMarkupView.frames["map"] ?? .zero))
                let f = CourtMarkupView.frames["picture"] ?? .zero, k = f.width / info.displayWidth
                let sign = i % 2 == 0 ? 1.0 : -1
                await click(window, CGPoint(x: f.minX + (m.spot.x + sign * off) * k, y: f.minY + (m.spot.y - sign * off / 2) * k))
                if i == 1 { await picture(of: window, "\(name)-two", in: folder) }
            }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            defer { CourtMarkupView.done() }
            // A point dragged to a wrong place, and back.
            guard p.count > 5, let last = wanted.last else { return }
            let f = CourtMarkupView.frames["picture"] ?? .zero, k = f.width / info.displayWidth
            let right = CGPoint(x: f.minX + last.spot.x * k, y: f.minY + last.spot.y * k), wrong = CGPoint(x: right.x - 90, y: right.y + 60)
            await click(window, right, dragTo: wrong)
            try? await Task.sleep(nanoseconds: 800_000_000)
            await picture(of: window, "\(name)-wrong", in: folder)
            await click(window, wrong, dragTo: CGPoint(x: right.x + 1, y: right.y - 1))
            try? await Task.sleep(nanoseconds: 1_200_000_000)
        }) {
            CourtMarkupView(videoURL: url, info: info, settings: Binding(get: { kept.settings }, set: { kept.settings = $0 }), start: [], moves: survey.moves, startTime: survey.time)
        }
        print("MARKED \(p[1]): \(kept.settings.court?.marks.count ?? 0) points, at \(kept.settings.court?.time.map { String(format: "%.2f s", $0) } ?? "any time")")
        // What the analysis makes of these marks, of the clicks alone, and of the lines it finds by itself.
        guard let marked = kept.settings.court, let scan = try? JSONDecoder().decode(ScanResult.self, from: Data(contentsOf: url.deletingLastPathComponent().appendingPathComponent("scan.json"))) else { return }
        for (label, court) in [("marked", marked), ("clicks alone", CourtCalibration(marks: marked.marks)), ("found", nil)] as [(String, CourtCalibration?)] {
            var s = store.report(for: record.id)?.settings ?? kept.settings
            s.court = court
            guard let report = try? AnalysisPipeline.analyze(scan: scan, settings: s) else { print("MARKED \(label): no analysis"); continue }
            print("MARKED \(p[1]), \(label): " + report.strokes.map { "\($0.type.shortName) \($0.ballSpeed.map { "\(Int(($0 * 3.6).rounded()))" } ?? "–")\($0.ballSpeedIsRough == true ? " rough" : "")" }.joined(separator: ", "))
        }
    }

    /// Drags every grip with the mouse, double-clicks it, and prints what became of the sizes.
    private static func sizes(_ store: SessionStore, _ size: CGSize, into folder: URL) async {
        func say(_ s: String) { print("SIZES " + s) }
        store.layout = LayoutSizes()
        guard let session = store.sessions.max(by: { ($0.strokeCount ?? 0) < ($1.strokeCount ?? 0) }) else { return say("no session") }
        func chosen() -> String { AdjustablePart.allCases.compactMap { p in store.layout[p].map { "\(p.rawValue) \(String(format: "%.3f", $0))" } }.joined(separator: ", ") }
        /// Drags a grip, and says where it went and what is remembered.
        @MainActor func drag(_ window: NSWindow, _ grip: String, _ dx: CGFloat, _ dy: CGFloat, shot: String? = nil) async {
            guard let f = Places.all[grip] else { return say("no grip “\(grip)”: \(Places.all.keys.sorted())") }
            let from = CGPoint(x: f.midX, y: f.midY)
            await click(window, from, dragTo: CGPoint(x: from.x + dx, y: from.y + dy)); try? await Task.sleep(nanoseconds: 400_000_000)
            let g = Places.all[grip] ?? .zero
            say("“\(grip)” by (\(Int(dx)), \(Int(dy))): moved (\(Int(g.midX - f.midX)), \(Int(g.midY - f.midY))), now \(chosen()), details hidden \(store.hidesDetails)")
            if let shot { await picture(of: window, "sizes-\(shot)", in: folder) }
        }
        @MainActor func reset(_ window: NSWindow, _ grip: String) async {
            guard let f = Places.all[grip] else { return }
            await doubleClick(window, CGPoint(x: f.midX, y: f.midY)); try? await Task.sleep(nanoseconds: 400_000_000)
            say("“\(grip)” double-clicked: now \(chosen().isEmpty ? "usual" : chosen()), details hidden \(store.hidesDetails)")
        }
        store.requestedTab = .strokes
        await shoot("sizes-session", size: size, in: folder, before: { window in
            window.makeKey()
            await picture(of: window, "sizes-session-usual", in: folder)
            await drag(window, "the video horizontal", 120, 0, shot: "video-wider")
            await drag(window, "the video horizontal", 300, 0)
            await reset(window, "the video horizontal")
            await drag(window, "the video horizontal", -200, 0, shot: "video-narrower")
            await drag(window, "the video vertical", 0, 60)
            await drag(window, "the video vertical", 0, -80, shot: "moments-larger")
            await drag(window, "the video vertical", 0, 500, shot: "moments-gone")
            await reset(window, "the video vertical")
            await reset(window, "the video horizontal")
            await drag(window, "the video horizontal", 700, 0, shot: "details-gone")
            await drag(window, "the video horizontal", -500, 0, shot: "details-back")
            await reset(window, "the video horizontal")
            for kind in [SizeCommand.Kind.larger, .larger, .larger, .larger, .smaller, .smaller] {
                store.sizeCommand = SizeCommand(kind: kind); try? await Task.sleep(nanoseconds: 300_000_000)
                say("menu \(kind): \(chosen()), details hidden \(store.hidesDetails)")
            }
            store.layout = LayoutSizes()
        }) { NavigationStack { SessionDetailView(id: session.id) }.environment(store) }
        store.requestedTab = .strokes
        await shoot("sizes-phone", size: CGSize(width: 393, height: 852), in: folder, before: { window in
            window.makeKey()
            await drag(window, "the video vertical", 0, -60, shot: "phone-smaller")
            await drag(window, "the video vertical", 0, 200, shot: "phone-larger")
            await reset(window, "the video vertical")
            store.hidesDetails = true; try? await Task.sleep(nanoseconds: 400_000_000)
            await picture(of: window, "sizes-phone-alone", in: folder)
            store.hidesDetails = false; try? await Task.sleep(nanoseconds: 400_000_000)
        }) { NavigationStack { SessionDetailView(id: session.id) }.environment(store) }
        store.comparison = StrokePair(); store.checkComparison()
        await shoot("sizes-compare", size: size, in: folder, before: { window in
            window.makeKey()
            await drag(window, "the pictures vertical", 0, -200, shot: "compare-smaller")
            await drag(window, "the pictures vertical", 0, 90)
            await reset(window, "the pictures vertical")
            await drag(window, "the pictures vertical", 0, 150, shot: "compare-larger")
            // Now it is at the lower edge of the window.
            await scroll(window, CGPoint(x: size.width / 2, y: size.height / 2), by: -300); try? await Task.sleep(nanoseconds: 400_000_000)
            await reset(window, "the pictures vertical")
        }) { NavigationStack { CompareView() }.environment(store) }
        await shoot("sizes-learn", size: CGSize(width: size.width, height: 1500), in: folder, before: { window in
            window.makeKey()
            await drag(window, "the film vertical", 0, -200, shot: "film-smaller")
            await drag(window, "the film vertical", 0, 500, shot: "film-larger")
            await reset(window, "the film vertical")
            await drag(window, "the film vertical", 0, -300)
            await drag(window, "the pictures vertical", 0, 200, shot: "lesson-larger")
            await scroll(window, CGPoint(x: 20, y: size.height / 2), by: -400); try? await Task.sleep(nanoseconds: 400_000_000)
            await reset(window, "the pictures vertical")
        }) { NavigationStack { LearnView() }.environment(store) }
        store.layout = LayoutSizes()
        // Remembered after a restart.
        store.layout[.videoWidth] = 0.61
        say("after a restart: \(SessionStore().layout[.videoWidth].map { "\($0)" } ?? "forgotten")")
        store.layout = LayoutSizes()
    }

    /// Drags the grips of all drawings and pictures of a session, brings back their usual sizes, and clicks the button for a large video.
    private static func grips(_ store: SessionStore, _ size: CGSize, into folder: URL) async {
        func say(_ s: String) { print("GRIPS " + s) }
        guard let session = store.sessions.first(where: { ($0.strokeCount ?? 0) == 8 }) else { return say("no session") }
        store.layout = LayoutSizes()
        func chosen() -> String { AdjustablePart.allCases.compactMap { p in store.layout[p].map { "\(p.rawValue) \(String(format: "%.2f", $0))" } }.joined(separator: ", ") }
        @MainActor func tryAll(_ window: NSWindow, _ page: String, _ names: [String]) async {
            for name in names {
                // Into sight.
                for _ in 0..<12 {
                    guard let f = Places.all[name] else { break }
                    if f.midY > 90, f.midY < size.height - 160 { break }
                    await scroll(window, CGPoint(x: f.midX.clamped(to: 20...(size.width - 20)), y: size.height * 0.7), by: size.height * 0.45 - f.midY); try? await Task.sleep(nanoseconds: 350_000_000)
                }
                guard let f = Places.all[name] else { say("\(page): no “\(name)” in \(Places.all.keys.sorted())"); continue }
                let sideways = name.hasSuffix("horizontal"), from = CGPoint(x: f.midX, y: f.midY)
                await click(window, from, dragTo: CGPoint(x: from.x + (sideways ? 50 : 0), y: from.y + (sideways ? 0 : 70))); try? await Task.sleep(nanoseconds: 500_000_000)
                var g = Places.all[name] ?? .zero; let now = chosen(), moved = "(\(Int(g.midX - f.midX)), \(Int(g.midY - f.midY)))"
                await picture(of: window, "grips-\(page)-\(name.replacingOccurrences(of: " ", with: "-"))", in: folder)
                // At the end of a page the grip may have left the window.
                if g.midY > size.height - 10 { await scroll(window, CGPoint(x: g.midX, y: size.height * 0.7), by: -200); try? await Task.sleep(nanoseconds: 350_000_000); g = Places.all[name] ?? .zero }
                await doubleClick(window, CGPoint(x: g.midX, y: g.midY)); try? await Task.sleep(nanoseconds: 500_000_000)
                let h = Places.all[name] ?? .zero
                say("\(page), “\(name)”: dragged (\(sideways ? "50, 0" : "0, 70")), moved \(moved): \(now); double-clicked: (\(Int(h.midX - f.midX)), \(Int(h.midY - f.midY))) \(chosen().isEmpty ? "usual" : chosen())")
            }
        }
        for (tab, names) in [(DetailTab.strokes, ["the pictures horizontal"]), (.serve, ["grip toss", "grip landing"]), (.speed, ["grip speeds", "grip overTime", "grip landing"]), (.movement, ["grip court", "grip overTime"])] {
            Places.all = [:]
            store.requestedTab = tab
            await shoot("grips-\(tab.rawValue)", size: size, in: folder, before: { window in
                window.makeKey(); try? await Task.sleep(nanoseconds: 1_200_000_000)
                if tab == .strokes {
                    guard let f = Places.all["large video"] else { return say("no button for a large video") }
                    await click(window, CGPoint(x: f.midX, y: f.midY)); try? await Task.sleep(nanoseconds: 900_000_000)
                    let g = Places.all["large video"] ?? .zero
                    say("large video: details hidden \(store.hidesDetails), button moved (\(Int(g.midX - f.midX)), \(Int(g.midY - f.midY)))")
                    await picture(of: window, "grips-large-video", in: folder)
                    await click(window, CGPoint(x: g.midX, y: g.midY)); try? await Task.sleep(nanoseconds: 900_000_000)
                    let h = Places.all["large video"] ?? .zero
                    say("clicked again: details hidden \(store.hidesDetails), button back at its place \(abs(h.midX - f.midX) + abs(h.midY - f.midY) < 1)")
                }
                await tryAll(window, tab.rawValue, names)
            }) { NavigationStack { SessionDetailView(id: session.id) }.environment(store) }
        }
        Places.all = [:]
        await shoot("grips-progress", size: size, in: folder, before: { window in
            window.makeKey(); try? await Task.sleep(nanoseconds: 1_200_000_000)
            await tryAll(window, "progress", ["grip progress"])
        }) { NavigationStack { ProgressOverviewView(includeDemos: false) }.environment(store) }
        store.layout = LayoutSizes()
    }

    /// Opens the sheets of a session and of the app, and prints whether they can be made larger, like windows.
    private static func sheets(_ store: SessionStore, _ size: CGSize, into folder: URL) async {
        func say(_ s: String) { print("SHEETS " + s) }
        guard let session = store.sessions.first(where: { ($0.strokeCount ?? 0) == 8 }), let report = store.report(for: session.id) else { return say("no session") }
        let info = report.video
        @MainActor func look<V: View>(_ name: String, @ViewBuilder _ sheet: @escaping () -> V) async {
            await shoot("sheet-\(name)", size: size, in: folder, before: { window in
                window.makeKey(); try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let s = window.attachedSheet else { return say("\(name): no sheet") }
                func f(_ z: CGSize) -> String { "\(Int(min(99999, z.width)))x\(Int(min(99999, z.height)))" }
                say("\(name): \(f(s.frame.size)), can be resized \(s.styleMask.contains(.resizable)), from \(f(s.contentMinSize)) to \(f(s.contentMaxSize))")
                await picture(of: s, "sheet-\(name)-usual", in: folder)
                // As if a corner had been dragged.
                var g = s.frame; let larger = CGSize(width: size.width - 60, height: size.height - 80)
                g.origin.y -= larger.height - g.height; g.origin.x -= (larger.width - g.width) / 2; g.size = larger
                NotificationCenter.default.post(name: NSWindow.willStartLiveResizeNotification, object: s)
                s.setFrame(g, display: true); try? await Task.sleep(nanoseconds: 500_000_000)
                NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: s); try? await Task.sleep(nanoseconds: 900_000_000)
                say("\(name): made larger to \(f(s.frame.size)), not below \(f(s.contentMinSize)), remembered \(store.layout[sheet: name].map(f) ?? "nothing")")
                await picture(of: s, "sheet-\(name)-larger", in: folder)
            }) { Color.gray.frame(maxWidth: .infinity, maxHeight: .infinity).sheet(isPresented: .constant(true)) { sheet().environment(store) } }
            await shoot("sheet-\(name)-again", size: size, in: folder, before: { window in
                window.makeKey(); try? await Task.sleep(nanoseconds: 1_200_000_000)
                say("\(name): opened again \(window.attachedSheet.map { "\(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "no sheet")")
            }) { Color.gray.frame(maxWidth: .infinity, maxHeight: .infinity).sheet(isPresented: .constant(true)) { sheet().environment(store) } }
        }
        store.layout = LayoutSizes()
        defer { store.layout = LayoutSizes() }
        await look("settings") { SessionSettingsView(record: session) }
        await look("court") { CourtMarkupView(videoURL: store.videoURL(for: session), info: info, settings: .constant(session.settings), start: report.court?.bestLandmarks() ?? [], moves: report.motion != nil, startTime: report.fixedTime) }
        await look("player") { PlayerMarkupView(videoURL: store.videoURL(for: session), info: info, settings: .constant(session.settings)) }
        await look("share") { ShareSheet(record: session, report: report, stroke: nil, kind: .clip) }
        await look("import") { ImportSetupView(pending: PendingImport(stagedURL: store.videoURL(for: session), originalName: session.title, info: info, settings: session.settings)) }
    }

    /// Clicks numbers on the compare page, which have to appear on both bodies, and prints what can be read then.
    private static func compareMarks(_ store: SessionStore, _ size: CGSize, into folder: URL) async {
        store.comparison = StrokePair(); store.checkComparison()
        store.requestedMark = .kneeFlexion
        await shoot("compare-marks", size: size, in: folder, before: { window in
            window.makeKey()
            @MainActor func clocks() async -> String { await texts(in: window).map(\.text).filter { $0.hasSuffix("before") || $0.hasSuffix("after") || $0.hasSuffix("the hit") }.joined(separator: " ¦ ") }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            print("MARKS opened with the knee: \(await clocks()); videos at \(PairPlayback.latest?.places ?? "?") from the hit")
            await picture(of: window, "compare-marks-1-knee", in: folder)
            await scroll(window, CGPoint(x: size.width / 2, y: size.height - 60), by: -900); try? await Task.sleep(nanoseconds: 500_000_000)
            await picture(of: window, "compare-marks-2-table", in: folder)
            for name in ["Contact height", "Shoulder turn", "Backswing"] {
                guard let row = await texts(in: window).first(where: { $0.text.localizedCaseInsensitiveContains(name) && $0.frame.midY > 60 && $0.frame.midY < size.height - 20 && $0.frame.minX < size.width / 2 }) else { print("MARKS not in sight: \(name)"); continue }
                await click(window, CGPoint(x: row.frame.midX, y: row.frame.midY)); try? await Task.sleep(nanoseconds: 1_300_000_000)
                print("MARKS clicked “\(row.text)”: \(await clocks()); videos at \(PairPlayback.latest?.places ?? "?") from the hit")
                await picture(of: window, "compare-marks-3-\(name.replacingOccurrences(of: " ", with: "-"))", in: folder)
                break
            }
        }) { NavigationStack { CompareView() }.environment(store) }
    }

    /// Clicks lines that name a measurement, on the overview, the serve page and the page to learn from, and prints what is shown then.
    private static func lines(_ store: SessionStore, _ size: CGSize, into folder: URL) async {
        func say(_ s: String) { print("LINES " + s) }
        /// Clicks the first line whose place begins like this, scrolling down to it if need be. Beside the sidebar the places are a
        /// little off, so the words in the line say where it is.
        @MainActor func press(_ window: NSWindow, _ prefix: String, _ words: String, _ shot: String) async {
            func sought() -> (key: String, value: CGRect)? { Places.all.filter { $0.key.hasPrefix(prefix) }.min { $0.value.minY < $1.value.minY } }
            for _ in 0..<40 {
                guard let f = sought()?.value, f.maxY > size.height - 30 else { break }
                await scroll(window, CGPoint(x: f.midX, y: size.height / 2), by: -min(500, f.maxY - size.height * 0.6)); try? await Task.sleep(nanoseconds: 150_000_000)
            }
            guard let place = sought()?.value else { return say("no “\(prefix)”: \(Places.all.keys.sorted())") }
            await picture(of: window, "lines-\(shot)-before", in: folder)
            guard let (f, name) = await texts(in: window).filter({ $0.text.localizedCaseInsensitiveContains(words) && abs($0.frame.minX - place.minX) < 60 }).map({ ($0.frame, $0.text) }).min(by: { abs($0.0.midY - place.midY) < abs($1.0.midY - place.midY) }) else { return say("“\(words)” isn't in sight") }
            await click(window, CGPoint(x: f.midX, y: f.midY)); try? await Task.sleep(nanoseconds: 1_500_000_000)
            let words = await texts(in: window).filter { $0.frame.midX < size.width * 0.6 || size.width < 700 }.map(\.text)
            say("clicked “\(name)” at (\(Int(f.minX)), \(Int(f.midY))) → \(words.filter { t in ["before the hit", "after the hit", "°", " cm", "0:", " m"].contains { t.contains($0) } }.prefix(9).joined(separator: " ¦ "))")
            await picture(of: window, "lines-\(shot)-after", in: folder)
        }
        let session = store.sessions.first { !$0.isDemo && $0.strokeCount == 8 } ?? store.sessions.first { $0.demoKind == .rally }
        if let session {
            store.open(session.id, tab: .overview)
            await shoot("lines-overview", size: size, in: folder, before: { w in w.makeKey(); await press(w, "strength", "Shoulder turn", "1-overview") }) { ContentView().environment(store) }
        }
        if let serves = store.sessions.first(where: { $0.demoKind == .serves }) {
            store.open(serves.id, tab: .serve)
            await shoot("lines-serves", size: size, in: folder, before: { w in w.makeKey(); await press(w, "spread", "Toss height", "2-serves") }) { ContentView().environment(store) }
        }
        for (i, name) in ["Knee angle", "Contact height"].enumerated() {
            LearnView.preview = i == 0 ? .serve : .forehand
            store.selection = .learn
            await shoot("lines-learn", size: size, in: folder, before: { w in w.makeKey(); await press(w, "number " + name, name, "\(3 + i)-learn"); say("then: \(store.selection.map { "\($0)" } ?? "?"), \(PairPlayback.latest?.places ?? "no pair")") }) { ContentView().environment(store) }
        }
    }

    /// Clicks checks of a stroke, shows one on the video, plays on, goes back and takes it off again. `session`: how many strokes it has.
    private static func videoMarks(_ store: SessionStore, _ size: CGSize, session count: Int, into folder: URL) async {
        func say(_ s: String) { print("MARKS " + s) }
        guard let session = store.sessions.first(where: { $0.strokeCount == count }) else { return say("no session with \(count) strokes") }
        store.requestedTab = .strokes; store.requestedTime = nil
        await shoot("video-marks", size: size, in: folder, before: { window in
            window.makeKey()
            @MainActor func clock() async -> String { await texts(in: window).first { $0.text.contains("0:") && $0.frame.minX < 300 && $0.frame.midY < size.height * 0.7 }?.text ?? "no clock" }
            @MainActor func find(_ text: String) async -> [CGRect] { await texts(in: window).filter { $0.text.localizedCaseInsensitiveContains(text) && $0.frame.midY > 0 && $0.frame.midY < size.height }.map(\.frame).sorted { $0.minX < $1.minX } }
            @MainActor func press(_ text: String, last: Bool = true, off: CGFloat = 0, _ name: String? = nil) async {
                let all = await find(text)
                guard let f = last ? all.last : all.first else { return say("not in sight: \(text)") }
                await click(window, CGPoint(x: f.midX + off, y: f.midY)); try? await Task.sleep(nanoseconds: 1_000_000_000)
                say("clicked “\(text)”: \(await clock())")
                if let name { await picture(of: window, "video-marks-\(name)", in: folder) }
            }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            // Down to the checks at the moments of the stroke.
            for _ in 0..<12 where await find("Show on the Video").isEmpty {
                if let row = (await texts(in: window)).first(where: { $0.text.contains("Knee angle") && !$0.text.contains(":") && $0.frame.midY > 80 && $0.frame.midY < size.height - 260 && $0.frame.minX > size.width / 2 + 200 }) {
                    say("the check: \(row.text)")
                    await click(window, CGPoint(x: row.frame.midX, y: row.frame.midY)); try? await Task.sleep(nanoseconds: 1_000_000_000)
                    await picture(of: window, "video-marks-1-check", in: folder)
                    break
                }
                await scroll(window, CGPoint(x: size.width * 0.78, y: size.height / 2), by: -400); try? await Task.sleep(nanoseconds: 400_000_000)
            }
            await press("Show on the Video", "2-video")
            let marked = await clock()
            let chip = await find("Knee angle").first ?? .zero
            say("chip at \(Int(chip.minX)), \(Int(chip.minY))")
            await key(window, " ", 49); try? await Task.sleep(nanoseconds: 250_000_000)
            await picture(of: window, "video-marks-3-playing", in: folder)
            await key(window, " ", 49); try? await Task.sleep(nanoseconds: 700_000_000)
            say("played on: \(marked) → \(await clock())")
            await picture(of: window, "video-marks-4-later", in: folder)
            await click(window, CGPoint(x: chip.midX, y: chip.midY)); try? await Task.sleep(nanoseconds: 800_000_000)
            say("clicked the label on the video: \(await clock())")
            await click(window, CGPoint(x: chip.maxX + 24, y: chip.midY)); try? await Task.sleep(nanoseconds: 800_000_000)
            say("cross clicked: the name stands on the video \((await find("Knee angle")).contains { $0.midX < size.width / 2 } ? "still" : "no longer")")
        }) { NavigationStack { SessionDetailView(id: session.id) }.environment(store) }
    }

    /// Goes from a video to the comparison and back, in the whole app, and prints whether everything is where it was.
    private static func back(_ store: SessionStore, _ size: CGSize, into folder: URL) async {
        func say(_ s: String) { print("BACK " + s) }
        guard let session = store.sessions.first(where: { ($0.strokeCount ?? 0) == 8 }) ?? store.sessions.first(where: { ($0.strokeCount ?? 0) > 2 }) else { return say("no session") }
        store.layout = LayoutSizes()
        store.open(session.id, tab: .strokes)
        let label = { (p: StrokePair.Pick?) in store.compared(p).map { "\($0.record.title) \($0.name)" } ?? "nothing" }
        await shoot("back", size: size, in: folder, before: { window in
            window.makeKey()
            @MainActor func press(_ text: String, _ n: Int = 0, wait: UInt64 = 900) async {
                let found = await texts(in: window).filter { $0.text.localizedCaseInsensitiveContains(text) }.sorted { $0.frame.minX < $1.frame.minX }
                guard found.indices.contains(n) else { return say("not found: \(text)") }
                await click(window, CGPoint(x: found[n].frame.midX, y: found[n].frame.midY)); try? await Task.sleep(nanoseconds: wait * 1_000_000)
            }
            /// What can be read of the state of the page: the time, the speed, and everything written in the details.
            @MainActor func state() async -> (clock: String, words: [String]) {
                let all = await texts(in: window)
                return (all.first { $0.text.range(of: #"^\d:\d\d\.\d$"#, options: .regularExpression) != nil && $0.frame.midX < size.width * 0.6 }?.text ?? "none", all.filter { $0.frame.minX > size.width * 0.62 }.map(\.text))
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            // A stroke in the middle, slow motion, stopped somewhere, and the page scrolled down.
            await press("SV 2"); await press("Slow Motion", wait: 1700)
            await key(window, " ", 49); try? await Task.sleep(nanoseconds: 300_000_000)
            await scroll(window, CGPoint(x: size.width - 200, y: 600), by: -420); try? await Task.sleep(nanoseconds: 700_000_000)
            let before = await state()
            await picture(of: window, "back-1-before", in: folder)
            say("before: \(before.clock), \(before.words.count) texts: \(before.words.prefix(5).joined(separator: " ¦ "))")
            // To the comparison by the list at the side: the way back is there, too.
            await press("Compare", 0); try? await Task.sleep(nanoseconds: 1_200_000_000)
            say("on Compare: \(store.selection == .compare), came from the video: \(store.cameFrom == .session(session.id)), was at \(store.leftOff?.text ?? "?"), A \(label(store.comparison.a)), B \(label(store.comparison.b))")
            await picture(of: window, "back-2-compare", in: folder)
            // Other strokes, and play: with the key that also plays the video behind.
            await press("Best and weakest"); await press("Backhand")
            await key(window, " ", 49, wait: 1200)
            let hidden = await state()
            say("compared meanwhile: A \(label(store.comparison.a)), B \(label(store.comparison.b)), clock \(hidden.clock)")
            await press("Back to", 0); try? await Task.sleep(nanoseconds: 900_000_000)
            let after = await state()
            await picture(of: window, "back-3-after", in: folder)
            let same = Set(before.words).intersection(after.words).count
            say("back on the video: \(store.selection == .session(session.id)), \(before.clock) → \(after.clock), \(same) of \(before.words.count) texts the same")
            // With the button of a stroke, and back with the command.
            await scroll(window, CGPoint(x: size.width - 200, y: 600), by: 3000); try? await Task.sleep(nanoseconds: 500_000_000)
            await press("Compare", 1); try? await Task.sleep(nanoseconds: 1_000_000_000)
            say("with the button: \(store.selection == .compare), A \(label(store.comparison.a)), B \(label(store.comparison.b)), was at \(store.leftOff?.text ?? "?")")
            store.goBack(); try? await Task.sleep(nanoseconds: 700_000_000)
            say("back with the command: \(store.selection == .session(session.id)), clock \((await state()).clock)")
            // By the list at the side, and there the one that was being looked at.
            await press("Compare", 0); try? await Task.sleep(nanoseconds: 1_000_000_000)
            store.compareKind(.forehand); try? await Task.sleep(nanoseconds: 900_000_000)
            let bar = await texts(in: window).filter { $0.frame.midY < 60 && $0.frame.minX > 260 }.map(\.text)
            await press("Compare \(store.leftOff?.stroke.flatMap { store.compared($0)?.name } ?? "?")", 0, wait: 1200)
            say("bar at the top: \(bar.joined(separator: " ¦ ")); its button: A \(label(store.comparison.a)), B \(label(store.comparison.b))")
            await picture(of: window, "back-5-own", in: folder)
            store.goBack(); try? await Task.sleep(nanoseconds: 700_000_000)
            // The key must reach the video in front again.
            await key(window, " ", 49, wait: 900); await key(window, " ", 49, wait: 200)
            say("space on the video: clock \((await state()).clock)")
            // Elsewhere there is nothing to go back to, and a page that is opened again starts afresh.
            await press("Compare", 0); await press("Home", 0)
            say("from Compare to Home: way back \(store.cameFrom == nil ? "gone" : "still there")")
            await press("Compare", 0)
            say("Compare from Home: way back \(store.cameFrom == nil ? "none" : "there")")
            store.open(session.id, tab: .overview); try? await Task.sleep(nanoseconds: 1_200_000_000)
            say("opened again: clock \((await state()).clock), details \((await state()).words.prefix(6).joined(separator: " ¦ "))")
            // From the page to learn from somebody.
            store.selection = .learn; try? await Task.sleep(nanoseconds: 2_500_000_000)
            await scroll(window, CGPoint(x: size.width - 300, y: 600), by: -1150); try? await Task.sleep(nanoseconds: 1_500_000_000)
            let lesson = await texts(in: window).map(\.text)
            await press("Play Both"); try? await Task.sleep(nanoseconds: 900_000_000)
            say("from the lesson: \(store.selection == .compare), A \(label(store.comparison.a)), B \(label(store.comparison.b))")
            await picture(of: window, "back-4-lesson", in: folder)
            await press("Back to", 0)
            let again = await texts(in: window).map(\.text)
            say("back to the lesson: \(store.selection == .learn), \(Set(lesson).intersection(again).count) of \(lesson.count) texts the same; gone: \(Set(lesson).subtracting(again).joined(separator: " ¦ ")); new: \(Set(again).subtracting(lesson).joined(separator: " ¦ "))")
            // Deleted behind the comparison.
            store.open(session.id); try? await Task.sleep(nanoseconds: 800_000_000)
            await press("Compare", 0)
            say("way back before deleting: \(store.cameFromTitle ?? "none")")
        }) { ContentView().environment(store) }
    }

    /// The same with the pages as they lie on a phone.
    private static func phoneBack(_ store: SessionStore, into folder: URL) async {
        func say(_ s: String) { print("PHONE " + s) }
        let size = CGSize(width: 393, height: 852)
        guard let session = store.sessions.first(where: { ($0.strokeCount ?? 0) == 8 }) else { return say("no session") }
        store.layout = LayoutSizes(); store.selection = .home
        let label = { (p: StrokePair.Pick?) in store.compared(p).map { "\($0.record.title) \($0.name)" } ?? "nothing" }
        await shoot("phone-back", size: size, in: folder, before: { window in
            window.makeKey()
            @MainActor func press(_ text: String, last: Bool = false, wait: UInt64 = 1200) async {
                let found = await texts(in: window).filter { $0.text.localizedCaseInsensitiveContains(text) }.sorted { $0.frame.minY < $1.frame.minY }
                guard let f = last ? found.last : found.first else { return say("not found: \(text) in \((await texts(in: window)).map(\.text).joined(separator: " ¦ "))") }
                await click(window, CGPoint(x: f.frame.midX, y: f.frame.midY)); try? await Task.sleep(nanoseconds: wait * 1_000_000)
            }
            @MainActor func state() async -> (clock: String, words: [String]) {
                let all = await texts(in: window)
                return (all.first { $0.text.range(of: #"\d:\d\d\.\d"#, options: .regularExpression) != nil && $0.frame.minX < 230 }?.text ?? "none", all.filter { $0.frame.minY > 420 }.map(\.text))
            }
            store.open(session.id, tab: .strokes); try? await Task.sleep(nanoseconds: 1_800_000_000)
            await scroll(window, CGPoint(x: 200, y: 700), by: -330); try? await Task.sleep(nanoseconds: 700_000_000)
            await key(window, " ", 49); try? await Task.sleep(nanoseconds: 700_000_000); await key(window, " ", 49); try? await Task.sleep(nanoseconds: 500_000_000)
            let before = await state()
            await picture(of: window, "phone-back-1-before", in: folder)
            say("before: \(before.clock), \(before.words.count) texts: \(before.words.prefix(5).joined(separator: " ¦ "))")
            // To the comparison, like the button of a stroke does it.
            store.compareNext(to: .init(session: session.id, stroke: store.report(for: session.id)?.strokes.last?.id ?? 0)); store.selection = .compare
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            await picture(of: window, "phone-back-2-compare", in: folder)
            say("on Compare: A \(label(store.comparison.a)), B \(label(store.comparison.b)), was at \(store.leftOff?.text ?? "?"); at the top: \((await texts(in: window)).filter { $0.frame.midY < 130 }.map(\.text).joined(separator: " ¦ "))")
            await press("Back to", wait: 1800)
            let after = await state()
            await picture(of: window, "phone-back-3-after", in: folder)
            say("back on the video: \(store.selection == .session(session.id)), \(before.clock) → \(after.clock), \(Set(before.words).intersection(after.words).count) of \(before.words.count) texts the same")
        }) { PhoneRoot().environment(store) }
    }

    /// A key, sent to the window like one from the keyboard.
    private static func key(_ window: NSWindow, _ characters: String, _ code: UInt16, wait: UInt64 = 300) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                        characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) {
                if type == .keyDown, window.performKeyEquivalent(with: e) { continue }
                window.sendEvent(e)
            }
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        try? await Task.sleep(nanoseconds: wait * 1_000_000)
    }

    /// Turns the wheel over a place. Less than zero = down the page.
    private static func scroll(_ window: NSWindow, _ at: CGPoint, by amount: CGFloat) async {
        guard let host = window.contentView, let frame = Optional(host.bounds) else { return }
        func scroller(_ v: NSView) -> NSScrollView? {
            guard v.convert(v.bounds, to: host).contains(CGPoint(x: at.x, y: host.isFlipped ? at.y : frame.height - at.y)) else { return nil }
            for w in v.subviews.reversed() { if let found = scroller(w) { return found } }
            if let s = v as? NSScrollView, (s.documentView?.frame.height ?? 0) > s.contentView.bounds.height + 1 { return s }
            return nil
        }
        guard let s = scroller(host), let page = s.documentView else { return print("nothing to scroll at \(at)") }
        let most = max(0, page.frame.height - s.contentView.bounds.height)
        s.contentView.scroll(to: CGPoint(x: 0, y: min(most, max(0, s.contentView.bounds.origin.y - amount))))
        s.reflectScrolledClipView(s.contentView)
    }

    /// Two clicks in a row at the same place.
    private static func doubleClick(_ window: NSWindow, _ at: CGPoint) async {
        let h = window.contentView?.bounds.height ?? 0
        for n in 1...2 {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: CGPoint(x: at.x, y: h - at.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: type == .leftMouseUp ? 0 : 1) { window.sendEvent(e) }
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
        }
        try? await Task.sleep(nanoseconds: 120_000_000)
    }

    /// Chooses on the compare page with the mouse, and prints what came of it.
    private static func clicks(_ store: SessionStore, _ size: CGSize, into folder: URL) async {
        func say(_ s: String) { print("CLICKS " + s) }
        func state() -> String {
            func one(_ pick: StrokePair.Pick?) -> String { store.compared(pick).map { "\($0.record.title) (\($0.record.id.uuidString.prefix(4))) \($0.name)" } ?? "nothing" }
            return "\(store.comparison.type?.rawValue ?? "any") | A: \(one(store.comparison.a)) | B: \(one(store.comparison.b))"
        }
        store.comparison = StrokePair()
        await shoot("clicks", size: size, in: folder, before: { window in
            window.makeKey()
            /// Clicks on what is written there; `n`: the how-manieth from the left, if it is there several times.
            @MainActor func press(_ label: String, _ n: Int = 0, in w: NSWindow? = nil) async {
                let found = await texts(in: w ?? window).filter { $0.text.localizedCaseInsensitiveContains(label) }.sorted { $0.frame.minX < $1.frame.minX }
                guard found.indices.contains(n) else { return say("not found: \(label)") }
                await click(w ?? window, CGPoint(x: found[n].frame.midX, y: found[n].frame.midY))
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
            say("at first: " + state())
            for label in ["Serve", "Backhand", "Any stroke", "Forehand"] { await press(label); say("\(label): " + state()) }
            await press("Swap"); say("Swap: " + state())
            for label in ["Best and weakest", "First and latest", "You and"] { await press(label); say("\(label): " + state()) }
            for (n, side) in ["A", "B"].enumerated() {
                await press("Change", n)
                guard let list = NSApp.windows.first(where: { $0 !== window && $0.isVisible && $0.frame.width < 600 && $0.frame.width > 300 }) else { say("no list opened for \(side): \(NSApp.windows.map { "\($0.className) \($0.frame.size)" })"); continue }
                await picture(of: list, "clicks-list-\(side)", in: folder)
                say("list for \(side) (\(Int(list.frame.width)) × \(Int(list.frame.height))): " + (await texts(in: list)).map(\.text).joined(separator: " ¦ "))
                await press(side == "A" ? "28 s" : "16 s", in: list)
                say("chosen for \(side): " + state() + ", list still open: \(list.isVisible)")
            }
            await picture(of: window, "clicks-chosen", in: folder)
            await press("Serve"); say("Serve: " + state())
            for name in ["SV 1", "SV 2", "SV 1"] { await press(name); say("\(name) in A: " + state()) }
            // The other side's stroke, clicked here: the two change places.
            await press("Forehand"); say("Forehand: " + state())
            await press("Best and weakest"); say("Best and weakest: " + state())
            for name in ["FH 1", "FH 2"] { await press(name, 0); say("\(name), the first one from the left: " + state()) }
            for name in ["FH 1", "FH 2"] { await press(name, 1); say("\(name), the second one: " + state()) }
            await press("Finish"); say("a key moment clicked: " + state())
            // The arrows at the ends of a row of strokes that don't all fit (in a window 1320 wide).
            guard let tag = (await texts(in: window)).filter({ $0.text.contains("km/h") && $0.frame.minX < size.width / 2 }).min(by: { $0.frame.minY < $1.frame.minY }) else { return say("no strokes") }
            func row() async -> String { (await texts(in: window)).filter { $0.text.contains("H ") && abs($0.frame.midY - tag.frame.midY) < 20 && $0.frame.minX < size.width / 2 }.sorted { $0.frame.minX < $1.frame.minX }.map(\.text).joined(separator: " ") }
            say("row A: " + (await row()))
            for (name, x) in [("right", 630.0), ("right", 630), ("left", 144), ("left", 144)] {
                await click(window, CGPoint(x: x, y: tag.frame.midY)); try? await Task.sleep(nanoseconds: 700_000_000)
                say("arrow \(name): " + (await row()) + " | " + state())
                if x > 600 { await picture(of: window, "clicks-arrow", in: folder) }
            }
        }) { NavigationStack { CompareView() }.environment(store) }
    }

    /// Clicks on videos and pictures themselves, which don't take clicks: what they stand on has to.
    private static func pictureClicks(_ store: SessionStore, into folder: URL) async {
        func say(_ s: String) { print("PICTURES " + s) }
        guard let session = store.sessions.first(where: { ($0.strokeCount ?? 0) == 2 }) else { return say("no session with two strokes") }
        /// The time shown under a video.
        func clock(_ window: NSWindow, _ mark: String) async -> String { (await texts(in: window)).first { $0.text.contains(mark) }?.text ?? "none" }
        store.requestedTab = .overview; store.requestedTime = 1
        await shoot("clicks-session", size: CGSize(width: 1320, height: 860), in: folder, before: { window in
            window.makeKey()
            let still = await clock(window, "0:0")
            await click(window, CGPoint(x: 360, y: 180)); try? await Task.sleep(nanoseconds: 1_500_000_000)
            let running = await clock(window, "0:0"); try? await Task.sleep(nanoseconds: 700_000_000)
            let later = await clock(window, "0:0")
            await click(window, CGPoint(x: 360, y: 180)); try? await Task.sleep(nanoseconds: 300_000_000)
            let stopped = await clock(window, "0:0"); try? await Task.sleep(nanoseconds: 900_000_000)
            say("session, video clicked: \(still) → \(running) → \(later); clicked again: \(stopped) → \(await clock(window, "0:0"))")
            // The pictures of the key moments: above their names, which stand above "before", "after" or "the hit".
            let under = (await texts(in: window)).filter { $0.frame.midX < 650 && $0.frame.midY > 600 && ["before", "after", "the hit"].contains(where: $0.text.contains) }.sorted { $0.frame.minX < $1.frame.minX }
            for label in under {
                await click(window, CGPoint(x: label.frame.midX, y: label.frame.midY - 80)); try? await Task.sleep(nanoseconds: 700_000_000)
                say("picture “\(label.text)”: \(await clock(window, "0:0"))")
            }
        }) { NavigationStack { SessionDetailView(id: session.id) }.environment(store) }
        FilmCard.preview = 0
        await shoot("clicks-film", size: CGSize(width: 1320, height: 860), in: folder, before: { window in
            window.makeKey()
            let still = await clock(window, "4:14")
            await click(window, CGPoint(x: 660, y: 300)); try? await Task.sleep(nanoseconds: 2_500_000_000)
            let running = await clock(window, "4:14")
            await click(window, CGPoint(x: 660, y: 300)); try? await Task.sleep(nanoseconds: 300_000_000)
            let stopped = await clock(window, "4:14"); try? await Task.sleep(nanoseconds: 1_200_000_000)
            say("film clicked: \(still) → \(running); clicked again: \(stopped) → \(await clock(window, "4:14"))")
        }) { NavigationStack { LearnView() }.environment(store) }
        // The home page: the picture of a session, above its name, and buttons.
        store.selection = .home
        await shoot("clicks-home", size: CGSize(width: 1320, height: 860), in: folder, before: { window in
            window.makeKey()
            @MainActor func now() -> String { if case .session(let id)? = store.selection { return store.record(id)?.title ?? "?" } else { return "nothing" } }
            for label in ["IMG_1023", "IMG_1202", "Best session", "See How"] {
                store.selection = .home; try? await Task.sleep(nanoseconds: 900_000_000)
                guard let q = (await texts(in: window)).filter({ $0.text.contains(label) && $0.frame.minX > 260 }).max(by: { $0.frame.minY < $1.frame.minY }) else { say("no \(label)"); continue }
                await click(window, CGPoint(x: q.frame.midX, y: q.frame.midY - (label.hasPrefix("IMG") ? 60 : 0))); try? await Task.sleep(nanoseconds: 700_000_000)
                say("\(label) on the home page: \(now())")
            }
        }) { ContentView().environment(store) }
        store.selection = .storage
        await shoot("clicks-storage", size: CGSize(width: 1100, height: 900), in: folder, before: { window in
            window.makeKey()
            guard let name = (await texts(in: window)).first(where: { $0.text.contains("16 s") }) else { return say("no row") }
            await click(window, CGPoint(x: name.frame.minX - 50, y: name.frame.minY)); try? await Task.sleep(nanoseconds: 900_000_000)
            say("picture in Storage: " + ((await texts(in: window)).first { $0.text.contains("chosen") }?.text ?? "nothing chosen"))
        }) { NavigationStack { StorageView() }.environment(store) }
    }

    /// Removes videos, puts them back, and deletes sessions, in the app and behind its back. Only with a data folder made for it.
    private static func storageFlow(_ first: SessionStore, _ size: CGSize, into folder: URL) async {
        func say(_ s: String) { print("STORAGE " + s) }
        guard let test = ProcessInfo.processInfo.environment["TENNIS_DATA_DIR"], first.sessionsFolder.path.hasPrefix(URL(fileURLWithPath: test).path) else { return say("needs a test folder") }
        let fm = FileManager.default
        func known(_ store: SessionStore) async -> String {
            let u = await store.measureStorage()
            return "\(store.sessions.count) sessions, videos \(Format.size(u.videos)), results \(Format.size(u.results)), frees \(Format.size(u.sessions.values.reduce(0) { $0 + $1.freed })), strays \(Format.size(u.strays)), temporary \(Format.size(u.temporary)), app \(Format.size(u.app)), without video: "
                + store.withoutVideo.compactMap { store.record($0).map { "\($0.title) \($0.strokeCount ?? 0)" } }.joined(separator: ", ")
        }
        say("at first: " + (await known(first)))
        // The page, chosen from with the mouse; the question that comes up is only looked at.
        first.selection = .storage
        await shoot("flow-storage", size: size, in: folder, before: { window in
            @MainActor func press(_ label: String, _ n: Int = 0, dx: CGFloat = 0, in w: NSWindow? = nil) async {
                let found = await texts(in: w ?? window).filter { $0.text.localizedCaseInsensitiveContains(label) }.sorted { $0.frame.minY < $1.frame.minY }
                guard found.indices.contains(n) else { return say("not found: \(label)") }
                await click(w ?? window, CGPoint(x: found[n].frame.midX + dx, y: found[n].frame.midY))
                try? await Task.sleep(nanoseconds: 900_000_000)
            }
            await press("16 s"); await press("5 s ")
            say("bottom bar: " + (await texts(in: window)).filter { $0.frame.midY > size.height - 60 }.map(\.text).joined(separator: " ¦ "))
            for (label, answer) in [("Remove Video", "Cancel"), ("Delete", "Cancel"), ("Remove Video", "Remove 2"), ("Delete", "Delete All 2")] {
                let all = await texts(in: window).filter { $0.frame.midY > size.height - 60 && $0.text.contains(label) }
                guard let b = all.last else { say("no button \(label)"); continue }
                await click(window, CGPoint(x: b.frame.midX, y: b.frame.midY))
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard let sheet = window.attachedSheet else { say("no question after \(label)"); continue }
                say("asks: " + (await texts(in: sheet)).map(\.text).joined(separator: " ¦ "))
                await picture(of: sheet, "flow-question-\(label.prefix(3))-\(answer.prefix(3))", in: folder)
                // The system lets nobody press a destructive button with the mouse while the app isn't in front, and it isn't here.
                @MainActor func button(_ v: NSView?) -> NSButton? { (v as? NSButton).flatMap { $0.title.contains(answer) ? $0 : nil } ?? v?.subviews.lazy.compactMap { button($0) }.first }
                if let b = button(sheet.contentView) { b.performClick(nil) } else { say("no answer \(answer)") }
                try? await Task.sleep(nanoseconds: 700_000_000)
                say("answered \(answer), question closed: \(window.attachedSheet == nil), " + (await known(first)))
            }
            await press("Newest"); await press("Choose All")
            say("bottom bar: " + (await texts(in: window)).filter { $0.frame.midY > size.height - 60 }.map(\.text).joined(separator: " ¦ "))
        }) { NavigationStack { StorageView() }.environment(first) }

        // From here on with all of them again.
        guard let all = ProcessInfo.processInfo.environment["TENNIS_FLOW_COPY"].map({ URL(fileURLWithPath: $0) }), (try? fm.contentsOfDirectory(at: all, includingPropertiesForKeys: nil))?.isEmpty == false else { return say("no second copy") }
        for item in (try? fm.contentsOfDirectory(at: first.sessionsFolder, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: item) }
        for item in (try? fm.contentsOfDirectory(at: all, includingPropertiesForKeys: nil)) ?? [] { try? fm.copyItem(at: item, to: first.sessionsFolder.appendingPathComponent(item.lastPathComponent)) }
        let first = SessionStore()
        await first.loadLibrary()
        say("copied again: " + (await known(first)))
        // One video removed, its results kept.
        guard let long = first.sessions.first(where: { ($0.strokeCount ?? 0) == 8 }), let short = first.sessions.first(where: { ($0.strokeCount ?? 0) == 1 }), let third = first.sessions.first(where: { ($0.strokeCount ?? 0) == 4 }) else { return say("other sessions than expected") }
        first.checkComparison()
        first.compareVideo(long.id, on: .a)
        let video = first.videoURL(for: long), backup = fm.temporaryDirectory.appendingPathComponent("flow-original.mov"), wrong = fm.temporaryDirectory.appendingPathComponent("flow-other.mov")
        for (from, to) in [(video, backup), (first.videoURL(for: third), wrong)] { try? fm.removeItem(at: to); try? fm.copyItem(at: from, to: to) }
        await first.removeVideo(long.id)
        say("removed “\(long.title)” 8: file there \(fm.fileExists(atPath: video.path)), picture \((await first.thumbnail(for: long.id)) != nil), report \(first.report(for: long.id)?.strokes.count ?? 0) strokes, still compared \(first.compared(first.comparison.a) != nil), " + (await known(first)))
        await first.removeVideo(long.id)
        say("twice does nothing: \(first.alertMessage ?? "no message")")
        // After a restart.
        let store = SessionStore()
        await store.loadLibrary()
        say("after a restart: " + (await known(store)))
        for tab in ["overview", "strokes", "speed", "court"] {
            guard let t = DetailTab(rawValue: tab) else { say("no page \(tab)"); continue }
            store.requestedTab = t; store.requestedTime = 9.8
            await shoot("flow-session-\(tab)", size: CGSize(width: 1100, height: 900), in: folder) { NavigationStack { SessionDetailView(id: long.id) }.environment(store) }
        }
        store.requestedTab = .overview
        await shoot("flow-session-phone", size: CGSize(width: 393, height: 1500), in: folder) { NavigationStack { SessionDetailView(id: long.id) }.environment(store) }
        for (name, item, box) in [("home", SidebarItem.home, CGSize(width: 1320, height: 1300)), ("storage", .storage, CGSize(width: 1320, height: 1300)), ("learn", .learn, CGSize(width: 1320, height: 2600))] {
            store.selection = item
            await shoot("flow-\(name)", size: box, in: folder) { ContentView().environment(store) }
        }
        store.comparison = StrokePair(); store.checkComparison()
        await shoot("flow-choose", size: CGSize(width: 420, height: 560), in: folder) { VideoChooser(side: .a, current: store.comparison.a?.session, type: .forehand) { _ in }.environment(store) }
        if let report = store.report(for: long.id) {
            await shoot("flow-share", size: CGSize(width: 560, height: 700), in: folder) { ShareSheet(record: long, report: report, stroke: nil, kind: .clip).environment(store) }
        }
        await shoot("flow-settings", size: CGSize(width: 600, height: 1000), in: folder) { SessionSettingsView(record: long).environment(store) }
        // Reading it again isn't possible, changing a setting is.
        var settings = long.settings
        settings.playerHeightCm = (settings.playerHeightCm ?? 180) + 1
        store.reanalyze(long.id, settings: settings)
        for _ in 0..<100 where store.record(long.id)?.status == .analyzing || store.isBusy(long.id) { try? await Task.sleep(nanoseconds: 100_000_000) }
        say("another height without the video: status \(store.record(long.id)?.status.rawValue ?? "–"), \(store.report(for: long.id)?.strokes.count ?? 0) strokes, message: \(store.alertMessage ?? "none")")
        store.alertMessage = nil
        // The wrong file, then the right one.
        await store.restoreVideo(long.id, from: wrong)
        say("another file: \(store.alertMessage ?? "taken"), has video \(store.hasVideo(long.id))")
        store.alertMessage = nil
        await store.restoreVideo(long.id, from: backup)
        say("the right file: \(store.alertMessage ?? "taken"), has video \(store.hasVideo(long.id)), file there \(fm.fileExists(atPath: store.videoURL(for: long).path)), " + (await known(store)))
        // Deleted in the Finder: one video, one whole session; and something put there that isn't the app's.
        try? fm.removeItem(at: store.videoURL(for: short)); try? fm.removeItem(at: store.folder(for: third.id))
        let stray = store.sessionsFolder.appendingPathComponent("Something else", isDirectory: true)
        try? fm.createDirectory(at: stray, withIntermediateDirectories: true); try? Data(count: 3_000_000).write(to: stray.appendingPathComponent("file.bin"))
        store.comparison = StrokePair(a: store.bestPick(in: third.id, of: nil), b: store.bestPick(in: long.id, of: nil))
        say("after deleting in the Finder: " + (await known(store)) + ", third one still listed \(store.record(third.id) != nil), compared \(store.compared(store.comparison.a) != nil)")
        store.selection = .storage
        // Something left over from an import and from a clip, cleared with the button on the page. The sessions must stay.
        for name in ["TennisAnalyzerImports", "TennisAnalyzerExports"] {
            let left = URL(fileURLWithPath: test).appendingPathComponent("\(name)/left over", isDirectory: true)
            try? fm.createDirectory(at: left, withIntermediateDirectories: true); try? Data(count: 4_000_000).write(to: left.appendingPathComponent("clip.mov"))
        }
        say("with files left over: " + (await known(store)))
        await shoot("flow-storage-end", size: CGSize(width: 1100, height: 1500), in: folder, before: { window in
            for w in ["Clear"] {
                guard let b = await texts(in: window).first(where: { $0.text == w }) else { say("no button \(w)"); continue }
                await click(window, CGPoint(x: b.frame.midX, y: b.frame.midY))
                try? await Task.sleep(nanoseconds: 900_000_000)
            }
            say("cleared on the page: " + (await known(store)) + ", button gone: \(await texts(in: window).allSatisfy { $0.text != "Clear" })")
        }) { NavigationStack { StorageView() }.environment(store) }
        store.delete(short.id); store.delete(long.id)
        say("two deleted: " + (await known(store)))
        for r in store.sessions { store.delete(r.id) }
        say("all deleted: " + (await known(store)))
        store.selection = .storage
        await shoot("flow-storage-empty", size: CGSize(width: 1320, height: 900), in: folder) { ContentView().environment(store) }
        store.selection = .compare
        await shoot("flow-compare-empty", size: CGSize(width: 1320, height: 900), in: folder) { ContentView().environment(store) }
        try? fm.removeItem(at: backup); try? fm.removeItem(at: wrong)
    }

    /// Lets this program take itself for the one in front. Otherwise the system drops a click on anything that isn't a button:
    /// it only counts as the one that brings the window forward.
    private static func actAsInFront() {
        guard let m = class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.isActive)) else { return }
        method_setImplementation(m, imp_implementationWithBlock({ _ in true } as @convention(block) (AnyObject) -> Bool))
    }

    /// Everything that can be read in a window, and where, from its upper left corner.
    private static func texts(in window: NSWindow) async -> [(text: String, frame: CGRect)] {
        guard let host = window.contentView, let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return [] }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let image = rep.cgImage else { return [] }
        // A question has no background of its own, and black on nothing can't be read.
        let size = host.bounds.size, isDark = ProcessInfo.processInfo.environment["TENNIS_DARK"] != nil
        let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.setFillColor(CGColor(gray: isDark ? 0.1 : 0.95, alpha: 1))
        ctx?.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let image = ctx?.makeImage() else { return [] }
        return await Task.detached { () -> [(text: String, frame: CGRect)] in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: image).perform([request])
            return (request.results ?? []).compactMap { r in
                r.topCandidates(1).first.map { ($0.string, CGRect(x: r.boundingBox.minX * size.width, y: (1 - r.boundingBox.maxY) * size.height, width: r.boundingBox.width * size.width, height: r.boundingBox.height * size.height)) }
            }
        }.value
    }

    /// A click, sent to the window like one with the mouse. `at` counts from the upper left corner of its content.
    private static func click(_ window: NSWindow, _ at: CGPoint, dragTo: CGPoint? = nil) async {
        let h = window.contentView?.bounds.height ?? 0
        func send(_ type: NSEvent.EventType, _ q: CGPoint) async {
            if let e = NSEvent.mouseEvent(with: type, location: CGPoint(x: q.x, y: h - q.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) { window.sendEvent(e) }
            try? await Task.sleep(nanoseconds: 60_000_000)
        }
        if ProcessInfo.processInfo.environment["TENNIS_AX"] != nil, let host = window.contentView {
            let q = CGPoint(x: at.x, y: h - at.y), hit = host.superview?.hitTest(host.superview!.convert(q, from: nil))
            print("CLICK at \(at), content \(host.frame), flipped \(host.isFlipped), key \(window.isKeyWindow), active \(NSApp.isActive), hit \(hit.map { String(describing: type(of: $0)).prefix(80) } ?? "nothing"), takes first click \(hit?.acceptsFirstMouse(for: nil) ?? false)")
        }
        await send(.leftMouseDown, at)
        if let end = dragTo { for i in 1...5 { await send(.leftMouseDragged, CGPoint(x: at.x + (end.x - at.x) * Double(i) / 5, y: at.y + (end.y - at.y) * Double(i) / 5)) } }
        await send(.leftMouseUp, dragTo ?? at)
        try? await Task.sleep(nanoseconds: 120_000_000)
    }

    /// `TENNIS_WINDOW=1`: as the system composes this program's own window, with moving video and see-through parts.
    private static func composed(_ window: NSWindow) -> CGImage? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        // Only this window (8), without its frame (1), at full resolution (8).
        return unsafeBitCast(f, to: Capture.self)(.null, 8, UInt32(window.windowNumber), 1 | 8)?.takeRetainedValue()
    }

    private static func picture(of window: NSWindow, _ name: String, in folder: URL) async {
        if ProcessInfo.processInfo.environment["TENNIS_WINDOW"] != nil {
            guard let image = composed(window) else { return print("no picture of the window for \(name)") }
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
            return
        }
        guard let host = window.contentView, let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
    }

    /// Brings results of an earlier version up to date (`TENNIS_ONLY=update`, with such sessions in the data folder).
    private static func update(_ store: SessionStore, into folder: URL) async {
        func list(_ s: SessionStore) {
            for r in s.sessions {
                let kinds = (r.byType ?? []).map { "\($0.count) \($0.type.rawValue)" }.joined(separator: ", ")
                print("UPDATE \(r.title): version \(r.reportVersion ?? 0), score \(r.overallScore.map { String(Int($0.rounded())) } ?? "–"), \(kinds), top hand \(r.maxHandSpeed.map { String(format: "%.1f", $0) } ?? "–") m/s, running \(r.topSpeed.map { String(format: "%.1f", $0) } ?? "–") m/s, read again offered: \(r.isScanOutdated)")
            }
        }
        list(store)
        let start = Date()
        await store.updateOldResults()
        print(String(format: "UPDATE took %.2f s, %d updated", Date().timeIntervalSince(start), store.updatedCount))
        let reading = Task { let start = Date(); await store.readOldVideosAgain(); return Date().timeIntervalSince(start) }
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        if store.rereading != nil {
            store.selection = .home
            await shoot("update-reading", size: CGSize(width: 1320, height: 860), in: folder) { ContentView().environment(store) }
        }
        print(String(format: "UPDATE reading old videos again took %.1f s, %d read", await reading.value, store.rereadCount))
        list(store)
        let again = SessionStore()
        await again.updateOldResults()
        print("UPDATE after a restart: \(again.updatedCount) updated")
        store.selection = .home
        await shoot("update-home", size: CGSize(width: 1320, height: 860), in: folder) { ContentView().environment(store) }
        for (i, r) in store.sessions.enumerated() {
            store.open(r.id, tab: .overview)
            await shoot("update-session\(i)", size: CGSize(width: 1160, height: 1500), in: folder) { NavigationStack { SessionDetailView(id: r.id) }.environment(store) }
            guard (r.byType ?? []).contains(where: { $0.type == .serve }) else { continue }
            store.requestedTab = .serve
            await shoot("update-serve\(i)", size: CGSize(width: 1160, height: 3400), in: folder) { NavigationStack { SessionDetailView(id: r.id) }.environment(store) }
        }
    }

    /// Takes a video the whole way through the app (`TENNIS_FLOW=<video>`) and prints what happens. For a drawn
    /// video from `tennis-cli demo` say which one it is: `TENNIS_FLOW_FIGURE=serves-side`.
    static func flow(_ video: URL) async {
        let figure = (ProcessInfo.processInfo.environment["TENNIS_FLOW_FIGURE"] ?? "").split(separator: "-", maxSplits: 1).map(String.init)
        if figure.count == 2, let view = CameraView(rawValue: figure[1]) {
            SessionStore.drawnPlayer = SyntheticPoseProvider(player: SyntheticPlayer(scenario: figure[0] == "serves" ? .servePractice(view: view) : .demoRally(view: view)))
        }
        let store = SessionStore()
        func say(_ s: String) { print("FLOW " + s) }
        func settle(_ id: UUID, for seconds: Double = 90) async -> Double {
            let start = Date()
            while store.isBusy(id), Date().timeIntervalSince(start) < seconds { try? await Task.sleep(nanoseconds: 20_000_000) }
            return Date().timeIntervalSince(start)
        }
        func state(_ id: UUID) -> String {
            guard let r = store.record(id) else { return "no such session" }
            return "\(r.status) \(r.errorMessage ?? "") strokes \(r.strokeCount.map(String.init) ?? "–") score \(r.overallScore.map { String(Int($0)) } ?? "–")"
        }
        func start(_ title: String) async -> UUID? {
            await store.stageImport(from: video)
            guard let pending = store.pendingImport else { say("import failed: \(store.alertMessage ?? "?")"); return nil }
            store.startAnalysis(pending, title: title)
            guard case .session(let id)? = store.selection else { return nil }
            return id
        }

        // Something that is not a video.
        let fake = FileManager.default.temporaryDirectory.appendingPathComponent("not a video.mov")
        try? Data("hello".utf8).write(to: fake)
        await store.stageImport(from: fake)
        say("not a video: \(store.alertMessage ?? "accepted?!")"); store.alertMessage = nil
        try? FileManager.default.removeItem(at: fake)

        guard let first = await start("Cancelled") else { return }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        store.cancel(first)
        say(String(format: "cancel took %.2f s: ", await settle(first)) + state(first))

        guard let id = await start("Flow") else { return }
        say(String(format: "analysis took %.1f s: ", await settle(id)) + state(id))

        if var settings = store.record(id)?.settings {
            settings.playerHeightCm = 190
            store.reanalyze(id, settings: settings)
            say(String(format: "new height took %.2f s: ", await settle(id)) + state(id) + ", height in the report \(store.report(for: id)?.settings.playerHeightCm ?? 0)")
        }
        if let stroke = store.report(for: id)?.strokes.first {
            store.setStrokeType(id, stroke: stroke, to: stroke.type == .forehand ? .backhand : .forehand)
            _ = await settle(id)
            say("stroke \(stroke.type) corrected to: \(store.report(for: id)?.strokes.first?.type.rawValue ?? "–")")
        }
        store.retry(id)
        try? await Task.sleep(nanoseconds: 700_000_000)
        store.cancel(id)
        say(String(format: "new analysis cancelled after %.2f s, earlier results kept: ", await settle(id)) + state(id))

        func exported() async -> Double {
            let start = Date()
            while store.exportProgress[id] != nil { try? await Task.sleep(nanoseconds: 20_000_000) }
            return Date().timeIntervalSince(start)
        }
        func ready() -> String {
            guard let f = store.readyExport else { return "missing: \(store.alertMessage ?? "no message")" }
            let size = (try? FileManager.default.attributesOfItem(atPath: f.url.path)[.size] as? Int) ?? 0
            store.closeReadyExport()
            return "\(f.url.lastPathComponent), \(size / 1000) kB, removed afterwards: \(!FileManager.default.fileExists(atPath: f.url.path))"
        }
        store.exportVideo(id)
        try? await Task.sleep(nanoseconds: 500_000_000)
        store.cancelExport(id)
        say(String(format: "video cancelled after %.2f s, ready: ", await exported()) + "\(store.readyExport != nil), message: \(store.alertMessage ?? "none")")
        store.exportVideo(id)
        say(String(format: "whole video took %.1f s: ", await exported()) + ready())
        if let report = store.report(for: id) {
            store.exportVideo(id, named: "strokes", options: .strokesOnly(report.strokes, in: report))
            say(String(format: "only the strokes took %.1f s: ", await exported()) + ready())
        }
        if let report = store.report(for: id), let stroke = report.strokes.first, let record = store.record(id) {
            store.exportVideo(id, named: "clip", options: .clip(of: stroke, in: report))
            say(String(format: "clip took %.1f s: ", await exported()) + ready())
            if let image = SummaryPicture(record: record, report: report, unit: .kmh, still: nil).rendered() { store.exportPicture(id, image) }
            say("picture: " + ready())
        }
        store.exportReport(id, json: true); store.exportReport(id, json: false)
        for _ in 0..<2 {
            guard let f = store.finishedExports.first else { say("an export is missing: \(store.alertMessage ?? "no message")"); break }
            let size = (try? FileManager.default.attributesOfItem(atPath: f.url.path)[.size] as? Int) ?? 0
            store.exportHandled()
            say("export \(f.url.lastPathComponent): \(size / 1000) kB, removed afterwards: \(!FileManager.default.fileExists(atPath: f.url.path))")
        }
        let again = SessionStore()
        say("after a restart: \(again.sessions.map { "\($0.title) \($0.status)" }.sorted())")
        for s in store.sessions { store.delete(s.id) }
        say("after deleting: \(SessionStore().sessions.count) sessions, folders left: \(FileManager.default.fileExists(atPath: store.folder(for: id).path))")
    }

    private static func shoot<V: View>(_ name: String, size: CGSize, in folder: URL, before: ((NSWindow) async -> Void)? = nil, @ViewBuilder _ content: () -> V) async {
        let window = KeyWindow(contentRect: CGRect(x: -6000, y: 100, width: size.width, height: size.height),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: ProcessInfo.processInfo.environment["TENNIS_DARK"] == nil ? .aqua : .darkAqua)
        let host = ClickableHost(rootView: content().tint(Theme.accent).frame(width: size.width, height: size.height)
            .coordinateSpace(name: "window").background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = host
        window.orderFrontRegardless()
        // The system only composes what touches the screen: then a sliver of it is at the left edge.
        let isComposed = ProcessInfo.processInfo.environment["TENNIS_WINDOW"] != nil
        window.setFrameOrigin(CGPoint(x: isComposed ? 2 - size.width : -6000, y: 100))
        try? await Task.sleep(nanoseconds: 1_600_000_000)
        await before?(window)
        await picture(of: window, name, in: folder)
        window.orderOut(nil)
        window.contentView = nil
    }
}
#endif
