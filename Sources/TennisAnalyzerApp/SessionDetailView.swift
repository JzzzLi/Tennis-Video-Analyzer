import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import TennisKit

enum DetailTab: String, CaseIterable, Identifiable {
    case overview, serve, strokes, speed, movement
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: return "Overview"
        case .serve: return "Serve"
        case .strokes: return "Strokes"
        case .speed: return "Speed"
        case .movement: return "Movement"
        }
    }
}

/// What the parts of a session's page can ask for.
struct SessionActions {
    var videoURL = URL(fileURLWithPath: "/dev/null")
    /// False if it was removed to save space. Then everything is still there that was measured.
    var hasVideo = true
    /// Chooses a stroke and moves the video there.
    var select: @MainActor (StrokeResult) -> Void = { _ in }
    /// Stops the video at a moment.
    var show: @MainActor (Double) -> Void = { _ in }
    /// Shows on the body in the video what a measurement is about, at the moment in which it was made.
    var mark: @MainActor (StrokeResult, MetricKey) -> Void = { _, _ in }
    /// Plays a stroke over and over in slow motion.
    var play: @MainActor (StrokeResult) -> Void = { _ in }
    var open: @MainActor (DetailTab) -> Void = { _ in }
    var changeType: @MainActor (StrokeResult, StrokeType) -> Void = { _, _ in }
    var compare: @MainActor (StrokeResult) -> Void = { _ in }
    /// Opens the sharing options, for a certain stroke if given.
    var share: @MainActor (StrokeResult?) -> Void = { _ in }
    var openSettings: @MainActor () -> Void = {}
    var calibrate: @MainActor () -> Void = {}
    var setHeight: @MainActor (Double) -> Void = { _ in }
    /// The role model's stroke to show next to one of this kind; nil = there is none, or it is not wanted.
    var model: @MainActor (StrokeType) -> ModelStroke? = { _ in nil }
    var compareWithModel: @MainActor (StrokeResult, KeyMoment.Kind?, MetricKey?) -> Void = { _, _, _ in }
    /// The video comes with the app, and nothing about it can be changed.
    var isFixed = false
    /// Somebody else's strokes: advice for the player would be out of place.
    var isModel = false
}

private struct SessionActionsKey: EnvironmentKey { static let defaultValue = SessionActions() }

extension EnvironmentValues {
    var session: SessionActions {
        get { self[SessionActionsKey.self] }
        set { self[SessionActionsKey.self] = newValue }
    }
}

struct SessionDetailView: View {
    let id: UUID
    @Environment(SessionStore.self) private var store

    var body: some View {
        if let record = store.record(id) {
            switch record.status {
            case .analyzing:
                AnalyzingView(record: record, progress: store.progress[id])
            case .review:
                PlaySetupView(record: record).id(id)
            case .failed:
                FailedView(record: record)
            case .ready:
                if let report = store.report(for: id) {
                    ReadySessionView(record: record, report: report).id(store.hasVideo(id) ? record.play?.folder ?? id : nil)
                } else {
                    FailedView(record: record, overrideMessage: "The saved analysis could not be read. Run the analysis again.")
                }
            }
        }
    }
}

struct AnalyzingView: View {
    let record: SessionRecord
    let progress: AnalysisProgress?
    @Environment(SessionStore.self) private var store

    var body: some View {
        let fraction = progress?.fraction ?? 0
        VStack(spacing: 22) {
            ServeSequence()
                .frame(maxWidth: 440, maxHeight: 150)
                .padding(20)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.hero))
            VStack(spacing: 6) {
                Text(record.title).font(.title2.bold()).multilineTextAlignment(.center)
                Text(progress?.stage ?? "Starting…").foregroundStyle(.secondary)
            }
            VStack(spacing: 6) {
                ProgressView(value: fraction).progressViewStyle(.linear).tint(Theme.accent)
                HStack {
                    Text(Format.percent(fraction)).monospacedDigit()
                    Spacer()
                    if let timeLeft { Text(timeLeft) }
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 380)
            Text(record.isDemo ? "The app draws a player and then analyzes the drawing like any other video." : "Everything happens on this device. Long videos and high frame rates take a little while." + pauseNote)
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
            Button("Cancel") { store.cancel(record.id) }.buttonStyle(QuietButtonStyle())
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
        .navigationTitle(record.title)
    }

    private var pauseNote: String {
        #if os(iOS)
        return " It pauses while you use another app."
        #else
        return ""
        #endif
    }

    /// A rough estimate, once there is something to base it on.
    private var timeLeft: String? {
        guard let f = progress?.fraction, f > 0.06, f < 1, let start = store.startedAt[record.id] else { return nil }
        let elapsed = Date().timeIntervalSince(start)
        guard elapsed > 4 else { return nil }
        let left = elapsed * (1 - f) / f
        return left < 60 ? "less than a minute left" : "about \(Int((left / 60).rounded(.up))) min left"
    }
}

struct FailedView: View {
    let record: SessionRecord
    var overrideMessage: String? = nil
    @Environment(SessionStore.self) private var store
    @State private var showSettings = false

    var body: some View {
        ContentUnavailableView {
            Label("The analysis didn't finish", systemImage: "exclamationmark.triangle")
        } description: {
            Text(overrideMessage ?? record.errorMessage ?? "Something went wrong.")
        } actions: {
            HStack {
                Button("Settings…") { showSettings = true }.buttonStyle(QuietButtonStyle())
                Button("Try Again") { store.retry(record.id) }.buttonStyle(AccentButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
        .navigationTitle(record.title)
        .sheet(isPresented: $showSettings) {
            SessionSettingsView(record: record).environment(store)
        }
    }
}

/// A finished session: the video at one side (or on top), what was found at the other. The borders between them can be dragged.
struct ReadySessionView: View {
    let record: SessionRecord
    let report: AnalysisReport
    @Environment(SessionStore.self) private var store
    @Environment(\.isBehind) private var isBehind
    @State private var playback = PlaybackModel()
    /// Where the video stood when this page went out of sight.
    @State private var leftAt: Double?
    @State private var tab: DetailTab = .overview
    @State private var selectedStroke: Int?
    /// Contact time of the selected stroke: finds it again when a new analysis numbers the strokes differently.
    @State private var selectedTime: Double?
    @State private var settingsSheet: SettingsSheet?
    @State private var sharing: ShareRequest?
    @State private var restoringFull = false
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var namingModel = false
    @State private var modelName = ""
    @State private var removal: Removal?

    private enum SettingsSheet: String, Identifiable { case all, court, play, scorecard; var id: String { rawValue } }
    private struct ShareRequest: Identifiable { let id = UUID(); var stroke: Int? }

    private var selected: StrokeResult? { report.strokes.first { $0.id == selectedStroke } }
    private var tabs: [DetailTab] { DetailTab.allCases.filter { $0 != .serve || !report.serves.isEmpty } }
    private var isGame: Bool { record.play?.isGame == true }
    @State private var calls: [Int: RallyCall] = [:]

    private func editScorecard() {
        playback.pause()
        settingsSheet = .scorecard
    }

    private func saveScorecard(_ card: MatchCard) {
        if let cut = record.play?.folder { store.setMatch(record.id, cut: cut, card: card) }
    }

    var body: some View {
        GeometryReader { geo in
            Group { if isWide(geo.size) { sideBySide(geo.size) } else { stacked(geo.size) } }
                .onChange(of: store.sizeCommand) { _, new in if let new, !isBehind { obey(new, in: geo.size) } }
        }
        .background(Theme.canvas)
        .navigationTitle(isBehind ? CompareView.title : record.title + (record.play == nil ? "" : " · Play only"))
        .toolbar { if !isBehind { toolbarContent } }
        .onAppear(perform: start)
        .onDisappear {
            leave()
            leftAt = playback.time
            playback.unload()
        }
        .onChange(of: isBehind) { _, new in if new { leave() } }
        .onChange(of: store.showsAnalysis) { _, visible in
            // Keep the same player, time, speed, selection and layer preferences.
            if !visible {
                playback.loopRange = nil
                playback.parts = nil
            }
        }
        .onChange(of: report.createdAt, initial: true) { _, _ in
            if isGame { calls = record.rallyCalls(in: report) }
        }
        .onChange(of: report.createdAt) { _, _ in
            remember(report.strokes.min { abs($0.contactTime - (selectedTime ?? 0)) < abs($1.contactTime - (selectedTime ?? 0)) })
            if !tabs.contains(tab) { tab = .overview }
        }
        .environment(\.speedUnit, store.profile.unit)
        .environment(\.session, actions)
        .sheet(item: $settingsSheet) { sheet in
            switch sheet {
            case .scorecard:
                MatchScorecard(card: record.play?.match ?? .starting(with: calls), calls: calls, report: report,
                               time: playback.time) { card, target in
                    saveScorecard(card)
                    if let target {
                        playback.loopRange = nil
                        playback.parts = nil
                        playback.seek(to: target)
                    }
                }
            case .play:
                NavigationStack { PlaySetupView(record: record) }
                    .environment(store)
                    .sheetSize("reviewPlay", width: 510...690, height: 510...770)
            case .all: SessionSettingsView(record: record).environment(store)
            case .court:
                // What is marked counts at once.
                CourtMarkupView(videoURL: store.videoURL(for: record), info: report.video,
                                settings: Binding(get: { record.settings }, set: { store.reanalyze(record.id, settings: $0) }),
                                start: record.settings.court?.marks ?? report.court?.bestLandmarks() ?? [], moves: report.motion != nil,
                                startTime: record.settings.court?.time ?? report.fixedTime)
            }
        }
        .sheet(item: $sharing) { request in
            ShareSheet(record: record, report: report, stroke: request.stroke ?? selectedStroke,
                       kind: request.stroke == nil && record.play != nil ? .play : nil)
                .environment(store).environment(\.speedUnit, store.profile.unit)
        }
        .alert("Return to the full video?", isPresented: $restoringFull) {
            Button("Cancel", role: .cancel) {}
            Button("Restore Full Video", role: .destructive) { store.restoreFullSession(record.id) }
        } message: {
            Text("This restores the original analysis and removes the shorter copy, its analysis edits and any match scorecard. Your session notes stay.")
        }
        .alert("Rename session", isPresented: $renaming) {
            TextField("Name", text: $newTitle)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { if !newTitle.trimmingCharacters(in: .whitespaces).isEmpty { store.rename(record.id, to: newTitle) } }
        }
        .alert("Who is it?", isPresented: $namingModel) {
            TextField("Name", text: $modelName)
            Button("Cancel", role: .cancel) {}
            Button("OK") { store.setRoleModel(record.id, name: modelName) }
        } message: {
            Text("The video then belongs to somebody to learn from: it is shown on that page and doesn’t count as one of your sessions.")
        }
        .removalDialog($removal)
    }

    private func start() {
        playback.load(store.hasVideo(record.id) ? AVPlayerItem(url: store.videoURL(for: record)) : nil, duration: report.video.duration, frameRate: report.video.frameRate)
        // Back from somewhere else: everything is as it was, but for the video.
        if let leftAt { playback.seek(to: leftAt) } else { store.hidesDetails = false }
        if let wanted = store.requestedTab, tabs.contains(wanted) { tab = wanted }
        store.requestedTab = nil
        if selectedStroke == nil {
            // On the serve page the best serve: it shows how it should look.
            let first = tab == .serve ? report.serves.max { $0.score < $1.score } : report.strokes.first
            remember(first)
            if let first, !isGame || tab == .serve {
                playback.seek(to: tab == .serve ? first.moment(.trophy)?.time ?? first.startTime : max(0, first.startTime - 0.3))
            }
        }
        if let time = store.requestedTime {
            remember(report.strokes.min { abs($0.contactTime - time) < abs($1.contactTime - time) })
            playback.seek(to: time)
        }
        store.requestedTime = nil
        if let mark = store.requestedSight, let stroke = report.strokes.first(where: { $0.id == mark.stroke }), let time = report.sightTime(mark.key, of: stroke) {
            remember(stroke)
            playback.mark = mark
            playback.seek(to: time)
        }
        store.requestedSight = nil
    }

    /// The page goes out of sight, but stays as it is.
    private func leave() {
        playback.pause()
        store.leftOff = ([selected.map { "\($0.type.displayName) \(report.number(of: $0))" }, Format.clock(playback.time)].compactMap { $0 }.joined(separator: ", "),
                         selected.map { .init(session: record.id, stroke: $0.id) })
    }

    // MARK: Sizes

    /// What the video needs below it for its controls.
    private var controls: CGFloat { isGame ? 146 : 108 }
    /// Below this height the key moments would be too small to see anything.
    private static let leastStrip: CGFloat = 100

    /// Side by side in wide windows, and on a phone held sideways.
    private func isWide(_ size: CGSize) -> Bool { size.width >= 900 || (size.width >= 600 && size.width > 1.3 * size.height) }

    /// How wide the video's side is next to the details: as chosen, and what is possible.
    private func side(_ size: CGSize) -> (width: CGFloat, range: ClosedRange<CGFloat>) {
        let roomy = size.width >= 900, range: ClosedRange<CGFloat> = .sizes(roomy ? 360 : 240, size.width - (roomy ? 340 : 280))
        // A video filmed upright is limited by the height. Beside it there would only be black.
        let upright = (size.height - controls - 32) * report.video.displaySize.width / max(1, report.video.displaySize.height) + 40
        let usual = min(size.width * 0.56, size.width - (roomy ? 420 : 300), max(roomy ? 480 : 260, upright))
        return (range.fitting(store.layout[.videoWidth].map { $0 * size.width } ?? usual).rounded(), range)
    }

    /// How high the video is above the details: as chosen, and what is possible.
    private func top(_ size: CGSize) -> (height: CGFloat, range: ClosedRange<CGFloat>) {
        let range: ClosedRange<CGFloat> = .sizes(110, min(videoHeight(width: size.width - 16), size.height - controls - 160))
        return (range.fitting(store.layout[.videoHeight].map { $0 * size.height } ?? max(150, size.height * 0.40)).rounded(), range)
    }

    /// Nil = back to the usual size.
    private func setSide(_ new: CGFloat?, in size: CGSize) {
        let range = side(size).range
        // Dragged on towards the edge, the details are put away.
        let hides = new.map { $0 > (range.upperBound + size.width) / 2 } ?? false
        if hides != store.hidesDetails { store.hidesDetails = hides }
        if !hides { store.layout[.videoWidth] = new.map { range.fitting($0) / size.width } }
    }

    /// Larger or smaller, from the menu.
    private func obey(_ command: SizeCommand, in size: CGSize) {
        if isWide(size) {
            let (width, range) = side(size)
            if store.hidesDetails { if command.kind == .smaller { setSide(range.upperBound, in: size) } }
            // From the largest size next to the details there is one more step: without them.
            else { setSide(command.kind == .larger && width >= range.upperBound - 1 ? size.width : range.fitting(command.applied(to: width)), in: size) }
        } else {
            let (height, range) = top(size)
            if store.hidesDetails { store.hidesDetails = command.kind == .larger } else { store.layout[.videoHeight] = range.fitting(command.applied(to: height)) / size.height }
        }
    }

    private func sideBySide(_ size: CGSize) -> some View {
        let gap: CGFloat = size.width >= 900 ? 16 : 8, hides = store.hidesDetails, (width, range) = side(size)
        let left = hides ? size.width : width
        return HStack(alignment: .top, spacing: 0) {
            videoSide(CGSize(width: left - (hides ? 2 : 1.5) * gap, height: size.height - 2 * gap), isAlone: hides)
                .padding(.vertical, gap).padding(.leading, gap).padding(.trailing, hides ? gap : gap / 2)
                .frame(width: left)
            // Put away, they wait outside the window and come back as they were.
            panel.frame(width: size.width - width).disabled(hides).accessibilityHidden(hides)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .overlay(alignment: .leading) {
            ResizeGrip(axis: .horizontal, name: "the video", size: left, range: .sizes(range.lowerBound, size.width)) { setSide($0, in: size) }
                .offset(x: min(left + 2, size.width - 8) - 8)
        }
        .clipped()
    }

    /// The video stays in view while the details scroll.
    private func stacked(_ size: CGSize) -> some View {
        let hides = store.hidesDetails, (height, range) = top(size)
        let alone = max(110, min(videoHeight(width: size.width - 16), size.height - controls))
        return VStack(spacing: 0) {
            stage(videoHeight: hides ? alone : height, corner: 0, canGrow: hides || alone > 1.1 * height)
                .frame(height: hides ? size.height : nil)
                .background(Theme.stage)
            if !hides {
                ResizeGrip(axis: .vertical, name: "the video", size: height, range: range, thickness: 14) { store.layout[.videoHeight] = $0.map { $0 / size.height } }
            }
            panel.frame(height: hides ? max(0, size.height - height - controls) : nil).disabled(hides).accessibilityHidden(hides)
        }
        .frame(height: size.height, alignment: .top)
        .clipped()
    }

    // MARK: Video

    /// The video with everything that belongs to it; `size` is all the room there is.
    private func videoSide(_ size: CGSize, isAlone: Bool, corner: CGFloat = 16) -> some View {
        let wide = videoHeight(width: size.width - 16), gap: CGFloat = 16
        // What the video can have if nothing else is wanted, but for the grip below it.
        let room = max(120, size.height - controls - (isAlone ? 0 : gap)), range: ClosedRange<CGFloat> = .sizes(120, min(wide, room))
        // The key moments get what was chosen, else as much as goes well with the width.
        let usual = min(210, 34 + (size.width - 40) / 5.2 * 4 / 3), chosen = store.layout[.keyMoments].map { $0 * size.height }
        let strip = isAlone ? 0 : chosen ?? (size.height > controls + usual + 220 ? usual : 0)
        let height = range.fitting(room - strip).rounded(.down), rest = size.height - controls - gap - height
        return VStack(spacing: 0) {
            stage(videoHeight: height, corner: corner, canGrow: true)
            if let selected, store.showsAnalysis {
                ResizeGrip(axis: .vertical, name: "the video", size: height, range: range, thickness: gap) { new in
                    // Less than a little is nothing.
                    store.layout[.keyMoments] = new.map { room - $0 < Self.leastStrip ? 0 : (room - $0) / size.height }
                }
                .opacity(isAlone ? 0 : 1).disabled(isAlone)
                if rest >= Self.leastStrip { KeyMomentStrip(report: report, stroke: selected, room: CGSize(width: size.width, height: rest)) }
            }
            Spacer(minLength: 0)
        }
    }

    /// - Parameter canGrow: without the details there would be more room for the video.
    private func stage(videoHeight: CGFloat, corner: CGFloat, canGrow: Bool) -> some View {
        @Bindable var store = store
        let hasVideo = store.hasVideo(record.id)
        let match = isGame ? MatchTimeline(card: record.play?.match ?? .starting(with: calls), report: report, calls: calls) : nil
        return VStack(spacing: 8) {
            AnnotatedPlayer(report: report, playback: playback, showsAnalysis: store.showsAnalysis,
                            videoURL: hasVideo ? store.videoURL(for: record) : nil)
                .overlay {
                    if let match { MatchOverlay(match: match, playback: playback, edit: editScorecard) }
                }
                .overlay(alignment: .bottom) {
                    HStack(spacing: 0) {
                        if store.showsAnalysis && !isGame { MarkChip(report: report, playback: playback) }
                        Spacer(minLength: 0)
                        if canGrow { growButton }
                    }
                }
                .frame(height: videoHeight)
                .frame(maxWidth: .infinity)
            VStack(spacing: 6) {
                if let match {
                    if store.showsAnalysis && playback.mark != nil {
                        HStack {
                            MarkChip(report: report, playback: playback)
                            Spacer(minLength: 0)
                        }.frame(height: 32)
                    } else {
                        RallyScoreControls(match: match, playback: playback, edit: editScorecard, save: saveScorecard)
                    }
                }
                PlayerControls(report: report, playback: playback, selectedStroke: userSelection,
                               showsAnalysis: $store.showsAnalysis, hasVideo: hasVideo)
                StrokeTimeline(report: report, playback: playback, selectedStroke: userSelection, showsAnalysis: store.showsAnalysis)
            }
            .padding(.horizontal, 8)
            if let busy = store.progress[record.id] {
                ProgressView(value: busy.fraction) { Text(busy.stage).font(.caption) }.padding(.horizontal, 8)
            }
            if let fraction = store.exportProgress[record.id] {
                HStack(spacing: 12) {
                    ProgressView(value: fraction) { Text("Writing the video").font(.caption) }
                    Button("Cancel") { store.cancelExport(record.id) }.buttonStyle(QuietButtonStyle())
                }
                .padding(.horizontal, 8)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: corner, style: .continuous).fill(Theme.stage))
        .environment(\.colorScheme, .dark)
    }

    /// Gives the video the whole window, and the details their place back.
    private var growButton: some View {
        let hides = store.hidesDetails, name = hides ? "Show the details" : "Large video"
        return Button { store.hidesDetails.toggle() } label: {
            Image(systemName: hides ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                .frame(width: 30, height: 30).background(Circle().fill(.black.opacity(0.55))).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .findable("large video")
        .padding(8)
        .help(name)
        .accessibilityLabel(name)
    }

    /// Height of the video at a given width.
    private func videoHeight(width: CGFloat) -> CGFloat {
        width * report.video.displaySize.height / max(1, report.video.displaySize.width)
    }

    // MARK: Details

    private var panel: some View {
        VStack(spacing: 0) {
            ChoiceBar(choices: tabs.map { ($0, $0.title) }, selection: $tab)
                .padding(.horizontal, 12).padding(.vertical, 10)
            ScrollingPage {
                VStack(alignment: .leading, spacing: 14) { tabContent }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 24)
            }
            .id(tab)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var tabContent: some View {
        switch tab {
        case .overview: OverviewTab(record: record, report: report)
        case .serve: ServeTab(report: report, selected: report.serves.first { $0.id == selectedStroke } ?? report.serves.first)
        case .strokes: StrokesTab(report: report, selected: selected)
        case .speed: SpeedTab(report: report, playback: playback, selected: selectedStroke)
        case .movement: MovementTab(report: report, playback: playback)
        }
    }

    // MARK: Actions

    private var actions: SessionActions {
        SessionActions(
            videoURL: store.videoURL(for: record),
            hasVideo: store.hasVideo(record.id),
            select: { stroke in userSelection.wrappedValue = stroke.id; show(max(0, stroke.startTime - 0.3)) },
            show: show,
            mark: { stroke, key in
                guard let time = report.sightTime(key, of: stroke) else { return }
                if stroke.id != selectedStroke || tab == .overview { userSelection.wrappedValue = stroke.id }
                playback.mark = BodyMark(stroke: stroke.id, key: key)
                show(time)
            },
            play: { stroke in
                userSelection.wrappedValue = stroke.id
                playback.loop(report.range(of: stroke), rate: report.settings.slowMotionFactor > 1 ? 1 : 0.25)
            },
            open: { tab = tabs.contains($0) ? $0 : .overview },
            changeType: { store.setStrokeType(record.id, stroke: $0, to: $1) },
            compare: { stroke in
                store.compareNext(to: .init(session: record.id, stroke: stroke.id))
                store.selection = .compare
            },
            share: { sharing = ShareRequest(stroke: $0?.id) },
            openSettings: { settingsSheet = .all },
            calibrate: {
                if store.hasVideo(record.id) { settingsSheet = .court } else { store.alertMessage = "The court is marked in a picture of the video, but the video was removed. Add it again first." }
            },
            setHeight: { cm in
                var settings = record.settings
                settings.playerHeightCm = cm
                if record.roleModel == nil { store.profile.heightCm = cm }
                store.reanalyze(record.id, settings: settings)
            },
            model: { record.roleModel == nil && store.profile.showsModel ?? true ? store.model(for: $0, view: report.cameraView) : nil },
            compareWithModel: { store.compareWithModel($0, of: record.id, view: report.cameraView, at: $1, showing: $2) },
            isFixed: store.isBuiltIn(record.id),
            isModel: record.roleModel != nil)
    }

    /// A selection made by the player, which also brings up the stroke's details.
    private var userSelection: Binding<Int?> {
        Binding(get: { selectedStroke }, set: { id in
            let stroke = report.strokes.first { $0.id == id }
            remember(stroke)
            guard let stroke else { return }
            if tab == .overview { tab = stroke.type == .serve ? .serve : .strokes }
            if tab == .serve, stroke.type != .serve { tab = .strokes }
        })
    }

    private func remember(_ stroke: StrokeResult?) {
        selectedStroke = stroke?.id
        selectedTime = stroke?.contactTime
        if playback.mark?.stroke != stroke?.id { playback.mark = nil }
    }

    private func show(_ time: Double) {
        playback.pause()
        playback.seek(to: time)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if !store.isBuiltIn(record.id) { buttons }
            #if os(macOS)
            Button { store.hidesDetails.toggle() } label: { Label(store.hidesDetails ? "Show the details" : "Hide the details", systemImage: "sidebar.right") }
                .help(store.hidesDetails ? "Show the details" : "Hide the details, for a larger video")
            #endif
        }
    }

    @ViewBuilder private var buttons: some View {
        if isGame {
            Button(action: editScorecard) { Label("Scorecard", systemImage: "list.number") }
                .help("Edit players, match format and rally results")
        }
        if record.play != nil {
            Button { playback.pause(); restoringFull = true } label: { Label("Restore Full Video", systemImage: "arrow.uturn.backward") }
                .help("Restore the full recording and its original analysis")
                .disabled(store.exportProgress[record.id] != nil)
        }
        if !record.isDemo && store.hasVideo(record.id) {
            Button { playback.pause(); settingsSheet = .play } label: { Label("Play only", systemImage: "scissors") }
                .help("Skip breaks and analyze only the kept rallies")
                .disabled(store.exportProgress[record.id] != nil)
        }
        Button { settingsSheet = .all } label: { Label("Settings of this video", systemImage: "slider.horizontal.3") }
            .help("Camera position, height, what's in the video, court…")
        Button { sharing = ShareRequest() } label: { Label("Share", systemImage: "square.and.arrow.up") }
            .help("Clips, pictures and tables to share or keep")
        Menu {
            if record.play != nil {
                Button("Restore Full Video…") { playback.pause(); restoringFull = true }.disabled(store.exportProgress[record.id] != nil)
            }
            if !record.isDemo && store.hasVideo(record.id) {
                Button(record.play == nil ? "Analyze Play Only…" : "Re-cut Full Video…") { playback.pause(); settingsSheet = .play }.disabled(store.exportProgress[record.id] != nil)
            }
            Button("Rename…") { newTitle = record.title; renaming = true }
            Button("Read the Video Again") { store.retry(record.id) }.disabled(!store.hasVideo(record.id))
            if record.roleModel == nil {
                if !record.isDemo { Button("Somebody to Learn From…") { modelName = RoleModel.djokovic.name; namingModel = true } }
            } else {
                Button("This Is Me") { store.setRoleModel(record.id, name: nil) }
            }
            Divider()
            SessionFileItems(record: record, removal: $removal, isOpen: true)
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
    }
}
