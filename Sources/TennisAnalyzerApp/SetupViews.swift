import SwiftUI
import AVFoundation
import TennisKit

/// The settings that describe how a video was filmed and who is in it (used for new imports and
/// for changing an analyzed session).
struct VideoSettings: View {
    @Binding var settings: AnalysisSettings
    let videoURL: URL
    let info: VideoInfo?
    /// Whose video it is; nil = the player's own.
    var name: String?
    /// The video was removed: what was found of the court when it was read. Nil = the video is there.
    var known: CourtSearch?
    var game = false
    @State private var found = CourtSearch.looking
    @State private var pointing = false
    @State private var showsGuide = false
    @Environment(\.speedUnit) private var unit

    /// What the found or marked court tells about the camera.
    private var check: FilmingCheck? {
        guard let info, let camera = settings.courtCamera(found: known ?? found, video: info) else { return nil }
        return FilmingCheck(video: info, camera: camera, moves: (known ?? found).moves)
    }

    var body: some View {
        if known == nil {
            CourtCard(settings: $settings, found: found, videoURL: videoURL, info: info)
                .task(id: info?.duration) {
                    guard let info, found == .looking else { return }
                    let survey = await CourtFinder.survey(videoURL, info: info)
                    if !Task.isCancelled { found = CourtSearch(survey) }
                }
        } else {
            Notice("The video was removed, so the court can’t be marked and nobody can be pointed out in it. Everything else can be changed.", symbol: "film")
        }
        if !game {
            Card("What’s in the video?") {
                ChoiceBar(choices: [(nil, "Everything"), (.serves, "Serves only"), (.rally, "No serves")], selection: $settings.content)
                Text(contentNote).font(.caption).foregroundStyle(.secondary)
            }
        }
        Card("Where did the camera stand?", subtitle: check == nil ? "\(tapVerb) a position, or leave it to the app" : "Worked out from the lines of the court") {
            let plan = FilmingPlan(use: check?.place.map { .result($0) } ?? .choosing($settings.cameraView)).frame(width: 210)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 18) {
                    plan
                    cameraText.frame(minWidth: 170, idealWidth: 170, maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 12) {
                    plan.frame(maxWidth: .infinity)
                    cameraText
                }
            }
        }
        Card(name ?? "You", subtitle: "Speeds and lengths are measured against \(name == nil ? "your" : "this player’s") height. You can type 182, 1.82 or 6'0.") {
            SettingRow("Height") { HeightField(centimeters: $settings.playerHeightCm, label: false) }
            SettingRow("Hitting hand") {
                Picker("Hitting hand", selection: $settings.handedness) { ForEach(Handedness.allCases) { Text($0.displayName).tag($0) } }
            }
            if known == nil {
                SettingRow("Somebody else in the picture?") {
                    Button(settings.playerHint != nil ? "Marked ✓" : name == nil ? "Point Yourself Out…" : "Point the Player Out…") { pointing = true }.buttonStyle(QuietButtonStyle())
                }
            }
        }
        Card {
            Expandable("More options", subtitle: "Lens, slow motion, ball") { VStack(spacing: 12) { more } }
        }
        .filmingGuide(isPresented: $showsGuide)
        .workSheet(isPresented: $pointing) { PlayerMarkupView(videoURL: videoURL, info: info, settings: $settings) }
    }

    private var cameraText: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let check, let place = check.place {
                Text(place.text(unit).prefix(1).capitalized + place.text(unit).dropFirst() + ".").font(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                if check.hints.isEmpty {
                    IconLine("A good place.", symbol: "checkmark.circle.fill", color: Theme.good)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Even more exact next time").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(check.hints.prefix(2)) { hint in
                            (Text(check.title(hint, unit) + ". ").foregroundStyle(.primary) + Text(check.reason(hint)).foregroundStyle(.secondary)).font(.callout).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else {
                Text(settings.cameraView == .auto ? "The app finds out" : settings.cameraView.shortName).font(.title3.weight(.semibold))
                Text(cameraNote).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if settings.cameraView != .auto, check == nil { Button("Let the App Find Out") { settings.cameraView = .auto }.buttonStyle(QuietButtonStyle()) }
                Button("How to Film") { showsGuide = true }.buttonStyle(QuietButtonStyle())
            }
        }
    }

    @ViewBuilder private var more: some View {
        if settings.cameraView != .back && settings.cameraView != .front {
            SettingRow("The camera was on my") {
                Picker("Side", selection: cameraSide) {
                    Text("Find out automatically").tag(0)
                    Text("Right side").tag(1)
                    Text("Left side").tag(2)
                }
            }
        }
        SettingRow("Lens", "How wide the picture is matters for distances and speeds.") {
            Picker("Lens", selection: lens) {
                if let mm = info?.focalLength35mm, info?.fieldOfViewDegrees != nil {
                    Text("As stored in the video (\(Int(mm.rounded())) mm)").tag(PlayerProfile.Lens?.none)
                }
                ForEach(PlayerProfile.Lens.allCases) { Text($0.displayName).tag(Optional($0)) }
            }
        }
        SettingRow("Slow motion", "Only if the video itself plays slower than real life.") {
            Picker("Slow motion", selection: $settings.slowMotionFactor) {
                Text("Plays at real speed").tag(1.0)
                Text("Plays 2× slower").tag(2.0)
                Text("Plays 4× slower").tag(4.0)
                Text("Plays 8× slower").tag(8.0)
            }
        }
        // These need the video to be read again.
        if known == nil {
            SettingRow("Pictures looked at", rateNote) {
                Picker("Pictures looked at", selection: $settings.maxAnalysisFPS) {
                    Text("30 a second (fastest)").tag(30.0)
                    Text("60 a second").tag(60.0)
                    Text("120 a second").tag(120.0)
                    Text("240 a second (most detail)").tag(240.0)
                }
            }
            SettingRow("Follow the ball") { Toggle("Follow the ball", isOn: $settings.trackBall).toggleStyle(.switch) }
        }
    }

    private var contentNote: String {
        switch settings.content {
        case .serves?: return "Every swing above the head counts as a serve, and nothing else is looked for."
        case .rally?: return "Balls hit above the head count as smashes."
        case nil: return "The app tells serves, groundstrokes and volleys apart by itself. Saying what it is makes it surer."
        }
    }

    private var cameraNote: String {
        switch settings.cameraView {
        case .auto: return "It recognizes the direction from the lines of the court, or from the way you move. Choose it yourself if the result looks odd."
        case .side: return "Shows best: contact point, knee bend, toss into the court, hand speed."
        case .back: return "Shows best: swing path, footwork, toss to the side, and where the ball goes."
        case .sideBack: return "Shows everything at once, and the ball most exactly."
        case .sideFront: return "Shows your strokes well. Where the ball goes is less exact."
        case .front: return "Shows swing path, balance and footwork. Ball speeds are only rough."
        }
    }

    private var rateNote: String? {
        guard let info else { return nil }
        let rate = Int(info.frameRate.rounded())
        return info.frameRate < 50 ? "This video has only \(rate) a second, so speeds are less exact. Film at 60 or more next time." : "This video has \(rate) a second."
    }

    /// Nil = the lens stored in the file.
    private var lens: Binding<PlayerProfile.Lens?> {
        Binding(get: {
            if let angle = info?.fieldOfViewDegrees, abs(angle - settings.lensFieldOfViewDegrees) < 0.5 { return nil }
            return .nearest(to: settings.lensFieldOfViewDegrees)
        }, set: { choice in
            settings.lensFieldOfViewDegrees = choice?.fieldOfView ?? info?.fieldOfViewDegrees ?? LensAngle.mainCamera
        })
    }

    private var cameraSide: Binding<Int> {
        Binding(get: { settings.cameraOnRight.map { $0 ? 1 : 2 } ?? 0 },
                set: { settings.cameraOnRight = $0 == 0 ? nil : ($0 == 1) })
    }
}

/// A setting: its name with an explanation at the left, the control at the right. Where that is too narrow,
/// the control goes below.
struct SettingRow<Control: View>: View {
    var name: String
    var note: String?
    @ViewBuilder var control: Control

    init(_ name: String, _ note: String? = nil, @ViewBuilder control: () -> Control) {
        self.name = name
        self.note = note
        self.control = control()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                text.frame(minWidth: 110, idealWidth: 110, maxWidth: .infinity, alignment: .leading)
                control.labelsHidden().fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                text.frame(maxWidth: .infinity, alignment: .leading)
                control.labelsHidden()
            }
        }
        .frame(minHeight: 34)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).fixedSize(horizontal: false, vertical: true)
            if let note { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// A height typed the way people write it: 182, 1.82 m, 6'0. The value follows every keystroke, so it
/// counts even if the button that closes the form is pressed straight away.
struct HeightField: View {
    @Binding var centimeters: Double?
    var label = true
    @State private var text = ""

    var body: some View {
        Group { if label { LabeledContent("Height") { field } } else { field } }
            .onAppear {
                if let c = centimeters { text = String(format: "%.0f", c) }
            }
            .onChange(of: text) { _, new in
                let typed = BodyHeight.centimeters(from: new)
                // Showing a rounded value must not change it.
                if let typed, let old = centimeters, abs(typed - old) < 0.6 { return }
                centimeters = typed
            }
    }

    private var field: some View {
        TextField("Height", text: $text, prompt: Text("Not set"))
            .labelsHidden()
            .multilineTextAlignment(.leading)
            .textFieldStyle(.roundedBorder)
            #if os(iOS)
            .keyboardType(.numbersAndPunctuation)
            #endif
            // How it was understood, inside the field, so that nothing moves while typing.
            .overlay(alignment: .trailing) {
                Text(note)
                    .foregroundStyle(isValid ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.poor))
                    .padding(.trailing, 8)
                    .allowsHitTesting(false)
            }
            .frame(width: 142)
    }

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }
    private var isValid: Bool { isEmpty || BodyHeight.centimeters(from: text) != nil }

    private var note: String {
        if isEmpty { return "cm or ft" }
        guard let c = BodyHeight.centimeters(from: text) else { return "?" }
        return Double(text.trimmingCharacters(in: .whitespaces)) == c ? "cm" : String(format: "= %.0f cm", c)
    }
}

/// Sheet shown after picking a video.
struct ImportSetupView: View {
    let pending: PendingImport
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var settings: AnalysisSettings
    @State private var title: String
    @State private var playOnly = false
    @State private var playOptions = PlayOptions()
    @State private var isModel: Bool
    @State private var name: String

    init(pending: PendingImport) {
        self.pending = pending
        _settings = State(initialValue: pending.settings)
        _title = State(initialValue: pending.originalName)
        _isModel = State(initialValue: pending.roleModel != nil)
        _name = State(initialValue: pending.roleModel?.name ?? RoleModel.djokovic.name)
    }

    private var model: RoleModel? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return isModel ? RoleModel(name: trimmed.isEmpty ? "Role model" : trimmed) : nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Name", text: $title).textFieldStyle(.roundedBorder).font(.headline)
                        if let info = pending.info {
                            Text("\(Format.length(info.duration)), \(Int(info.displayWidth)) × \(Int(info.displayHeight)), \(Int(info.frameRate.rounded())) pictures a second" + (info.recordedAt.map { ", filmed on \($0.formatted(date: .long, time: .shortened))" } ?? ""))
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Card("What to analyze") {
                        ChoiceBar(choices: [(false, "Full video"), (true, "Play only")], selection: $playOnly)
                        if playOnly {
                            Text("Scan the full recording, then review, adjust or add rallies before analyzing the clips you keep.")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            PlayOptionsView(options: $playOptions)
                        }
                    }
                    Card("Who is playing?") {
                        ChoiceBar(choices: [(false, "Me"), (true, "Somebody to learn from")], selection: $isModel)
                        if isModel {
                            SettingRow("Name") { TextField("Name", text: $name).textFieldStyle(.roundedBorder).frame(width: 200) }
                            Text("It is shown under “Learn from a Pro” and next to your strokes, and doesn’t count as one of your sessions.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    VideoSettings(settings: $settings, videoURL: pending.stagedURL, info: pending.info, name: model?.shortName,
                                  game: playOnly && playOptions.mode == .game)
                }
                .padding(20)
                .sheetColumn()
            }
            .background(Theme.canvas)
            .onChange(of: isModel) { _, new in
                // Each has a height and a hand of their own.
                settings.playerHeightCm = new ? model?.usualHeight : store.profile.heightCm
                settings.handedness = new ? .auto : store.profile.handedness
            }
            .navigationTitle("New Session")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        store.discardPendingImport()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button(playOnly ? "Find Rallies" : "Analyze", action: analyze) }
            }
        }
        .interactiveDismissDisabled()
        .sheetSize("import", width: 540...600, height: 600...800)
    }

    private func analyze() {
        var p = pending
        p.settings = settings
        p.playOnly = playOnly ? playOptions : nil
        if playOnly && playOptions.mode == .game { p.settings.content = nil }
        p.roleModel = model
        if model == nil {
            store.profile.heightCm = settings.playerHeightCm
            store.profile.handedness = settings.handedness
        }
        if pending.info?.fieldOfViewDegrees == nil {
            store.profile.lens = .nearest(to: settings.lensFieldOfViewDegrees)
        }
        store.startAnalysis(p, title: title)
        dismiss()
    }
}

/// Sheet for changing the settings of an analyzed session (re-runs the fast analysis stage).
struct SessionSettingsView: View {
    let record: SessionRecord
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var settings: AnalysisSettings
    @State private var info: VideoInfo?

    init(record: SessionRecord) {
        self.record = record
        _settings = State(initialValue: record.settings)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    let old = store.hasVideo(record.id) ? nil : store.report(for: record.id)
                    VideoSettings(settings: $settings, videoURL: store.videoURL(for: record), info: old?.video ?? info, name: record.roleModel?.shortName,
                                  known: old.map { r in r.court.map { .found($0, time: r.fixedTime) } ?? .nothing(moves: r.motion != nil) })
                    if !settings.strokeTypeOverrides.isEmpty {
                        Button("Forget My \(Format.count(settings.strokeTypeOverrides.count, "Correction")) of Stroke Kinds") { settings.strokeTypeOverrides = [:] }
                            .buttonStyle(QuietButtonStyle())
                    }
                }
                .padding(20)
                .sheetColumn()
            }
            .background(Theme.canvas)
            .navigationTitle("Settings of This Video")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Update") {
                        store.reanalyze(record.id, settings: settings)
                        dismiss()
                    }
                }
            }
        }
        .task { info = try? await VideoFrameReader.info(for: store.videoURL(for: record)) }
        .sheetSize("settings", width: 540...600, height: 560...760)
    }
}

/// Shows one picture of the video, so that the player can point themselves out.
struct PlayerMarkupView: View {
    let videoURL: URL
    let info: VideoInfo?
    @Binding var settings: AnalysisSettings
    @Environment(\.dismiss) private var dismiss

    @State private var time = 0.0
    @State private var image: CGImage?
    @State private var point: Vec2?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("\(tapVerb) on yourself, so that the app follows you and nobody else. Pick a moment where you’re easy to see.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                picture
                HStack(spacing: 10) {
                    Text("Moment").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $time, in: 0...max(0.1, (info?.duration ?? 1) - 0.05)).labelsHidden()
                    Text(Format.clock(time)).monospacedDigit().font(.caption)
                }
            }
            .padding(16)
            .background(Theme.canvas)
            .navigationTitle("Point Yourself Out")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if settings.playerHint != nil {
                    ToolbarItem(placement: .destructiveAction) {
                        Button("Remove", role: .destructive) {
                            settings.playerHint = nil
                            settings.playerHintTime = nil
                            dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        settings.playerHint = point
                        settings.playerHintTime = time
                        dismiss()
                    }
                    .disabled(point == nil)
                }
            }
        }
        .onAppear {
            point = settings.playerHint
            time = settings.playerHintTime ?? min(1, (info?.duration ?? 0) / 2)
        }
        .task(id: time) {
            if image != nil { try? await Task.sleep(nanoseconds: 120_000_000) }
            guard !Task.isCancelled, let picture = await Stills.shared.image(videoURL, at: time, longSide: 1600), !Task.isCancelled else { return }
            image = picture
        }
        .sheetSize("player", width: 720...900, height: 540...660)
    }

    private var picture: some View {
        GeometryReader { geo in
            let size = info?.displaySize ?? CGSize(width: image?.width ?? 16, height: image?.height ?? 9)
            let rect = aspectFitRect(size, in: CGRect(origin: .zero, size: geo.size)), k = rect.width / max(1, size.width)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.stage)
                if let image {
                    Image(decorative: image, scale: 1).resizable().frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if let point {
                    Circle().strokeBorder(Theme.ball, lineWidth: 3).background(Circle().fill(.black.opacity(0.2)))
                        .frame(width: 26, height: 26).shadow(radius: 2)
                        .position(x: rect.minX + point.x * k, y: rect.minY + point.y * k)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { q in
                if rect.contains(q) { point = Vec2((q.x - rect.minX) / k, (q.y - rect.minY) / k) }
            }
        }
        .accessibilityLabel("Picture of the video to point yourself out in")
    }
}

struct PlayOptionsView: View {
    @Binding var options: PlayOptions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Play mode", selection: $options.mode) {
                ForEach(PlayCut.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            Text(options.mode == .game
                 ? "Each rally starts with a serve. Keep both baselines in view and track the ball for automatic scoring. Review uncertain points or choose No-Ad in the scorecard."
                 : "Keep active exchanges and drills, including rallies that start without a serve.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Picker("Time around shots", selection: $options.pacing) {
                ForEach(PlayCut.Pacing.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            Text("Tight trims closer to play. Relaxed includes more preparation and recovery.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Crossfade picture and sound", isOn: $options.smooth)
        }
    }
}
