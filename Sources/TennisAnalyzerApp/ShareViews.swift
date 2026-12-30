import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import TennisKit

/// What of a session to share or keep: a clip, the whole video, a picture, or the numbers.
struct ShareSheet: View {
    let record: SessionRecord
    let report: AnalysisReport
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.speedUnit) private var unit
    @State private var stroke: Int
    @State private var kind: Kind
    @State private var layers: OverlayRenderer.Layers = .all
    @State private var playSettings = PlayOptions()
    @State private var includeScoreboard = true
    @State private var includeAnalysis = false
    @State private var exportCard: MatchCard?
    @State private var reviewingScore = false
    @State private var closeUp = true
    @State private var isDrawing = false
    /// The best stroke, for the summary picture.
    @State private var still: CGImage?

    enum Kind: String, CaseIterable, Identifiable {
        case clip, play, strokes, whole, picture, table, data
        var id: String { rawValue }
        var title: String {
            switch self {
            case .clip: return "Slow-motion clip"
            case .play: return "Play only"
            case .strokes: return "Only the strokes"
            case .whole: return "The whole video"
            case .picture: return "Summary picture"
            case .table: return "Table"
            case .data: return "All data"
            }
        }
        var note: String {
            switch self {
            case .clip: return "One stroke, close up, with the analysis drawn in"
            case .play: return "Keep rallies and sound, skip breaks between points"
            case .strokes: return "All strokes one after the other, without the waiting"
            case .whole: return "With the analysis drawn in, and with its sound"
            case .picture: return "Scores, speeds and what to work on"
            case .table: return "One line per stroke, for Numbers or Excel (CSV)"
            case .data: return "Everything that was measured (JSON)"
            }
        }
        var symbol: String {
            switch self {
            case .clip: return "slowmo"
            case .play: return "scissors"
            case .strokes: return "figure.tennis"
            case .whole: return "film"
            case .picture: return "photo"
            case .table: return "tablecells"
            case .data: return "curlybraces"
            }
        }
        var isVideo: Bool { self == .play || self == .clip || self == .strokes || self == .whole }
    }

    /// - Parameter stroke: the stroke to start with.
    init(record: SessionRecord, report: AnalysisReport, stroke: Int?, kind: Kind? = nil) {
        self.record = record
        self.report = report
        _exportCard = State(initialValue: record.play?.match)
        let chosen = report.strokes.first { $0.id == stroke } ?? report.strokes.max { $0.score < $1.score }
        _stroke = State(initialValue: chosen?.id ?? 0)
        let initial: Kind = record.play != nil && stroke == nil ? .play : (report.strokes.isEmpty ? .whole : .clip)
        _kind = State(initialValue: kind ?? initial)
    }

    private var chosen: StrokeResult? { report.strokes.first { $0.id == stroke } }
    private var kinds: [Kind] {
        Kind.allCases.filter {
            let available = !report.strokes.isEmpty || $0 == .whole || $0 == .data ||
                ($0 == .play && (record.play != nil || report.receiverServes?.isEmpty == false))
            return available && (hasVideo || !$0.isVideo)
        }
    }
    private var hasVideo: Bool { store.hasVideo(record.id) }
    private var isGame: Bool { record.play?.isGame ?? (playSettings.mode == .game) }
    // A saved Play only movie is already the exact cut the player reviewed.
    private var playCut: PlayCut? { kind == .play && record.play == nil ? playSettings.cut(report) : nil }

    private func exportMatch(for cut: PlayCut?) -> MatchTimeline? {
        guard kind == .play, isGame, includeScoreboard, cut?.parts.isEmpty != true else { return nil }
        let calls = record.rallyCalls(in: report, cut: cut)
        return MatchTimeline(card: exportCard ?? .starting(with: calls), report: report, cut: cut, calls: calls)
    }

    var body: some View {
        let cut = playCut
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 10)], spacing: 10) {
                        ForEach(kinds) { option($0) }
                    }
                    if kind == .play {
                        if let cut { playOptions(cut) }
                        if cut?.parts.isEmpty != true { playOverlays(exportMatch(for: cut)) }
                    } else if kind.isVideo { videoOptions }
                    if kind == .picture {
                        SummaryPicture(record: record, report: report, unit: unit, still: still)
                            .frame(width: SummaryPicture.size.width, height: SummaryPicture.size.height)
                            .scaleEffect(0.5).frame(width: SummaryPicture.size.width / 2, height: SummaryPicture.size.height / 2)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .frame(maxWidth: .infinity)
                            .task { if still == nil { still = await bestStill() } }
                    }
                }
                .padding(20)
                .sheetColumn()
            }
            .onAppear { if !hasVideo, kind.isVideo { kind = report.strokes.isEmpty ? .data : .picture } }
            .background(Theme.canvas)
            .navigationTitle("Share or Keep")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", action: create)
                        .keyboardShortcut(.defaultAction)
                        .disabled(isDrawing || store.exportProgress[record.id] != nil || cut?.parts.isEmpty == true)
                }
            }
        }
        .sheet(isPresented: $reviewingScore) {
            let calls = record.rallyCalls(in: report, cut: cut)
            MatchScorecard(card: exportCard ?? .starting(with: calls), calls: calls, report: report, time: nil, cut: cut) { card, _ in
                exportCard = card
            }
        }
        .onChange(of: playSettings.pacing) { old, new in
            guard let draft = exportCard else { return }
            // Never attach a correction to a different point after a pacing change.
            let from = PlayCut(report: report, mode: .game, pacing: old).parts
            let to = PlayCut(report: report, mode: .game, pacing: new).parts
            if from != to { exportCard = draft.recut(from: from, to: to) }
        }
        .sheetSize("share", width: 560...620, height: 520...660)
    }

    private func option(_ k: Kind) -> some View {
        let on = kind == k
        return Button { kind = k } label: {
            HStack(spacing: 12) {
                Image(systemName: k.symbol).font(.title3).foregroundStyle(Theme.accent).frame(width: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(k.title).font(.callout.weight(.semibold))
                    Text(k.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Theme.accent : Theme.hairline, lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func playOptions(_ cut: PlayCut) -> some View {
        let total = report.video.duration
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("\(cut.parts.count) \(cut.parts.count == 1 ? "clip" : "clips")").font(.headline)
                    Spacer()
                    Text("\(Format.length(total)) → \(Format.length(cut.duration))").monospacedDigit()
                }
                Canvas { context, size in
                    for part in cut.parts {
                        let scale = size.width / max(0.001, total)
                        let rect = CGRect(x: part.lowerBound * scale, y: 0, width: max(1, (part.upperBound - part.lowerBound) * scale), height: size.height)
                        context.fill(Path(rect), with: .color(Theme.accent))
                    }
                }
                .frame(height: 10).background(Theme.hairline).clipShape(Capsule())
                .accessibilityLabel("Highlighted sections will be kept")
                PlayOptionsView(options: $playSettings)
                if cut.parts.isEmpty {
                    Text(playSettings.noPlay).font(.caption).foregroundStyle(.secondary)
                } else if total - cut.duration < 0.05 {
                    Text("No breaks found. Try Tight to keep less time around shots.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func playOverlays(_ match: MatchTimeline?) -> some View {
        let count = (report.settings.playBreaks?.count ?? 0) + 1
        return Card {
            if record.play != nil {
                HStack {
                    Label("\(count) \(count == 1 ? "clip" : "clips") · \(isGame ? "Game" : "Training")", systemImage: "scissors")
                        .font(.headline)
                    Spacer()
                    Text(Format.length(report.video.duration)).monospacedDigit()
                }
            }
            if isGame {
                SettingRow("Include scoreboard") {
                    Toggle("Include scoreboard", isOn: $includeScoreboard).findable("export scoreboard")
                }
                if let match {
                    HStack {
                        Button("Review score") { reviewingScore = true }.buttonStyle(.borderless)
                        Spacer()
                        Text(match.total.unscored == 0 ? "All rallies accounted for" : "\(match.total.unscored) unscored")
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
                Divider()
            }
            SettingRow("Include body analysis") {
                Toggle("Include body analysis", isOn: $includeAnalysis).findable("export analysis")
            }
            if includeAnalysis { switches }
            Text("Keeps the sound and transitions. Preview the copy before saving. Your session stays unchanged.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.switch)
    }

    private var videoOptions: some View {
        Card {
            if let chosen, kind != .whole {
                let example = StrokeStill(report: report, videoURL: store.videoURL(for: record), stroke: chosen, time: chosen.contactTime, layers: layers)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 18) {
                        example.frame(width: 150)
                        switches.frame(minWidth: 260, idealWidth: 260, maxWidth: .infinity)
                    }
                    VStack(spacing: 12) {
                        example.frame(width: 150)
                        switches
                    }
                }
            } else { switches }
        }
    }

    private var switches: some View {
        VStack(spacing: 0) {
            if kind == .clip {
                SettingRow("Stroke") {
                    Picker("Stroke", selection: $stroke) {
                        ForEach(report.strokes) { Text("\($0.type.displayName) \(report.number(of: $0)), score \(Int($0.score.rounded()))").tag($0.id) }
                    }
                }
                Divider()
                SettingRow("Close-up of the player") { Toggle("Close-up", isOn: $closeUp) }
                Divider()
            }
            SettingRow("Draw the body") { Toggle("Body", isOn: layer(.body)) }
            Divider()
            SettingRow("Draw the ball and its flight") { Toggle("Ball", isOn: layer([.ball, .flight])) }
            Divider()
            SettingRow("Draw the path of the hand") { Toggle("Path of the hand", isOn: layer(.swing)) }
            Divider()
            SettingRow("Write stroke, score and ball speed") { Toggle("Stroke, score and ball speed", isOn: layer(.label)) }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .frame(maxWidth: .infinity)
    }

    private func bestStill() async -> CGImage? {
        guard let best = report.strokes.max(by: { $0.score < $1.score }) else { return nil }
        return await Stills.shared.image(store.videoURL(for: record), at: best.contactTime, crop: report.closeUp(of: best, at: best.contactTime, aspect: SummaryPicture.stillAspect),
                                         size: report.video.displaySize, longSide: 1200)
    }

    private func layer(_ l: OverlayRenderer.Layers) -> Binding<Bool> {
        Binding(get: { layers.contains(l) }, set: { if $0 { layers.insert(l) } else { layers.remove(l) } })
    }

    private func create() {
        switch kind {
        case .clip:
            guard let chosen else { return }
            var options = OverlayVideoExporter.Options.clip(of: chosen, in: report)
            if !closeUp { options.crop = nil }
            write("\(chosen.type.displayName.lowercased()) \(report.number(of: chosen))", options)
        case .play:
            // Read the switches and scorecard at the click, even when the system
            // has kept an older toolbar action across a sheet update.
            let cut = playCut
            guard cut?.parts.isEmpty != true else { return }
            let board = exportMatch(for: cut).map { match in
                OverlayVideoExporter.Scoreboard(match: match) { card, score, size in
                    MatchBoard.exportImage(card: card, score: score, size: size)
                }
            }
            var options = OverlayVideoExporter.Options.playOnly(cut: cut, scoreboard: board, layers: includeAnalysis ? layers : [])
            options.speedUnit = unit
            var name = "play only"
            if board != nil { name += " scoreboard" }
            if !options.layers.isEmpty { name += " analysis" }
            store.exportVideo(record.id, named: name, options: options)
            dismiss()
        case .strokes: write("strokes", .strokesOnly(report.strokes, in: report))
        case .whole: write("analysis", .init())
        case .picture:
            isDrawing = true
            Task {
                let picture = if let still { still } else { await bestStill() }
                let image = SummaryPicture(record: record, report: report, unit: unit, still: picture).rendered()
                dismiss()
                // This sheet has to be gone before the next one can come up.
                try? await Task.sleep(nanoseconds: 600_000_000)
                if let image { store.exportPicture(record.id, image) } else { store.alertMessage = "The picture couldn't be drawn." }
            }
        case .table, .data:
            dismiss()
            let json = kind == .data
            Task { try? await Task.sleep(nanoseconds: 600_000_000); store.exportReport(record.id, json: json) }
        }
    }

    private func write(_ name: String, _ options: OverlayVideoExporter.Options) {
        var options = options
        options.layers = layers
        options.speedUnit = unit
        store.exportVideo(record.id, named: name, options: options)
        dismiss()
    }
}

/// A finished clip or picture: look at it, then share or save it.
struct ReadyExportView: View {
    let file: ExportFile
    @Environment(SessionStore.self) private var store
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var saves = false
    @State private var isSaved = false
    /// Width divided by height of a video.
    @State private var shape: CGFloat?

    var body: some View {
        VStack(spacing: 16) {
            Text(file.type == .png ? "Your picture is ready" : "Your video is ready").font(.title3.bold())
            Group {
                if file.type == .png, let image = picture {
                    Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fit)
                } else if let player {
                    PlayerSurface(player: player).background(Color.black).aspectRatio(shape, contentMode: .fit)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .frame(maxWidth: .infinity, minHeight: 240, maxHeight: .infinity)
            Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            HStack(spacing: 10) {
                Button(isSaved ? "Saved" : "Save…") { saves = true }.buttonStyle(QuietButtonStyle()).disabled(isSaved)
                ShareLink(item: file, preview: SharePreview(file.name)) { Label("Share", systemImage: "square.and.arrow.up") }.buttonStyle(QuietButtonStyle())
                Spacer()
                Button("Done") { store.closeReadyExport() }.buttonStyle(AccentButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .background(Theme.canvas)
        .sheetSize("ready", width: 460...560, height: 520...680)
        .fileExporter(isPresented: $saves, item: file, contentTypes: [file.type], defaultFilename: file.name) { result in
            switch result {
            case .success: isSaved = true
            case .failure(let error): store.alertMessage = "Couldn't save the file: \(error.localizedDescription)"
            }
        }
        .onAppear {
            guard file.type != .png else { return }
            let queue = AVQueuePlayer()
            looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: file.url))
            player = queue
            queue.play()
        }
        .task {
            guard file.type != .png, let size = (try? await VideoFrameReader.info(for: file.url))?.displaySize, size.height > 0 else { return }
            shape = size.width / size.height
        }
        .onDisappear { player?.pause(); player = nil; looper = nil }
    }

    private var picture: CGImage? {
        guard let source = CGImageSourceCreateWithURL(file.url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private var note: String {
        let size = (try? file.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return "\(file.name), \(Int64(size).formatted(.byteCount(style: .file)))"
    }
}

/// One picture that sums a session up, upright, in the size phones show best.
struct SummaryPicture: View {
    let record: SessionRecord
    let report: AnalysisReport
    let unit: SpeedUnit
    /// The best stroke; drawn from the simulated figure if there is none.
    let still: CGImage?

    static let size = CGSize(width: 540, height: 675)
    private static let stillSize = CGSize(width: 236, height: 318)
    static let stillAspect = stillSize.width / stillSize.height

    var body: some View {
        let focus = QualityScorer.workPoints(report.strokes, limit: 2), strong = QualityScorer.strongPoints(report.strokes, limit: 1).first
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title).font(.system(size: 28, weight: .bold)).lineLimit(2).minimumScaleFactor(0.7)
                Text("\(record.date.formatted(date: .long, time: .omitted)), \(record.content ?? Format.count(report.strokes.count, "stroke"))").font(.system(size: 15)).foregroundStyle(.white.opacity(0.75))
            }
            Spacer(minLength: 14)
            HStack(alignment: .top, spacing: 20) {
                Group {
                    if let still { Image(decorative: still, scale: 1).resizable().aspectRatio(contentMode: .fill) } else { ZStack { Color.black.opacity(0.25); FigureIcon(figure: Figure.serve[3], color: .white.opacity(0.85)).padding(14) } }
                }
                .frame(width: Self.stillSize.width, height: Self.stillSize.height)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(Int(report.summary.overallScore.rounded()))").font(.figure(76))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Overall")
                            if let technique = report.scoreSummary.technique {
                                Text("Technique \(Int(technique.rounded()))")
                            }
                        }.font(.system(size: 15, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                    }
                    ForEach(report.summary.categoryScores) { c in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack { Text(c.category.displayName); Spacer(); Text("\(Int(c.score.rounded()))").bold() }.font(.system(size: 13))
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(.white.opacity(0.2))
                                    Capsule().fill(Theme.ball).frame(width: max(6, g.size.width * c.score / 100))
                                }
                            }
                            .frame(height: 6)
                        }
                    }
                }
            }
            Spacer(minLength: 14)
            HStack(alignment: .top, spacing: 26) {
                if let v = report.summary.maxBallSpeed { fact("Fastest ball", unit.number(v), unit.symbol) }
                if let v = report.summary.maxHandSpeed.nonZero { fact("Fastest hand", unit.number(v), unit.symbol) }
                // Only of serves: where the other strokes are hit depends on the ball that comes.
                if let v = report.summary.byType.first(where: { $0.type == .serve })?.consistency { fact("Repeatability", "\(Int(v.rounded()))", "of 100") }
            }
            Spacer(minLength: 14)
            VStack(alignment: .leading, spacing: 9) {
                if let strong { row("checkmark.circle.fill", "\(strong.type.displayName): \(strong.key.displayName.lowercased()) \(strong.key.format(strong.average, height: report.heightMeters, speed: unit))") }
                ForEach(focus) { p in row("arrow.up.right.circle.fill", p.times == nil ? p.tip : "\(p.scope): \(p.tip.prefix(1).lowercased() + p.tip.dropFirst())") }
            }
        }
        .foregroundStyle(.white)
        .padding(28)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(Theme.hero)
        .environment(\.colorScheme, .light)
    }

    private func fact(_ name: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 3) { Text(value).font(.figure(30)); Text(unit).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.75)) }
            Text(name).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
        }
    }

    private func row(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) { Image(systemName: symbol).foregroundStyle(Theme.ball); Text(text).lineLimit(2).fixedSize(horizontal: false, vertical: true) }.font(.system(size: 15))
    }

    @MainActor func rendered() -> CGImage? {
        let renderer = ImageRenderer(content: self)
        renderer.scale = 2
        return renderer.cgImage
    }
}
