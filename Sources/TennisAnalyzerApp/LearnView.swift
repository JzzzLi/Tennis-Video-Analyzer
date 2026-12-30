import SwiftUI
import TennisKit

/// A stroke of somebody to learn from, with everything needed to show it.
struct ModelStroke {
    var record: SessionRecord
    var report: AnalysisReport
    var stroke: StrokeResult
    var videoURL: URL
    /// Their average values over all their strokes of this kind.
    var averages: [MetricKey: Metric]
    var name: String { record.roleModel?.shortName ?? "Role model" }
}

/// What can be learned from somebody who plays well: their strokes as a film with slow motion, moment by moment next to the
/// player's own, and measured in the same way (all but how far the body turns in the videos that come with the app).
struct LearnView: View {
    @Environment(SessionStore.self) private var store
    @Environment(\.isBehind) private var isBehind
    @State private var window = CGSize(width: 900, height: 700)
    @State private var chosen: String?
    @State private var type: StrokeType? = LearnView.preview
    @State private var removal: Removal?

    /// To see another kind of stroke on development screenshots.
    static var preview: StrokeType?

    private var isNarrow: Bool { window.width < 640 }
    private var edge: CGFloat { isNarrow ? 16 : 28 }
    private var names: [String] {
        var seen = Set<String>()
        return store.models.compactMap(\.roleModel?.name).filter { seen.insert($0).inserted }
    }

    var body: some View {
        let names = names, name = chosen.flatMap { names.contains($0) ? $0 : nil } ?? names.first
        let models = store.models.filter { $0.roleModel?.name == name }, film = film
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if let name, !models.isEmpty {
                    intro(name, names, models)
                    strokes(name, models)
                    videos(models)
                    add
                    credits(models)
                } else {
                    nobody
                }
            }
            .padding(edge)
            // A larger film may need a wider page.
            .frame(maxWidth: max(1080, film.height * 16 / 9 + 24 + 2 * edge))
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas)
        .background { GeometryReader { g in Color.clear.onAppear { window = g.size }.onChange(of: g.size) { _, new in window = new } } }
        .navigationTitle(isBehind ? CompareView.title : name.map { "Learn from \($0)" } ?? "Learn from a Pro")
        .onChange(of: store.sizeCommand) { _, new in if let new, !isBehind { setFilm(film.range.fitting(new.applied(to: film.height))) } }
        .removalDialog($removal)
    }

    // MARK: The film

    /// How high the film is: as chosen, and what is possible.
    private var film: (height: CGFloat, range: ClosedRange<CGFloat>) {
        func height(_ page: CGFloat) -> CGFloat { max(90, (page - 2 * edge - 24) * 9 / 16) }
        let range: ClosedRange<CGFloat> = .sizes(min(180, height(window.width)), height(window.width))
        return (range.fitting(store.layout[.film].map { $0 * window.height } ?? height(min(1080, window.width))), range)
    }

    /// Nil = back to the usual size.
    private func setFilm(_ new: CGFloat?) { store.layout[.film] = new.map { $0 / max(1, window.height) } }

    private func intro(_ name: String, _ names: [String], _ models: [SessionRecord]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle("Learn from \(name)", note: "First at full speed, then stroke by stroke in slow motion. The app measured these videos the same way as yours." + (areTurnsRead(models) ? " Only how far the body turns was read from the pictures by eye." : ""))
                if names.count > 1 {
                    Picker("Player", selection: Binding(get: { name }, set: { chosen = $0 })) { ForEach(names, id: \.self) { Text($0).tag($0) } }
                        .labelsHidden().fixedSize()
                }
            }
            let clips = clips(models)
            if !clips.isEmpty {
                let film = film
                VStack(spacing: 0) {
                    FilmCard(clips: clips, height: film.height).id(name)
                    ResizeGrip(axis: .vertical, name: "the film", size: film.height, range: film.range) { setFilm($0) }.padding(.bottom, -8)
                }
            }
        }
    }

    private func areTurnsRead(_ models: [SessionRecord]) -> Bool { models.contains { store.report(for: $0.id)?.settings.hasReadTurns == true } }

    /// What the film is cut from: videos of the same shape, those that come with the app first.
    private func clips(_ models: [SessionRecord]) -> [FilmClip] {
        let builtIn = models.filter { store.isBuiltIn($0.id) }
        let all = (builtIn.isEmpty ? Array(models.prefix(4)) : builtIn).compactMap { r in store.report(for: r.id).map { FilmClip(record: r, report: $0, url: store.videoURL(for: r)) } }
        return all.filter { $0.report.video.displaySize == all[0].report.video.displaySize && $0.report.video.orientationRaw == all[0].report.video.orientationRaw }
    }

    // MARK: Stroke by stroke

    @ViewBuilder private func strokes(_ name: String, _ models: [SessionRecord]) -> some View {
        let types = StrokeType.allCases.filter { t in t != .unknown && models.contains { $0.count(of: t) > 0 } }
        // First what the player has filmed too.
        let first = types.first { t in store.own.contains { !$0.isDemo && $0.count(of: t) > 0 } } ?? types.first
        if let shown = type.flatMap({ types.contains($0) ? $0 : nil }) ?? first {
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle("Next to yours", note: "The same moments of the same stroke. \(tapVerb) a picture to play both side by side.")
                if types.count > 1 {
                    ChoiceBar(choices: types.map { ($0, isNarrow ? $0.shortName : $0.displayName) }, selection: Binding(get: { shown }, set: { type = $0 })).frame(maxWidth: 620)
                }
                Lesson(type: shown, name: name, isNarrow: isNarrow).id("\(shown)\(name)")
            }
        }
    }

    // MARK: The videos

    private func videos(_ models: [SessionRecord]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("The whole videos", note: "With every stroke, speed and step the app found.")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: isNarrow ? 155 : 220, maximum: 340), spacing: 14)], spacing: 14) {
                ForEach(models) { record in
                    Button { store.open(record.id) } label: { SessionCard(record: record) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if store.isBuiltIn(record.id) { Button("Open") { store.open(record.id) } } else { SessionFileItems(record: record, removal: $removal) }
                        }
                }
            }
        }
    }

    private var add: some View {
        Card("Have another video of somebody who plays well?") {
            Text("Import it, and say in the next step who it is: a professional you filmed at a tournament, or your coach. It is measured the same way and shown on this page. It never counts as one of your sessions.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            addButton.buttonStyle(QuietButtonStyle())
        }
    }

    private var addButton: some View {
        Button("Import a Video to Learn From…") {
            store.importsRoleModel = RoleModel(name: store.models.first?.roleModel?.name ?? RoleModel.djokovic.name)
            store.importRequested = true
        }
    }

    private var nobody: some View {
        ContentUnavailableView {
            Label("Nobody to learn from yet", systemImage: "star")
        } description: {
            Text("Import a video of somebody who plays well: a professional you filmed at a tournament, or your coach. The app measures their strokes the same way as yours and puts both side by side.")
        } actions: {
            addButton.buttonStyle(AccentButtonStyle())
        }
        .frame(maxWidth: .infinity, minHeight: 420)
    }

    // MARK: Credits

    @ViewBuilder private func credits(_ models: [SessionRecord]) -> some View {
        let all = models.compactMap { $0.roleModel?.credit }
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Videos").font(.caption.weight(.semibold))
                ForEach(all, id: \.self) { c in
                    Text(Self.line(c)).fixedSize(horizontal: false, vertical: true)
                }
                Text("They are shown with the permission their authors give everybody through these licenses. Neither they nor the player have anything to do with this app.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .tint(Theme.accent)
        }
    }

    /// "“Title” by Author, CC BY-SA 2.0. Converted." with links to the source and the license.
    static func line(_ c: ReferenceClip.Credit) -> AttributedString {
        var title = AttributedString("“\(c.title)”"), license = AttributedString(c.license)
        title.link = c.source
        license.link = c.licenseURL
        return title + AttributedString(" by \(c.author), ") + license + AttributedString("." + (c.changes.map { " \($0)" } ?? ""))
    }
}

/// One kind of stroke: the pictures side by side, what to copy, and all numbers.
private struct Lesson: View {
    let type: StrokeType
    let name: String
    let isNarrow: Bool
    @Environment(SessionStore.self) private var store
    @Environment(\.speedUnit) private var unit

    /// The session the player picked to be compared.
    @State private var chosen: UUID?

    /// The sessions in which the player hit such a stroke, latest first. Those whose video was removed only if there is
    /// nothing else: they have numbers, but no pictures.
    private var sessions: [SessionRecord] {
        let all = store.own.filter { !$0.isDemo && $0.status == .ready && $0.count(of: type) > 0 }.sorted { $0.date > $1.date }
        let seen = all.filter { store.hasVideo($0.id) }
        return seen.isEmpty ? all : seen
    }

    /// The session shown: the one picked, else the latest with enough strokes for an average, else the latest.
    private var mine: (record: SessionRecord, report: AnalysisReport, strokes: [StrokeResult])? {
        let all = sessions
        guard let record = all.first(where: { $0.id == chosen }) ?? all.first(where: { $0.count(of: type) >= 3 }) ?? all.first, let report = store.report(for: record.id) else { return nil }
        let strokes = report.strokes.filter { $0.type == type }
        return strokes.isEmpty ? nil : (record, report, strokes)
    }

    var body: some View {
        let mine = mine, best = mine?.strokes.max { $0.score < $1.score }
        if let model = store.model(for: type, view: mine?.report.cameraView ?? .sideBack, name: name) {
            let videos = store.models.filter { $0.roleModel?.name == name }.compactMap { r in store.report(for: r.id).map { (record: r, report: $0) } }
            let comparison = ModelComparison(type, mine: mine?.strokes ?? [], theirs: videos.flatMap(\.report.strokes))
            pictures(model, mine.flatMap { m in best.map { (m.record, m.report, $0) } })
            if let mine {
                lessons(comparison, model, (mine.record, mine.report), videos)
            } else {
                Notice("Film a few \(type.displayName.lowercased())s of your own, and this page shows what \(model.name) does differently.", symbol: "video.badge.plus") {
                    Button("Import Video…") { store.importRequested = true }.buttonStyle(QuietButtonStyle())
                }
            }
            table(comparison, model, mine, videos)
        }
    }

    // MARK: Pictures

    private func pictures(_ model: ModelStroke, _ mine: (record: SessionRecord, report: AnalysisReport, stroke: StrokeResult)?) -> some View {
        let moments = model.stroke.keyMoments.filter { $0.kind != .start }, range: ClosedRange<CGFloat> = 110...460
        let width = range.fitting(store.layout[.lesson] ?? (isNarrow ? 150 : max(150, min(230, 960 / CGFloat(max(1, moments.count)) - 12)))).rounded()
        return Card {
            ScrollView(.horizontal, showsIndicators: hasSidewaysBar) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(moments) { m in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(type == .serve && m.kind == .trophy ? "Trophy position" : m.title).font(.subheadline.weight(.semibold))
                            Button { open(mine?.record, mine?.stroke, model, m.kind) } label: {
                                VStack(spacing: 8) {
                                    TaggedStill(tag: model.name, report: model.report, videoURL: model.videoURL, stroke: model.stroke, time: m.time)
                                    if let mine, let there = mine.stroke.moment(m.kind) {
                                        TaggedStill(tag: "You", isYours: true, report: mine.report, videoURL: store.videoURL(for: mine.record), stroke: mine.stroke, time: there.time)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .help(mine == nil ? "Look at it in the video" : "Play both side by side")
                            Text(Coaching.cue(for: m.kind, type: type)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(width: width)
                    }
                }
            }
            // One or two pictures of 3 by 4 above each other grow with it.
            ResizeGrip(axis: .vertical, name: "the pictures", size: width, range: range, gain: mine == nil ? 3.0 / 4 : 3.0 / 8, thickness: 14) { store.layout[.lesson] = $0 }.padding(.vertical, -6)
            if let mine, store.hasVideo(mine.record.id) {
                let whole = Button { open(mine.record, mine.stroke, model, nil) } label: { Label("Play Both Side by Side", systemImage: "play.fill").fixedSize() }.buttonStyle(AccentButtonStyle())
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { whole; which(mine.record).fixedSize() }
                    VStack(alignment: .leading, spacing: 8) { whole; which(mine.record) }
                }
                if mine.report.cameraView != model.report.cameraView {
                    Text("The two were filmed from different directions, so compare the positions of the body, not its outline.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Which session the player's own stroke comes from. With several there is a choice.
    @ViewBuilder private func which(_ record: SessionRecord) -> some View {
        let all = sessions
        HStack(spacing: 4) {
            if all.count > 1 {
                Text("Yours is the best one of").font(.caption).foregroundStyle(.secondary)
                Picker("Your session", selection: Binding(get: { record.id }, set: { chosen = $0 })) {
                    ForEach(all) { r in Text("\(r.title), \(r.count(of: type)) × \(type.displayName.lowercased())").tag(r.id) }
                }
                .labelsHidden().pickerStyle(.menu).controlSize(.small)
            } else {
                Text("Yours is the best one of “\(record.title)”.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func open(_ record: SessionRecord?, _ stroke: StrokeResult?, _ model: ModelStroke, _ moment: KeyMoment.Kind?) {
        guard let record, let stroke, store.hasVideo(record.id) else {
            store.requestedTime = moment.flatMap { model.stroke.moment($0)?.time } ?? model.stroke.contactTime
            return store.open(model.record.id, tab: type == .serve ? .serve : .strokes)
        }
        store.compare(StrokePair(a: .init(session: record.id, stroke: stroke.id), b: .init(session: model.record.id, stroke: model.stroke.id), type: type), at: moment)
    }

    // MARK: What to copy

    private typealias Example = (record: SessionRecord, report: AnalysisReport, stroke: StrokeResult)

    /// Of the strokes on which it can be seen what was measured, the one closest to the average.
    private func example(_ key: MetricKey, near average: Double, in videos: [(record: SessionRecord, report: AnalysisReport)]) -> Example? {
        let all = videos.flatMap { v in
            v.report.strokes.filter { $0.type == type }.compactMap { s in s.metric(key).flatMap { $0.reliability >= 0.4 ? (example: (v.record, v.report, s) as Example, off: abs($0.value - average)) : nil } }
        }
        return all.sorted { $0.off < $1.off }.first { $0.example.report.highlight(key, of: $0.example.stroke) != nil }?.example
    }

    /// A stroke of each that shows a measurement. Nil if it can't be seen on both.
    private func examples(_ row: ModelComparison.Row, _ mine: (record: SessionRecord, report: AnalysisReport), _ theirs: [(record: SessionRecord, report: AnalysisReport)]) -> (you: Example, they: Example)? {
        guard let a = row.mine, let b = row.theirs, let you = example(row.key, near: a.value, in: [mine]), let they = example(row.key, near: b.value, in: theirs) else { return nil }
        return (you, they)
    }

    /// Plays them side by side, stopped where it was measured.
    private func compare(_ key: MetricKey, _ you: Example, _ they: Example) {
        store.compare(StrokePair(a: .init(session: you.record.id, stroke: you.stroke.id), b: .init(session: they.record.id, stroke: they.stroke.id), type: type), at: key.moment(in: type), showing: key)
    }

    /// Both next to each other, with what was measured drawn on the body.
    private func pair(_ row: ModelComparison.Row, _ mine: (record: SessionRecord, report: AnalysisReport), _ theirs: [(record: SessionRecord, report: AnalysisReport)], _ name: String) -> AnyView? {
        guard let (you, they) = examples(row, mine, theirs) else { return nil }
        return AnyView(Button { compare(row.key, you, they) } label: {
            HStack(alignment: .top, spacing: 8) {
                TaggedStill(tag: "You", isYours: true, report: you.report, videoURL: store.videoURL(for: you.record), stroke: you.stroke, time: you.stroke.contactTime, mark: row.key)
                TaggedStill(tag: name, report: they.report, videoURL: store.videoURL(for: they.record), stroke: they.stroke, time: they.stroke.contactTime, mark: row.key)
            }
        }
        .buttonStyle(.plain)
        .allowsHitTesting(store.hasVideo(you.record.id))
        .help("Play both side by side")
        .accessibilityLabel("\(row.key.displayName): you and \(name). Play both side by side"))
    }

    private func lessons(_ comparison: ModelComparison, _ model: ModelStroke, _ mine: (record: SessionRecord, report: AnalysisReport), _ theirs: [(record: SessionRecord, report: AnalysisReport)]) -> some View {
        let advice = comparison.lessons(limit: 3), rows = advice.isEmpty ? comparison.differences(limit: 3) : advice
        let pairs = rows.map { pair($0, mine, theirs, model.name) }
        let about = pairs.contains { $0 != nil } ? "The numbers are averages, and each picture shows a stroke close to its average." + (store.hasVideo(mine.record.id) ? " Click two pictures to play them side by side." : "") : nil
        let calm = advice.isEmpty ? "You are on target or close to it in all of these, so nothing has to change. The ball may simply have come differently." : nil
        return Card(rows.isEmpty ? "Hardly any difference" : advice.isEmpty ? "Where you differ most" : "What to copy from \(model.name)",
                    subtitle: rows.isEmpty ? "In everything that could be measured in both, you are close to \(model.name)." : calm.map { c in about.map { c + " " + $0 } ?? c } ?? about) {
            ForEach(Array(zip(rows, pairs)), id: \.0.id) { row, pair in
                if row.id != rows.first?.id { Divider() }
                VStack(alignment: .leading, spacing: 10) {
                    Text(row.advice ?? row.key.displayName).font(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    if let pair {
                        let side = min(240, max(84, store.layout[.picture] ?? 130))
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .top, spacing: 14) {
                                pair.frame(width: 2 * side + 8)
                                VStack(alignment: .leading, spacing: 10) { numbers(row, model, mine.report); whatIsMarked(row.key) }.frame(minWidth: 280, idealWidth: 280, maxWidth: .infinity, alignment: .leading)
                            }
                            VStack(alignment: .leading, spacing: 10) { numbers(row, model, mine.report); pair.frame(maxWidth: 330); whatIsMarked(row.key) }
                        }
                    } else { numbers(row, model, mine.report) }
                }
            }
        }
    }

    @ViewBuilder private func whatIsMarked(_ key: MetricKey) -> some View { if let text = key.markText { MarkText(text).font(.caption) } }

    @ViewBuilder private func numbers(_ row: ModelComparison.Row, _ model: ModelStroke, _ report: AnalysisReport) -> some View {
        if let a = row.mine, let b = row.theirs, let gauge = QualityScorer.gauge(for: row.key, type: type) {
            VStack(alignment: .leading, spacing: 8) {
                TargetGauge(gauge: gauge, value: a.value, score: a.score, isOnTarget: a.isOnTarget(height: report.heightMeters, speed: unit), height: 10, model: b.value)
                FlowRow(spacing: 16) {
                    if row.advice != nil { Text(row.key.displayName).foregroundStyle(.secondary) }
                    Text("You ").foregroundStyle(.secondary) + Text(a.text(height: report.heightMeters, speed: unit)).bold()
                    HStack(spacing: 4) { ModelMark().frame(width: 11, height: 11); Text("\(model.name) ").foregroundStyle(.secondary) + Text(b.text(height: model.report.heightMeters, speed: unit)).bold() }
                    if let target = a.idealText(height: report.heightMeters, speed: unit) { Text("Target \(target)").foregroundStyle(.secondary) }
                }
                .font(.caption)
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Numbers

    private func table(_ comparison: ModelComparison, _ model: ModelStroke, _ mine: (record: SessionRecord, report: AnalysisReport, strokes: [StrokeResult])?, _ videos: [(record: SessionRecord, report: AnalysisReport)]) -> some View {
        let their = videos.flatMap(\.report.strokes).filter { $0.type == type }
        let scored = comparison.rows.filter { ($0.theirs?.score ?? $0.mine?.score) != nil || QualityScorer.belongs($0.key, to: type) }
        let ball = averageBall(their), myBall = averageBall(mine?.strokes ?? [])
        let seen = mine.flatMap { store.hasVideo($0.record.id) ? $0 : nil }
        let shows = Dictionary(uniqueKeysWithValues: scored.compactMap { r in show(r, seen.map { ($0.record, $0.report) }, videos).map { (r.key, $0) } })
        return Card("All numbers", subtitle: "Averages. " + (mine.map { "You: \(Format.count($0.strokes.count, "stroke")). " } ?? "") + "\(model.name): \(Format.count(their.count, "stroke"))."
                    + (shows.isEmpty ? "" : " \(tapVerb) a line with a pink circle to see it on \(seen == nil ? "the body" : "both bodies").")) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                GridRow {
                    Text("")
                    if mine != nil { Text("You").frame(maxWidth: column, alignment: .leading) }
                    HStack(spacing: 5) { ModelMark().frame(width: 11, height: 11); Text(model.name).lineLimit(1).minimumScaleFactor(0.8) }.frame(maxWidth: column, alignment: .leading)
                }
                .font(.subheadline.weight(.semibold))
                if ball != nil || myBall != nil {
                    line("Ball speed", nil, mine == nil ? nil : myBall ?? "–", ball ?? "–", hasDots: !shows.isEmpty)
                }
                ForEach(scored) { r in
                    let height = mine?.report.heightMeters ?? model.report.heightMeters
                    line(r.key.displayName, (r.mine ?? r.theirs)?.idealText(height: height, speed: unit).map { "Target \($0)" },
                         mine == nil ? nil : r.mine?.text(height: height, speed: unit) ?? "–", r.theirs?.text(height: model.report.heightMeters, speed: unit) ?? "–",
                         r.mine.map { ($0.score, $0.isOnTarget(height: height, speed: unit)) }, show: shows[r.key], hasDots: !shows.isEmpty)
                }
            }
            Text("Lengths are measured against each player’s own height. A dash means the camera could not see it.").font(.caption).foregroundStyle(.secondary)
        }
    }

    /// What a click on a line does: both strokes side by side, or without a video of the player's own, the role model's video. Nil
    /// if there is nothing to see.
    private func show(_ row: ModelComparison.Row, _ mine: (record: SessionRecord, report: AnalysisReport)?, _ theirs: [(record: SessionRecord, report: AnalysisReport)]) -> (() -> Void)? {
        if let mine { return examples(row, mine, theirs).map { pair in { compare(row.key, pair.you, pair.they) } } }
        guard let average = row.theirs?.value, let they = example(row.key, near: average, in: theirs) else { return nil }
        return {
            store.requestedSight = BodyMark(stroke: they.stroke.id, key: row.key)
            store.open(they.record.id, tab: type == .serve ? .serve : .strokes)
        }
    }

    /// "104 km/h", or "≈ 104 km/h" if one of them is only a rough estimate, and of how many strokes it is known if not of all.
    private func averageBall(_ strokes: [StrokeResult]) -> String? {
        let known = strokes.filter { $0.ballSpeed != nil }
        guard let mean = Stats.mean(known.compactMap(\.ballSpeed)) else { return nil }
        return (known.contains { $0.ballSpeedIsRough == true } ? "≈ " : "") + unit.format(mean) + (known.count < strokes.count ? " (\(known.count) of \(strokes.count))" : "")
    }

    /// The numbers are short: on a phone the names get the room.
    private var column: CGFloat { isNarrow ? 88 : .infinity }

    /// - Parameter show: shows it on the body; nil = there is nothing to see.
    @ViewBuilder private func line(_ name: String, _ note: String?, _ mine: String?, _ theirs: String, _ mark: (score: Double?, isOnTarget: Bool?)? = nil, show: (() -> Void)? = nil, hasDots: Bool) -> some View {
        Divider()
        GridRow(alignment: .firstTextBaseline) {
            Group {
                if let show {
                    Button(action: show) { MeasureName(name: name, note: note, canShow: true) }.buttonStyle(.plain).findable("number \(name)").help("Show it on the body")
                } else { MeasureName(name: name, note: note, canShow: false, hasDots: hasDots) }
            }
            .frame(maxWidth: 280, alignment: .leading)
            if let mine {
                HStack(spacing: 6) {
                    if let mark { CheckIcon(score: mark.score, isOnTarget: mark.isOnTarget).font(.callout) }
                    Text(mine).font(.callout).monospacedDigit().lineLimit(isNarrow ? 2 : 1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: column, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { show?() }
            }
            Text(theirs).font(.callout.weight(.semibold)).monospacedDigit().lineLimit(isNarrow ? 2 : 1).minimumScaleFactor(0.8)
                .frame(maxWidth: column, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { show?() }
        }
    }
}

/// A picture of a stroke with the name of who plays it.
struct TaggedStill: View {
    let tag: String
    /// The player, not the one to learn from.
    var isYours = false
    let report: AnalysisReport
    let videoURL: URL
    let stroke: StrokeResult
    let time: Double
    /// A measurement to show on the body, in the picture in which it was made.
    var mark: MetricKey?

    var body: some View {
        let still = StrokeStill(report: report, videoURL: videoURL, stroke: stroke, time: time, mark: mark)
        Group {
            // Where something is marked on the body, nothing may lie on top of it.
            if mark != nil { VStack(alignment: .leading, spacing: 5) { still; label } } else { still.overlay(alignment: .bottomLeading) { label.padding(6) } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tag), \(Format.clock(time))")
    }

    private var label: some View {
        Text(tag).font(.caption2.weight(.semibold)).foregroundStyle(isYours ? .black : .white).lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(isYours ? AnyShapeStyle(Theme.ball) : AnyShapeStyle(Theme.court)))
    }
}

/// On the start page: the way to the role model.
struct LearnTeaser: View {
    let isNarrow: Bool
    @Environment(SessionStore.self) private var store

    var body: some View {
        if let name = store.models.first?.roleModel?.name, let model = [StrokeType.forehand, .serve, .backhand].lazy.compactMap({ store.model(for: $0, view: .sideBack, name: name) }).first {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Learn from \(name)", note: "A few minutes of film in slow motion, stroke by stroke, and next to your own.")
                Button { store.selection = .learn } label: {
                    HStack(spacing: 10) {
                        ForEach(model.stroke.keyMoments.filter { $0.kind != .start }.prefix(isNarrow ? 3 : 5)) { m in
                            StrokeStill(report: model.report, videoURL: model.videoURL, stroke: model.stroke, time: m.time).frame(maxWidth: 150)
                        }
                        if !isNarrow {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("See what \(model.name) does differently").font(.headline)
                                Text("Both of you side by side, moment by moment, and what to copy first.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                                Text("Watch").font(.body.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 8).background(Capsule().fill(Theme.accent))
                            }
                            .padding(.leading, 8)
                            Spacer(minLength: 0)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardBackground()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
