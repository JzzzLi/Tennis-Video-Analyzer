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
    var compareWithModel: @MainActor (StrokeResult, KeyMoment.Kind?) -> Void = { _, _ in }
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
            case .failed:
                FailedView(record: record)
            case .ready:
                if let report = store.report(for: id) {
                    ReadySessionView(record: record, report: report).id(store.hasVideo(id))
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

/// A finished session: the video at one side (or on top), what was found at the other.
struct ReadySessionView: View {
    let record: SessionRecord
    let report: AnalysisReport
    @Environment(SessionStore.self) private var store
    @State private var playback = PlaybackModel()
    @State private var tab: DetailTab = .overview
    @State private var selectedStroke: Int?
    /// Contact time of the selected stroke: finds it again when a new analysis numbers the strokes differently.
    @State private var selectedTime: Double?
    @State private var settingsSheet: SettingsSheet?
    @State private var sharing: ShareRequest?
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var namingModel = false
    @State private var modelName = ""
    @State private var removal: Removal?

    private enum SettingsSheet: String, Identifiable { case all, court; var id: String { rawValue } }
    private struct ShareRequest: Identifiable { let id = UUID(); var stroke: Int? }

    private var selected: StrokeResult? { report.strokes.first { $0.id == selectedStroke } }
    private var tabs: [DetailTab] { DetailTab.allCases.filter { $0 != .serve || !report.serves.isEmpty } }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            // Side by side in wide windows, and on a phone held sideways.
            if size.width >= 900 || (size.width >= 600 && size.width > 1.3 * size.height) {
                let roomy = size.width >= 900, gap: CGFloat = roomy ? 16 : 8
                let left = min(size.width * 0.56, size.width - (roomy ? 420 : 300))
                HStack(alignment: .top, spacing: 0) {
                    videoSide(CGSize(width: left - 1.5 * gap, height: size.height - 2 * gap))
                        .padding(.vertical, gap).padding(.leading, gap).padding(.trailing, gap / 2)
                        .frame(width: left)
                    panel
                }
            } else {
                // The video stays in view while the details scroll.
                VStack(spacing: 0) {
                    stage(videoHeight: min(videoHeight(width: size.width - 16), max(150, size.height * 0.40)), corner: 0)
                    panel
                }
            }
        }
        .background(Theme.canvas)
        .navigationTitle(record.title)
        .toolbar { toolbarContent }
        .onAppear(perform: start)
        .onDisappear { playback.unload() }
        .onChange(of: report.createdAt) { _, _ in
            remember(report.strokes.min { abs($0.contactTime - (selectedTime ?? 0)) < abs($1.contactTime - (selectedTime ?? 0)) })
            if !tabs.contains(tab) { tab = .overview }
        }
        .environment(\.speedUnit, store.profile.unit)
        .environment(\.session, actions)
        .sheet(item: $settingsSheet) { sheet in
            switch sheet {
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
            ShareSheet(record: record, report: report, stroke: request.stroke ?? selectedStroke).environment(store).environment(\.speedUnit, store.profile.unit)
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
        if let wanted = store.requestedTab, tabs.contains(wanted) { tab = wanted }
        store.requestedTab = nil
        if selectedStroke == nil {
            // On the serve page the best serve: it shows how it should look.
            let first = tab == .serve ? report.serves.max { $0.score < $1.score } : report.strokes.first
            remember(first)
            if let first { playback.seek(to: tab == .serve ? first.moment(.trophy)?.time ?? first.startTime : max(0, first.startTime - 0.3)) }
        }
        if let time = store.requestedTime {
            remember(report.strokes.min { abs($0.contactTime - time) < abs($1.contactTime - time) })
            playback.seek(to: time)
        }
        store.requestedTime = nil
    }

    // MARK: Video

    /// The video with everything that belongs to it; `size` is all the room there is.
    private func videoSide(_ size: CGSize) -> some View {
        let wide = videoHeight(width: size.width - 16), controls: CGFloat = 108
        let strip = min(210, 34 + (size.width - 40) / 5.2 * 4 / 3), hasStrip = selected != nil && size.height > controls + strip + 220
        let height = min(wide, max(120, size.height - controls - (hasStrip ? strip + 12 : 0)))
        return VStack(spacing: 12) {
            stage(videoHeight: height, corner: 16)
            if hasStrip, let selected {
                KeyMomentStrip(report: report, stroke: selected).frame(height: strip, alignment: .top)
            }
            Spacer(minLength: 0)
        }
    }

    private func stage(videoHeight: CGFloat, corner: CGFloat) -> some View {
        VStack(spacing: 8) {
            AnnotatedPlayer(report: report, playback: playback, videoURL: store.hasVideo(record.id) ? store.videoURL(for: record) : nil)
                .frame(height: videoHeight)
                .frame(maxWidth: .infinity)
            VStack(spacing: 6) {
                PlayerControls(report: report, playback: playback, selectedStroke: userSelection)
                StrokeTimeline(report: report, playback: playback, selectedStroke: userSelection)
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

    /// Height of the video at a given width.
    private func videoHeight(width: CGFloat) -> CGFloat {
        width * report.video.displaySize.height / max(1, report.video.displaySize.width)
    }

    // MARK: Details

    private var panel: some View {
        VStack(spacing: 0) {
            ChoiceBar(choices: tabs.map { ($0, $0.title) }, selection: $tab)
                .padding(.horizontal, 12).padding(.vertical, 10)
            ScrollView {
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
            play: { stroke in
                userSelection.wrappedValue = stroke.id
                playback.loop(report.range(of: stroke), rate: report.settings.slowMotionFactor > 1 ? 1 : 0.25)
            },
            open: { tab = tabs.contains($0) ? $0 : .overview },
            changeType: { store.setStrokeType(record.id, stroke: $0, to: $1) },
            compare: { stroke in
                // Next to the best other stroke of the same kind.
                let other = report.strokes.filter { $0.type == stroke.type && $0.id != stroke.id }.max { $0.score < $1.score }
                store.comparison = StrokePair(a: .init(session: record.id, stroke: stroke.id), b: other.map { .init(session: record.id, stroke: $0.id) }, type: stroke.type == .unknown ? nil : stroke.type)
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
            compareWithModel: { store.compareWithModel($0, of: record.id, view: report.cameraView, at: $1) },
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
    }

    private func show(_ time: Double) {
        playback.pause()
        playback.seek(to: time)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if !store.isBuiltIn(record.id) { buttons }
        }
    }

    @ViewBuilder private var buttons: some View {
        Button { settingsSheet = .all } label: { Label("Settings of this video", systemImage: "slider.horizontal.3") }
            .help("Camera position, height, what's in the video, court…")
        Button { sharing = ShareRequest() } label: { Label("Share", systemImage: "square.and.arrow.up") }
            .help("Clips, pictures and tables to share or keep")
        Menu {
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
