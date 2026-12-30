import SwiftUI
import AVFoundation
import TennisKit

/// Two strokes side by side, in step with each other: the hit happens at the same moment in both.
struct CompareView: View {
    static let title = "Compare"
    @Environment(SessionStore.self) private var store
    @State private var playback = PairPlayback()
    @State private var layers: OverlayRenderer.Layers = [.body, .ball, .swing]
    @State private var mirrored = false

    var body: some View {
        VStack(spacing: 0) {
            if store.cameFrom != nil { WayBack() }
            page
        }
        .background(Theme.canvas)
        .navigationTitle(Self.title)
    }

    private var page: some View {
        let a = store.compared(store.comparison.a), b = store.compared(store.comparison.b), videos = store.comparable
        let marks = MetricKey.allCases.filter { k in [a, b].contains { $0?.shows(k) == true } }
        return GeometryReader { geo in
            let isNarrow = geo.size.width < 640, edge: CGFloat = isNarrow ? 14 : 20, (pane, heights) = pane(in: geo.size, edge: edge, isNarrow: isNarrow)
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: isNarrow ? 12 : 14) {
                        if videos.isEmpty {
                            nothingYet
                        } else {
                            KindBar(videos: videos, selected: store.comparison.type) { store.compareKind($0) }
                            ideas
                            HStack(alignment: .top, spacing: isNarrow ? 8 : 12) {
                                SideChooser(side: .a, item: a, isNarrow: isNarrow)
                                SideChooser(side: .b, item: b, isNarrow: isNarrow)
                            }
                            VStack(spacing: 0) {
                                stage(a, b, pane, marks)
                                ResizeGrip(axis: .vertical, name: "the pictures", size: pane.height, range: heights) { setHeight($0, in: geo.size) }
                                    .padding(.bottom, -8)
                            }
                            .id(Self.pictures)
                            .background { GeometryReader { g in Color.clear.onAppear { place.isSeen = isSeen(g, geo) }.onChange(of: isSeen(g, geo)) { _, new in place.isSeen = new } } }
                            if let a, let b {
                                ComparisonTable(a: a, b: b, marks: marks, mark: playback.mark) { key in
                                    playback.show(key, a, b)
                                    // From further down the pictures can't be seen.
                                    if !place.isSeen { glide { scroll.scrollTo(Self.pictures, anchor: .top) } }
                                }
                                Text(a.report.cameraView == b.report.cameraView
                                     ? "Both were filmed from the same direction, so the numbers can be compared."
                                     : "These were filmed from different directions. Some measurements depend on that, so compare the numbers with care.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(edge)
                    // Larger pictures may need a wider page.
                    .frame(maxWidth: max(1080, 2 * pane.width + 34) + 2 * edge)
                    .frame(maxWidth: .infinity)
                }
                .coordinateSpace(.named(Self.page))
            }
            .onChange(of: store.sizeCommand) { _, new in if let new { setHeight(heights.fitting(new.applied(to: pane.height)), in: geo.size) } }
        }
        .onAppear { store.checkComparison() }
        .onDisappear { playback.unload() }
        .task(id: LoadID(a: store.comparison.a, b: store.comparison.b, madeA: a?.report.createdAt, madeB: b?.report.createdAt)) {
            // A left-hander next to a right-hander: in a mirror both hit with the same hand.
            if let a, let b { mirrored = a.report.handedness != b.report.handedness }
            playback.load(a, b, at: store.requestedMoment ?? .contact, showing: store.requestedMark)
            store.requestedMoment = nil
            store.requestedMark = nil
        }
    }

    private static let page = "page", pictures = "pictures"
    /// Whether both pictures are in the window. It changes while the page is scrolled, and nothing has to be drawn again for it.
    private final class Place { var isSeen = true }
    @State private var place = Place()

    private func isSeen(_ pictures: GeometryProxy, _ window: GeometryProxy) -> Bool {
        let frame = pictures.frame(in: .named(Self.page))
        // The controls below them may be cut off.
        return frame.minY > -20 && frame.maxY < window.size.height + 110
    }

    private struct LoadID: Equatable { var a: StrokePair.Pick?; var b: StrokePair.Pick?; var madeA: Date?; var madeB: Date? }

    private var nothingYet: some View {
        ContentUnavailableView {
            Label("Nothing to compare yet", systemImage: "rectangle.split.2x1")
        } description: {
            Text("As soon as a video with strokes is analyzed, you can put two of them side by side: your best and your weakest serve, or today and a month ago.")
        } actions: {
            Button("Open an Example") { store.createDemo(.serves, view: .side) }.buttonStyle(AccentButtonStyle())
        }
        .frame(maxWidth: .infinity, minHeight: 360)
    }

    // MARK: Ideas

    private struct Idea: Identifiable { var id: String { title }; var title: String; var symbol: String; var pair: () -> StrokePair? }

    /// Pairs worth looking at, for the kind of stroke that is chosen.
    private var suggestions: [Idea] {
        guard let type = store.comparison.type ?? store.compared(store.comparison.a)?.stroke.type, type != .unknown else { return [] }
        var out: [Idea] = []
        let mine = store.comparable.filter { $0.roleModel == nil && $0.count(of: type) > 0 }, real = mine.filter { !$0.isDemo }.sorted { $0.date < $1.date }
        // An average over a few strokes says more than a single one.
        if let own = real.last(where: { $0.count(of: type) >= 3 }) ?? real.last, let model = store.model(for: type, view: own.cameraView ?? .sideBack) {
            out.append(Idea(title: "You and \(model.name)", symbol: "star") {
                StrokePair(a: store.bestPick(in: own.id, of: type), b: .init(session: model.record.id, stroke: model.stroke.id), type: type)
            })
        }
        // In the video that is being compared, else in the latest.
        let shown = [store.comparison.a, store.comparison.b].compactMap { $0?.session }
        if let video = mine.first(where: { shown.contains($0.id) && $0.count(of: type) > 1 }) ?? real.last(where: { $0.count(of: type) > 1 }) ?? mine.first(where: { $0.count(of: type) > 1 }) {
            out.append(Idea(title: "Best and weakest", symbol: "arrow.up.arrow.down") {
                StrokePair(a: store.bestPick(in: video.id, of: type), b: store.bestPick(in: video.id, of: type, weakest: true), type: type)
            })
        }
        if let first = real.first, let last = real.last, first.id != last.id {
            out.append(Idea(title: "First and latest video", symbol: "calendar") {
                StrokePair(a: store.bestPick(in: first.id, of: type), b: store.bestPick(in: last.id, of: type), type: type)
            })
        }
        return out
    }

    private var ideas: some View {
        FlowRow(spacing: 8, lineSpacing: 8) {
            ForEach(suggestions) { idea in
                Button { if let pair = idea.pair() { store.comparison = pair } } label: { Label(idea.title, systemImage: idea.symbol) }
            }
            Button {
                let old = store.comparison
                store.comparison = StrokePair(a: old.b, b: old.a, type: old.type)
            } label: { Label("Swap", systemImage: "arrow.left.arrow.right") }
                .help("Swap A and B")
        }
        .buttonStyle(QuietButtonStyle())
    }

    // MARK: The two videos

    /// The size of each picture, and how high it can be. Unless the player wants it otherwise, everything from the choice down to
    /// the controls fits into the window, if it isn't very low.
    private func pane(in window: CGSize, edge: CGFloat, isNarrow: Bool) -> (size: CGSize, heights: ClosedRange<CGFloat>) {
        func width(_ page: CGFloat) -> CGFloat { max(80, (min(page, window.width - 2 * edge) - 24 - 10) / 2) }
        let usual = width(1080), full = usual / 0.8, all = width(.infinity)
        // Nothing is gained by pictures that don't fit into the window, or are much higher than wide.
        let heights: ClosedRange<CGFloat> = .sizes(isNarrow ? 140 : 200, min(all / 0.55, max(300, window.height - 120)))
        let height = store.layout[.comparison].map { $0 * window.height } ?? (isNarrow ? full : min(full, max(300, window.height - 408)))
        let fitting = heights.fitting(height).rounded()
        return (CGSize(width: min(all, max(usual, fitting * 0.8)).rounded(.down), height: fitting), heights)
    }

    /// Nil = back to the usual size.
    private func setHeight(_ new: CGFloat?, in window: CGSize) { store.layout[.comparison] = new.map { $0 / max(1, window.height) } }

    private func stage(_ a: ComparedStroke?, _ b: ComparedStroke?, _ size: CGSize, _ marks: [MetricKey]) -> some View {
        // In steps, so that the pictures don't change with every point the window grows.
        let aspect = Double((size.width / size.height * 20).rounded() / 20)
        let crops: (a: CGRect, b: CGRect)? = a.flatMap { a in b.map { AnalysisReport.closeUps((a.report, a.stroke), ($0.report, $0.stroke), showing: playback.mark, aspect: aspect) } }
        return VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                pane(.a, a, playback.a, crops?.a, size, aspect, mirrored: false)
                pane(.b, b, playback.b, crops?.b, size, aspect, mirrored: mirrored)
            }
            PairControls(playback: playback, layers: $layers, mirrored: $mirrored, a: a, b: b, marks: marks).disabled(a == nil && b == nil)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.stage))
        .environment(\.colorScheme, .dark)
    }

    private func pane(_ which: StrokePair.Side, _ item: ComparedStroke?, _ side: PairPlayback.Side, _ crop: CGRect?, _ size: CGSize, _ aspect: Double, mirrored: Bool) -> some View {
        ZStack {
            Color.black
            if let item {
                CroppedPlayer(item: item, side: side, crop: crop ?? item.report.closeUp(of: item.stroke, aspect: aspect) ?? CGRect(origin: .zero, size: item.report.video.displaySize), layers: layers,
                              mark: playback.mark, isPlaying: playback.isPlaying, isMirrored: mirrored)
                    .scaleEffect(x: mirrored ? -1 : 1)
            } else {
                Text("Choose video \(which.letter) above").font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(height: size.height)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        // On a small picture there are the feet at the bottom.
        .overlay(alignment: .topLeading) {
            HStack(spacing: 6) {
                LetterBadge(side: which)
                if size.width < 240, let item { SideClock(item: item, side: side, isShort: true) }
            }
            .padding(8)
        }
        .overlay(alignment: .bottomLeading) {
            if size.width >= 240, let item { SideClock(item: item, side: side).padding(8) }
        }
    }
}

/// Leads from the comparison back to the video it was opened from, exactly to where the player was.
private struct WayBack: View {
    @Environment(SessionStore.self) private var store

    private var place: (text: String, stroke: StrokePair.Pick?)? {
        if case .session? = store.cameFrom { return store.leftOff }
        return nil
    }

    var body: some View {
        // Where there is little room, the way back comes first.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { back; was; Spacer(minLength: 0); compare }
            HStack(spacing: 12) { back; Spacer(minLength: 0); compare }
            HStack(spacing: 12) { back; Spacer(minLength: 0) }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Theme.raised)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var back: some View {
        Button { store.goBack() } label: { Label("Back to \(store.cameFromTitle ?? "the video")", systemImage: "chevron.left").lineLimit(1) }
            .buttonStyle(AccentButtonStyle())
            .help("Back to where you left off")
    }

    @ViewBuilder private var was: some View {
        if let place { Text("You were at \(place.text)").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
    }

    /// Whoever comes here by the list at the side may want just the stroke they were looking at.
    @ViewBuilder private var compare: some View {
        if let pick = place?.stroke, store.comparison.a != pick, store.comparison.b != pick, let stroke = store.compared(pick) {
            Button("Compare \(stroke.name)") { store.compareNext(to: pick) }.buttonStyle(QuietButtonStyle()).fixedSize()
        }
    }
}

// MARK: - Choosing

extension SessionStore {
    /// Videos whose strokes can be put side by side.
    var comparable: [SessionRecord] { own.filter { $0.status == .ready && ($0.strokeCount ?? 0) > 0 && hasVideo($0.id) } + models }

    func compared(_ pick: StrokePair.Pick?) -> ComparedStroke? {
        guard let pick, let record = record(pick.session), record.status == .ready, hasVideo(pick.session), let report = report(for: pick.session),
              let stroke = report.strokes.first(where: { $0.id == pick.stroke }) else { return nil }
        return ComparedStroke(record: record, report: report, stroke: stroke, videoURL: videoURL(for: record))
    }

    /// The best stroke in a video (or the weakest), of one kind if given.
    func bestPick(in id: UUID, of type: StrokeType?, weakest: Bool = false, except: StrokePair.Pick? = nil) -> StrokePair.Pick? {
        let all = (report(for: id)?.strokes ?? []).filter { (type == nil || $0.type == type) && except != .init(session: id, stroke: $0.id) }
        return (weakest ? all.min { $0.score < $1.score } : all.max { $0.score < $1.score }).map { .init(session: id, stroke: $0.id) }
    }

    /// Something to start with, and nothing that isn't there any more.
    func checkComparison() {
        let a = compared(comparison.a), b = compared(comparison.b)
        guard a != nil || b != nil else { return suggestComparison() }
        if a == nil { comparison.a = nil }
        if b == nil { comparison.b = nil }
        // The kind of a stroke may have been corrected since.
        if let type = comparison.type, [a, b].compactMap({ $0?.stroke.type }).contains(where: { $0 != type }) { comparison.type = nil }
    }

    /// The latest video, and of it what there is most of, next to somebody who does it well.
    private func suggestComparison() {
        let mine = comparable.filter { $0.roleModel == nil }, latest = mine.filter { !$0.isDemo }.max { $0.date < $1.date } ?? mine.first
        let type = (latest ?? models.first)?.byType?.filter { $0.type != .unknown }.max { $0.count < $1.count }?.type
        var pair = StrokePair(type: type)
        if let latest { pair.a = bestPick(in: latest.id, of: type) }
        if let type, latest?.isDemo != true, let model = model(for: type, view: latest?.cameraView ?? .sideBack) { pair.b = .init(session: model.record.id, stroke: model.stroke.id) }
        if pair.b == nil, let latest { pair.b = bestPick(in: latest.id, of: type, weakest: true, except: pair.a) }
        comparison = pair
    }

    /// Puts strokes of one kind next to each other, from the same videos if they have some. Nil = any stroke next to any other.
    func compareKind(_ type: StrokeType?) {
        var pair = comparison
        pair.type = type
        if let type {
            for side in [StrokePair.Side.a, .b] where compared(pair[side])?.stroke.type != type {
                pair[side] = replacement(for: pair[side], on: side, of: type, except: pair[side.other])
            }
        }
        comparison = pair
    }

    /// A stroke of another kind: from the same video, else from the same player, else from whoever has one.
    private func replacement(for old: StrokePair.Pick?, on side: StrokePair.Side, of type: StrokeType, except: StrokePair.Pick?) -> StrokePair.Pick? {
        if let old, let pick = bestPick(in: old.session, of: type, except: except) { return pick }
        let who = record(old?.session)?.roleModel, wantsModel = who != nil || (old == nil && side == .b)
        func someModel() -> StrokePair.Pick? {
            let view = compared(except)?.report.cameraView ?? .sideBack
            return (model(for: type, view: view, name: who?.name) ?? model(for: type, view: view)).map { .init(session: $0.record.id, stroke: $0.stroke.id) }
        }
        func ownOne() -> StrokePair.Pick? {
            // The player's own videos before the examples, the latest first.
            comparable.filter { $0.roleModel == nil && $0.count(of: type) > 0 }.sorted { ($0.isDemo ? 0 : 1, $0.date) > ($1.isDemo ? 0 : 1, $1.date) }
                .lazy.compactMap { self.bestPick(in: $0.id, of: type, except: except) }.first
        }
        let found = wantsModel ? someModel() ?? ownOne() : ownOne() ?? someModel()
        return found == except ? nil : found
    }

    /// Takes another video for one side. If it has no stroke of the chosen kind, any kind is allowed from then on.
    func compareVideo(_ id: UUID, on side: StrokePair.Side) {
        guard let record = record(id) else { return }
        var pair = comparison
        if let type = pair.type, record.count(of: type) == 0 { pair.type = nil }
        let other = pair[side.other]
        // Like is best compared with like.
        let kind = pair.type ?? compared(other).map(\.stroke.type).flatMap { record.count(of: $0) > 0 ? $0 : nil }
        pair[side] = bestPick(in: id, of: kind, except: other) ?? bestPick(in: id, of: kind)
        comparison = pair
    }

    /// Takes another stroke for one side. If it is the other side's, the two change places.
    func compareStroke(_ pick: StrokePair.Pick, on side: StrokePair.Side) {
        var pair = comparison
        if pair[side.other] == pick { pair[side.other] = pair[side] }
        pair[side] = pick
        comparison = pair
    }
}

/// A stroke with everything needed to show it.
struct ComparedStroke {
    var record: SessionRecord
    var report: AnalysisReport
    var stroke: StrokeResult
    var videoURL: URL
    var name: String { "\(stroke.type.displayName) \(report.number(of: stroke))" }
    /// How many seconds of the video one real second takes.
    var factor: Double { max(1, report.settings.slowMotionFactor) }
    /// Whether it can be seen on the body what was measured.
    func shows(_ key: MetricKey) -> Bool { report.highlight(key, of: stroke) != nil }
}

/// Which of the two.
struct LetterBadge: View {
    let side: StrokePair.Side
    var size: CGFloat = 24
    var body: some View {
        Text(side.letter).font(.figure(size * 0.62)).foregroundStyle(.black).frame(width: size, height: size).background(Circle().fill(Theme.ball))
            .accessibilityHidden(true)
    }
}

/// The kind of stroke both sides show.
private struct KindBar: View {
    let videos: [SessionRecord]
    let selected: StrokeType?
    let choose: (StrokeType?) -> Void

    var body: some View {
        let kinds = StrokeType.allCases.filter { t in t != .unknown && videos.contains { $0.count(of: t) > 0 } }
        let row = HStack(spacing: 8) {
            ForEach(kinds) { t in button(t.displayName, videos.filter { $0.count(of: t) > 0 }.count, t) }
            button("Any stroke", videos.count, nil)
        }
        ViewThatFits(in: .horizontal) {
            row
            ScrollViewReader { scroll in
                ScrollView(.horizontal, showsIndicators: hasSidewaysBar) { row.padding(1) }
                    .onAppear { scroll.scrollTo(selected?.rawValue ?? "any", anchor: .center) }
                    .onChange(of: selected) { _, new in withAnimation { scroll.scrollTo(new?.rawValue ?? "any", anchor: .center) } }
            }
        }
    }

    private func button(_ title: String, _ count: Int, _ type: StrokeType?) -> some View {
        let on = selected == type
        return Button { choose(type) } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    if let type { Circle().fill(Theme.color(for: type)).frame(width: 9, height: 9) }
                    Text(title).font(.callout.weight(.semibold))
                }
                Text(Format.count(count, "video")).font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize()
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? Theme.surface : Theme.raised))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Theme.accent : Theme.hairline, lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(type?.rawValue ?? "any")
        .help(type == nil ? "Put any two strokes side by side" : "Compare \(title.lowercased())s")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Chooses the video of one side, and the stroke in it.
private struct SideChooser: View {
    let side: StrokePair.Side
    let item: ComparedStroke?
    let isNarrow: Bool
    @Environment(SessionStore.self) private var store
    @State private var isChoosing = false

    var body: some View {
        VStack(alignment: .leading, spacing: isNarrow ? 8 : 10) {
            Button { isChoosing = true } label: { video }
                .buttonStyle(.plain)
                .help("Choose another video for \(side.letter)")
                .accessibilityLabel("Video \(side.letter): \(item?.record.title ?? "not chosen")")
                .popover(isPresented: $isChoosing, arrowEdge: .bottom) {
                    VideoChooser(side: side, current: item?.record.id, type: store.comparison.type) { store.compareVideo($0, on: side) }
                        .environment(store)
                }
            if let item { strokes(item) } else {
                Text("Then its strokes appear here.").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: isNarrow ? 40 : 53, alignment: .leading).padding(.leading, 4)
            }
        }
        .padding(isNarrow ? 8 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }

    private var video: some View {
        HStack(spacing: isNarrow ? 7 : 10) {
            LetterBadge(side: side, size: isNarrow ? 22 : 26)
            if let item, !isNarrow {
                SessionThumbnail(record: item.record).frame(width: 66, height: 42).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            // The arrow alone says it, too, where the name needs the room.
            ViewThatFits(in: .horizontal) {
                if !isNarrow {
                    HStack(spacing: 10) {
                        name(isShort: false)
                        Spacer(minLength: 0)
                        Text(item == nil ? "Choose" : "Change").font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent)
                    }
                }
                name(isShort: false).frame(maxWidth: .infinity, alignment: .leading)
                name(isShort: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
        }
        .frame(minHeight: isNarrow ? nil : 42)
        .padding(isNarrow ? 7 : 8)
        .innerBackground()
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline))
        .contentShape(Rectangle())
    }

    /// The video's name, and below it when it was filmed and what is in it; `isShort`: only what is in it.
    private func name(isShort: Bool) -> some View {
        let kinds = item?.record.kinds(of: store.comparison.type)
        return VStack(alignment: .leading, spacing: 1) {
            Text(item?.record.comparedTitle ?? "Choose a video").font(.callout.weight(.semibold)).lineLimit(1)
            Text(kinds.map { isShort ? $0 : "\(item?.record.when ?? "") · \($0)" } ?? "Yours, or one to learn from").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func strokes(_ item: ComparedStroke) -> some View {
        let type = store.comparison.type, all = item.report.strokes.filter { type == nil || $0.type == type }
        let other = store.comparison[side.other]
        return StrokeRow(strokes: all, selected: item.stroke.id, spacing: 6) { s in
            let pick = StrokePair.Pick(session: item.record.id, stroke: s.id), on = item.stroke.id == s.id
            Button { store.compareStroke(pick, on: side) } label: {
                StrokeTag(report: item.report, stroke: s, isOn: on, isSmall: isNarrow, shownAs: other == pick ? side.other : nil)
            }
            .buttonStyle(.plain)
            .help(other == pick ? "This is \(side.other.letter). \(tapVerb) to swap the two." : "Show this stroke")
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        }
        // Another video starts with its own chosen stroke in sight, even if that has the same number.
        .id(item.record.id)
    }
}

private extension SessionRecord {
    /// "Djokovic: Forehands from the baseline"
    var comparedTitle: String { roleModel.map { "\($0.shortName): \(title)" } ?? title }
    var when: String { isDemo ? "Example" : date.formatted(date: .abbreviated, time: .omitted) }

    /// "6 forehands, 2 backhands", or only those of one kind.
    func kinds(of type: StrokeType? = nil) -> String {
        let all = (byType ?? []).filter { type == nil || $0.type == type }
        return all.isEmpty ? "no strokes" : all.map { Format.count($0.count, $0.type.displayName.lowercased()) }.joined(separator: ", ")
    }
}

/// All videos to choose from, with what is in them.
struct VideoChooser: View {
    let side: StrokePair.Side
    let current: UUID?
    /// The kind of stroke that is compared; nil = any.
    let type: StrokeType?
    let choose: (UUID) -> Void
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private struct Part: Identifiable { var id: String { title }; var title: String; var videos: [SessionRecord] }

    private var all: [SessionRecord] { store.library + store.sessions }

    private var parts: [Part] {
        let words = search.trimmingCharacters(in: .whitespaces)
        let shown = all.filter { words.isEmpty || $0.comparedTitle.localizedCaseInsensitiveContains(words) }
        // Those with the chosen kind of stroke first, those that can't be compared last; otherwise the latest first.
        func rank(_ r: SessionRecord) -> Int { reason(r) != nil ? 0 : type == nil || r.count(of: type!) > 0 ? 2 : 1 }
        func sorted(_ list: [SessionRecord]) -> [SessionRecord] { list.sorted { (rank($0), $0.date) > (rank($1), $1.date) } }
        return [Part(title: "Your videos", videos: sorted(shown.filter { !$0.isDemo && $0.roleModel == nil })),
                Part(title: "To learn from", videos: sorted(shown.filter { $0.roleModel != nil })),
                Part(title: "Examples", videos: sorted(shown.filter(\.isDemo)))].filter { !$0.videos.isEmpty }
    }

    /// Why a video can't be compared; nil = it can.
    private func reason(_ r: SessionRecord) -> String? {
        switch r.status {
        case .review: return "Waiting for rally review"
        case .analyzing: return "Still being analyzed"
        case .failed: return "Its analysis didn’t finish"
        case .ready: return !store.hasVideo(r.id) ? "The video was removed" : (r.strokeCount ?? 0) == 0 ? "No strokes in it" : nil
        }
    }

    var body: some View {
        let parts = parts
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                LetterBadge(side: side)
                Text("Choose a video").font(.headline)
                Spacer(minLength: 0)
                #if os(iOS)
                Button("Done") { dismiss() }
                #endif
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            if all.count > 12 {
                TextField("Search", text: $search, prompt: Text("Search by name")).textFieldStyle(.roundedBorder).padding(.horizontal, 14).padding(.bottom, 10)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(parts) { part in
                        Text(part.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(part.videos) { row($0) }
                    }
                    if parts.isEmpty { Text("No video with this name.").font(.callout).foregroundStyle(.secondary).padding(14) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 8)
            }
            Divider()
            Button {
                dismiss()
                store.importRequested = true
            } label: { Label("Import Another Video…", systemImage: "plus") }
                .buttonStyle(QuietButtonStyle())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
        #if os(macOS)
        .frame(width: 420, height: min(560, 130 + CGFloat(parts.count) * 32 + CGFloat(parts.reduce(0) { $0 + $1.videos.count }) * 72))
        #else
        .frame(minWidth: 320, idealWidth: 400, minHeight: 360, idealHeight: 560)
        .presentationDetents([.medium, .large])
        #endif
    }

    private func row(_ r: SessionRecord) -> some View {
        let reason = reason(r), lacks = type.map { r.count(of: $0) == 0 } ?? false
        return Button {
            choose(r.id)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                SessionThumbnail(record: r).frame(width: 84, height: 52).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.title).font(.callout.weight(.semibold)).lineLimit(1)
                    Text([r.roleModel?.shortName ?? r.when, r.duration.map(Format.length)].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text(reason ?? (lacks ? "No \(type!.displayName.lowercased()): " : "") + (reason == nil ? r.kinds() : "")).font(.caption).foregroundStyle(lacks || reason != nil ? .secondary : .primary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if r.id == current { Image(systemName: "checkmark").font(.callout.weight(.bold)).foregroundStyle(Theme.accent) }
            }
            .opacity(reason != nil ? 0.5 : lacks ? 0.75 : 1)
        }
        .buttonStyle(RowButtonStyle())
        .disabled(reason != nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(r.id == current ? .isSelected : [])
    }
}

/// A row of a list one can click, which shows it under the pointer.
private struct RowButtonStyle: ButtonStyle {
    @State private var isOver = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(!isEnabled ? 0 : configuration.isPressed ? 0.12 : isOver ? 0.06 : 0)))
            .contentShape(Rectangle())
            .onHover { isOver = $0 }
            .padding(.horizontal, 6)
    }
}

/// The part of a video around the player, with the analysis on top.
private struct CroppedPlayer: View {
    let item: ComparedStroke
    let side: PairPlayback.Side
    let crop: CGRect
    let layers: OverlayRenderer.Layers
    let mark: MetricKey?
    let isPlaying: Bool
    let isMirrored: Bool
    /// Until the player has its first picture. It knows what it shows: the pane may have another shape, or another stroke, by now.
    @State private var poster: (id: PosterID, image: CGImage)?

    var body: some View {
        GeometryReader { geo in
            let video = item.report.video.displaySize, k = min(geo.size.width / crop.width, geo.size.height / crop.height)
            ZStack(alignment: .topLeading) {
                if let poster, poster.id.url == id.url, poster.id.time == id.time {
                    Image(decorative: poster.image, scale: 1).resizable()
                        .frame(width: poster.id.crop.width * k, height: poster.id.crop.height * k)
                        .offset(x: (poster.id.crop.minX - crop.minX) * k, y: (poster.id.crop.minY - crop.minY) * k)
                }
                PlayerSurface(player: side.player)
                    .frame(width: video.width * k, height: video.height * k)
                    .offset(x: -crop.minX * k, y: -crop.minY * k)
                // The letter and the clock lie on top of it.
                OverlayCanvas(report: item.report, time: { side.time }, layers: layers, crop: crop, mark: mark.map { BodyMark(stroke: item.stroke.id, key: $0) },
                              isPlaying: isPlaying, isMirrored: isMirrored, margin: 34)
                    .frame(width: crop.width * k, height: crop.height * k)
            }
            .frame(width: crop.width * k, height: crop.height * k, alignment: .topLeading)
            .clipped()
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .allowsHitTesting(false)
        .task(id: id) {
            let image = await Stills.shared.image(item.videoURL, at: id.time, crop: crop, size: item.report.video.displaySize, longSide: 900)
            if !Task.isCancelled { poster = image.map { (id, $0) } }
        }
        .accessibilityLabel("\(item.name) of \(item.record.title)")
    }
    private var id: PosterID { PosterID(url: item.videoURL, time: side.opening, crop: crop) }
    private struct PosterID: Hashable { var url: URL, time: Double, crop: CGRect }
}

private struct SideClock: View {
    let item: ComparedStroke
    let side: PairPlayback.Side
    /// Only the time.
    var isShort = false
    var body: some View {
        let t = side.time
        HStack(spacing: 6) {
            if !isShort, let phase = item.stroke.phase(at: t) { Text(phase).fontWeight(.semibold) }
            Text(item.report.beforeHit(t, item.stroke)).monospacedDigit().foregroundStyle(.white.opacity(0.8))
        }
        .font(.caption)
        .foregroundStyle(.white)
        .lineLimit(1)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(.black.opacity(0.55)))
        .allowsHitTesting(false)
    }
}

// MARK: - Playing two videos in step

/// Plays two strokes so that both hits happen at the same moment, at the same speed even if one is slow motion.
@MainActor
@Observable
final class PairPlayback {
    @MainActor
    @Observable
    final class Side {
        let player = AVPlayer()
        /// Video time shown at the moment, s.
        var time = 0.0
        /// The one it opened with.
        fileprivate(set) var opening = 0.0
        @ObservationIgnored var contact = 0.0
        @ObservationIgnored var factor = 1.0
        @ObservationIgnored var duration = 0.0
        @ObservationIgnored var isLoaded = false
        @ObservationIgnored var observer: Any?
        /// The video time for a moment counted from the hit in real seconds.
        func videoTime(_ t: Double) -> Double { contact + t * factor }

        func seek(_ video: Double) async {
            guard isLoaded else { return }
            let clamped = video.clamped(to: 0...max(0, duration - 0.01))
            time = clamped
            _ = await player.seek(to: .video(clamped), toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    let a = Side(), b = Side()
    #if DEBUG
    /// For development checks: a window that isn't on the screen shows no video.
    static weak var latest: PairPlayback?
    var places: String { sides.map { String(format: "%+.2f s", ($0.player.currentTime().seconds - $0.contact) / $0.factor) }.joined(separator: " and ") }
    #endif
    /// Real seconds from the hit.
    private(set) var t = 0.0
    private(set) var isPlaying = false
    /// Which key moment both are stopped at.
    private(set) var moment: KeyMoment.Kind?
    /// The measurement that is shown on both bodies.
    var mark: MetricKey?
    var rate = 0.25 { didSet { if isPlaying { play() } } }
    private(set) var range = -1.5...0.8
    private(set) var frame = 1.0 / 60

    @ObservationIgnored private var run = 0
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var isOpening = false
    private var sides: [Side] { [a, b] }

    func load(_ first: ComparedStroke?, _ second: ComparedStroke?, at kind: KeyMoment.Kind = .contact, showing key: MetricKey? = nil) {
        pause()
        #if DEBUG
        Self.latest = self
        #endif
        isOpening = true
        defer { isOpening = false }
        var low = -0.8, high = 0.5
        for (side, item) in [(a, first), (b, second)] {
            if let observer = side.observer { side.player.removeTimeObserver(observer); side.observer = nil }
            side.isLoaded = item != nil
            guard let item else { side.player.replaceCurrentItem(with: nil); continue }
            side.contact = item.stroke.contactTime
            side.factor = item.factor
            side.duration = item.report.video.duration
            side.player.replaceCurrentItem(with: AVPlayerItem(url: item.videoURL))
            side.player.actionAtItemEnd = .pause
            side.player.isMuted = true
            // Both have to start at an exact moment, without waiting for more of the file.
            side.player.automaticallyWaitsToMinimizeStalling = false
            low = min(low, (item.stroke.startTime - side.contact) / side.factor - 0.1)
            high = max(high, (item.stroke.endTime - side.contact) / side.factor + 0.1)
            side.observer = side.player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self, weak side] time in
                MainActor.assumeIsolated { if let self, let side { self.tick(side, time.seconds) } }
            }
        }
        range = max(-4, low)...min(3, high)
        frame = 1 / max(24, [first, second].compactMap { $0 }.map { $0.report.video.frameRate * $0.factor }.min() ?? 60)
        // With another stroke the player still wants to see the same.
        if let key = key ?? mark, [first, second].contains(where: { $0?.shows(key) == true }) { show(key, first, second) } else {
            mark = nil
            show(kind, first, second)
        }
    }

    func unload() {
        pause()
        for side in sides {
            if let observer = side.observer { side.player.removeTimeObserver(observer) }
            side.observer = nil
            side.isLoaded = false
            side.player.replaceCurrentItem(with: nil)
        }
    }

    private func tick(_ side: Side, _ time: Double) {
        guard isPlaying, time.isFinite, side.player.rate != 0 else { return }
        side.time = time
        let now = (time - side.contact) / side.factor
        // The one that still runs gives the time.
        if side === a || a.player.rate == 0 { t = now.clamped(to: range) }
        if now >= range.upperBound { play(from: range.lowerBound) }
    }

    func toggle() { if isPlaying { pause() } else { play() } }

    private func play() { play(from: t >= range.upperBound - 0.03 ? range.lowerBound : t) }

    private func play(from start: Double) {
        run += 1
        let mine = run
        isPlaying = true
        moment = nil
        for side in sides { side.player.rate = 0 }
        t = start
        Task {
            async let one: Void = a.seek(a.videoTime(start))
            async let two: Void = b.seek(b.videoTime(start))
            _ = await (one, two)
            guard mine == run, isPlaying else { return }
            let now = CMClockGetTime(CMClockGetHostTimeClock())
            var last = 0.0
            for side in sides where side.isLoaded {
                let from = side.videoTime(start), speed = rate * side.factor
                guard from < side.duration - 0.02 else { continue }
                // A video that begins later than the other waits for its turn.
                let wait = 0.05 + max(0, -from) / speed
                last = max(last, wait + (min(side.duration, side.videoTime(range.upperBound)) - max(0, from)) / speed)
                side.player.setRate(Float(speed), time: CMTime(seconds: max(0, from), preferredTimescale: 6000),
                                    atHostTime: CMTimeAdd(now, CMTime(seconds: wait, preferredTimescale: 6000)))
            }
            // If a video ends before the stroke's range does, nothing would start the next round.
            try? await Task.sleep(nanoseconds: UInt64((last + 0.25) * 1e9))
            if mine == run, isPlaying { play(from: range.lowerBound) }
        }
    }

    func pause() {
        run += 1
        isPlaying = false
        for side in sides { side.player.rate = 0 }
    }

    /// Stops both at the same time before or after the hit.
    func show(_ wanted: Double) {
        pause()
        moment = nil
        t = wanted.clamped(to: range)
        chase()
    }

    /// Follows a finger on the slider: one picture after the other, always the latest place.
    private func chase() {
        guard !isSeeking else { return }
        isSeeking = true
        let target = t
        Task {
            async let one: Void = a.seek(a.videoTime(target))
            async let two: Void = b.seek(b.videoTime(target))
            _ = await (one, two)
            isSeeking = false
            if !isPlaying, moment == nil, abs(t - target) > 1e-4 { chase() }
        }
    }

    /// Stops each at its own key moment, even if one gets there earlier than the other.
    func show(_ kind: KeyMoment.Kind, _ first: ComparedStroke?, _ second: ComparedStroke?) {
        moment = kind
        stop(first?.stroke.moment(kind)?.time, second?.stroke.moment(kind)?.time)
    }

    /// Shows a measurement on both bodies, each in the picture in which it was made.
    func show(_ key: MetricKey, _ first: ComparedStroke?, _ second: ComparedStroke?) {
        moment = nil
        mark = key
        stop(first.flatMap { $0.report.sightTime(key, of: $0.stroke) }, second.flatMap { $0.report.sightTime(key, of: $0.stroke) })
    }

    /// Stops each at its own time; nil = at the same time from the hit as the other.
    private func stop(_ first: Double?, _ second: Double?) {
        pause()
        let at = (first, second)
        if let x = at.0 { t = ((x - a.contact) / a.factor).clamped(to: range) } else if let y = at.1 { t = ((y - b.contact) / b.factor).clamped(to: range) }
        let places = (at.0 ?? a.videoTime(t), at.1 ?? b.videoTime(t))
        if isOpening { (a.opening, b.opening) = places }
        Task {
            async let one: Void = a.seek(places.0)
            async let two: Void = b.seek(places.1)
            _ = await (one, two)
        }
    }
}

private struct PairControls: View {
    @Bindable var playback: PairPlayback
    @Binding var layers: OverlayRenderer.Layers
    @Binding var mirrored: Bool
    let a: ComparedStroke?
    let b: ComparedStroke?
    /// What can be shown on at least one of the two bodies.
    let marks: [MetricKey]

    private var kinds: [KeyMoment.Kind] {
        let all = [a, b].compactMap { $0?.stroke.keyMoments }
        return KeyMoment.Kind.allCases.filter { k in !all.isEmpty && all.allSatisfy { $0.contains { $0.kind == k } } }
    }

    @ViewBuilder private var menu: some View {
        if !marks.isEmpty { MarkMenu(playback: playback, a: a, b: b, marks: marks) }
    }

    private var moments: some View {
        HStack(spacing: 6) {
            ForEach(kinds, id: \.self) { k in
                let on = playback.moment == k
                Button { playback.show(k, a, b) } label: {
                    Text(KeyMoment(kind: k, time: 0).title).font(.subheadline.weight(on ? .semibold : .medium)).lineLimit(1).fixedSize()
                        .foregroundStyle(on ? AnyShapeStyle(.black) : AnyShapeStyle(.primary))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(on ? AnyShapeStyle(Theme.ball) : AnyShapeStyle(Color.white.opacity(0.10))))
                }
                .buttonStyle(.plain)
                .help("Stop both at this moment, each at its own time")
                .accessibilityAddTraits(on ? .isSelected : [])
                .id(k)
            }
        }
    }

    /// More than fit next to each other: the chosen one is always in sight.
    private var slidingMoments: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal, showsIndicators: hasSidewaysBar) { moments }
                .onAppear { if let k = playback.moment { scroll.scrollTo(k, anchor: .center) } }
                .onChange(of: playback.moment) { _, new in if let new { scroll.scrollTo(new, anchor: .center) } }
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { moments; Spacer(minLength: 0); menu }
                VStack(alignment: .leading, spacing: 10) {
                    ViewThatFits(in: .horizontal) { moments; slidingMoments }
                    menu
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                button("chevron.left", "Previous picture") { playback.show(playback.t - playback.frame) }
                    #if os(macOS)
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    #endif
                Button { playback.toggle() } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 16, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 38, height: 38).background(Circle().fill(Theme.ball)).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
                #if os(macOS)
                .keyboardShortcut(.space, modifiers: [])
                #endif
                button("chevron.right", "Next picture") { playback.show(playback.t + playback.frame) }
                    #if os(macOS)
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    #endif
                PairSlider(playback: playback)
                Menu {
                    Picker("Speed", selection: $playback.rate) {
                        Text("⅛ speed").tag(0.125)
                        Text("¼ speed").tag(0.25)
                        Text("½ speed").tag(0.5)
                        Text("Normal speed").tag(1.0)
                    }
                    .pickerStyle(.inline)
                } label: {
                    Text(playback.rate == 0.125 ? "⅛×" : playback.rate == 0.25 ? "¼×" : playback.rate == 0.5 ? "½×" : "1×").font(.callout.weight(.semibold)).frame(minWidth: 26)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Playback speed")
                Menu {
                    Toggle("Body", isOn: layer(.body))
                    Toggle("Ball", isOn: layer(.ball))
                    Toggle("Path of the hand", isOn: layer(.swing))
                    Divider()
                    Toggle("Mirror B", isOn: $mirrored)
                } label: {
                    Image(systemName: "eye").font(.system(size: 15, weight: .medium)).frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("What is shown")
                .accessibilityLabel("What is shown")
            }
        }
        .foregroundStyle(.primary)
    }

    private func layer(_ l: OverlayRenderer.Layers) -> Binding<Bool> {
        Binding(get: { layers.contains(l) }, set: { if $0 { layers.insert(l) } else { layers.remove(l) } })
    }

    private func button(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).frame(width: 30, height: 32).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .help(name)
            .accessibilityLabel(name)
    }
}

/// Chooses what is shown on both bodies.
private struct MarkMenu: View {
    @Bindable var playback: PairPlayback
    let a: ComparedStroke?
    let b: ComparedStroke?
    let marks: [MetricKey]

    var body: some View {
        let mark = playback.mark
        HStack(spacing: 0) {
            Menu {
                Picker("Show on the body", selection: Binding(get: { mark }, set: { if let key = $0 { playback.show(key, a, b) } else { playback.mark = nil } })) {
                    Text("Nothing").tag(MetricKey?.none)
                    ForEach(marks, id: \.self) { Text($0.displayName).tag(MetricKey?.some($0)) }
                }
                .pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 7) {
                    MarkDot(isOn: mark != nil)
                    Text(mark?.displayName ?? "Show on body").font(.subheadline.weight(mark == nil ? .medium : .semibold)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                }
                .padding(.leading, 11).padding(.trailing, mark == nil ? 11 : 4).frame(height: 30).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .help("Shows on both bodies what was measured, each at its own time")
            if mark != nil {
                Button { playback.mark = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.8)).frame(width: 28, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Take the mark off the pictures")
                .accessibilityLabel("Take the mark off the pictures")
            }
        }
        .fixedSize()
        .background(Capsule(style: .circular).fill(Color.white.opacity(0.10)))
        .overlay(Capsule(style: .circular).strokeBorder(Theme.mark.opacity(mark == nil ? 0.45 : 0.9), lineWidth: 1))
    }
}

/// Moves both videos. The mark in the middle part is the hit.
private struct PairSlider: View {
    let playback: PairPlayback

    var body: some View {
        GeometryReader { g in
            let w = max(1, g.size.width), range = playback.range, span = range.upperBound - range.lowerBound
            let x = { (t: Double) -> CGFloat in CGFloat((t - range.lowerBound) / span) * w }
            ZStack {
                Capsule().fill(Color.white.opacity(0.16)).frame(height: 5)
                Capsule().fill(Theme.ball.opacity(0.9)).frame(width: 2, height: 16).position(x: x(0), y: g.size.height / 2)
                Circle().fill(.white).shadow(color: .black.opacity(0.4), radius: 1).frame(width: 15, height: 15)
                    .position(x: x(playback.t).clamped(to: 7.5...max(7.5, w - 7.5)), y: g.size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { playback.show(range.lowerBound + Double($0.location.x / w) * span) })
        }
        .frame(height: 32)
        .accessibilityElement()
        .accessibilityLabel("Time from the hit")
        .accessibilityValue(String(format: "%.2f seconds", playback.t))
        .accessibilityAdjustableAction { playback.show(playback.t + ($0 == .increment ? 0.1 : -0.1)) }
    }
}

// MARK: - Numbers next to each other

private struct ComparisonTable: View {
    let a: ComparedStroke
    let b: ComparedStroke
    /// What can be shown on the bodies, and what is.
    let marks: [MetricKey]
    let mark: MetricKey?
    let show: (MetricKey) -> Void
    @Environment(\.speedUnit) private var unit

    private struct Row: Identifiable { var id: String { key.rawValue }; var key: MetricKey; var a: Metric?; var b: Metric? }

    private var rows: [Row] {
        MetricKey.allCases.compactMap { k in
            let x = a.stroke.metric(k), y = b.stroke.metric(k)
            guard k != .handSpeed, k != .ballSpeed, x != nil || y != nil, a.stroke.type == b.stroke.type || (x != nil && y != nil) else { return nil }
            return Row(key: k, a: x, b: y)
        }
    }

    var body: some View {
        let scored = rows.filter { r in r.a?.score != nil || r.b?.score != nil || QualityScorer.belongs(r.key, to: a.stroke.type) }
        let both = scored.filter { $0.a != nil && $0.b != nil }, rest = scored.filter { $0.a == nil || $0.b == nil }
        Card("In numbers", subtitle: "Bold is clearly better." + (marks.isEmpty ? "" : " \(tapVerb) a line with a pink circle to see it on both bodies.")) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 9) {
                GridRow {
                    Text("")
                    head(.a, a)
                    head(.b, b)
                }
                line("Score", Cell(text: "\(Int(a.stroke.score.rounded()))", score: a.stroke.score), Cell(text: "\(Int(b.stroke.score.rounded()))", score: b.stroke.score))
                if a.stroke.ballSpeed != nil || b.stroke.ballSpeed != nil { line("Ball speed", Cell(text: a.stroke.ballSpeedText(unit) ?? "–"), Cell(text: b.stroke.ballSpeedText(unit) ?? "–")) }
                if a.stroke.shot != nil || b.stroke.shot != nil {
                    line("Over the net", Cell(text: a.stroke.netText(unit) ?? "–"), Cell(text: b.stroke.netText(unit) ?? "–"))
                    line("Landed", Cell(text: a.stroke.landingText(unit) ?? "–"), Cell(text: b.stroke.landingText(unit) ?? "–"))
                }
                if a.stroke.peakHandSpeed > 0 || b.stroke.peakHandSpeed > 0 { line("Hand speed", Cell(text: unit.format(a.stroke.peakHandSpeed.nonZero)), Cell(text: unit.format(b.stroke.peakHandSpeed.nonZero))) }
                ForEach(both) { line($0) }
            }
            if !rest.isEmpty {
                // Mostly the ball, when it was followed in only one of the two.
                Divider()
                Expandable("Measured in only one of them (\(rest.count))", font: .callout.weight(.medium)) {
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 9) { ForEach(rest) { line($0) } }
                }
            }
        }
    }

    private struct Cell { var text: String; var score: Double?; var isOnTarget: Bool? }

    private func line(_ r: Row) -> some View {
        let notes = [target(r), why(r)].compactMap { $0 }
        return line(r.key.displayName, cell(r.a, a), cell(r.b, b), note: notes.isEmpty ? nil : notes.joined(separator: ". "), key: marks.contains(r.key) ? r.key : nil)
    }

    private func cell(_ m: Metric?, _ item: ComparedStroke) -> Cell {
        let height = item.report.heightMeters
        return Cell(text: m?.text(height: height, speed: unit) ?? "–", score: m?.score, isOnTarget: m?.isOnTarget(height: height, speed: unit))
    }

    /// Why it could be measured in only one of them.
    private func why(_ r: Row) -> String? {
        guard (r.a == nil) != (r.b == nil) else { return nil }
        return (r.a == nil ? a : b).stroke.unmeasured?.first { $0.key == r.key }.map { "Not in \(r.a == nil ? "A" : "B"): \($0.text)" }
    }

    /// Targets grow with the player: two players of different height each have their own.
    private func target(_ r: Row) -> String? {
        let x = r.a?.idealText(height: a.report.heightMeters, speed: unit), y = r.b?.idealText(height: b.report.heightMeters, speed: unit)
        if let x, let y, x != y { return "Target \(x) (A), \(y) (B)" }
        return (x ?? y).map { "Target \($0)" }
    }

    private func head(_ side: StrokePair.Side, _ item: ComparedStroke) -> some View {
        HStack(spacing: 6) {
            LetterBadge(side: side, size: 20)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                Text(item.record.roleModel?.shortName ?? item.record.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// - Parameter key: what to show on the bodies with a click; nil = there is nothing to show.
    @ViewBuilder private func line(_ name: String, _ x: Cell, _ y: Cell, note: String? = nil, key: MetricKey? = nil) -> some View {
        let isMarked = key != nil && key == mark
        Divider()
        GridRow(alignment: .firstTextBaseline) {
            Group {
                if let key {
                    Button { show(key) } label: { MeasureName(name: name, note: note, canShow: true, isMarked: isMarked) }
                        .buttonStyle(.plain)
                        .help("Show it on both bodies")
                        .accessibilityAddTraits(isMarked ? .isSelected : [])
                } else { MeasureName(name: name, note: note, canShow: false, hasDots: !marks.isEmpty) }
            }
            .frame(maxWidth: 280, alignment: .leading)
            value(x, better: isBetter(x.score, y.score), isMarked: isMarked).onTapGesture { if let key { show(key) } }
            value(y, better: isBetter(y.score, x.score), isMarked: isMarked).onTapGesture { if let key { show(key) } }
        }
    }

    private func isBetter(_ x: Double?, _ y: Double?) -> Bool { x.flatMap { x in y.map { x > $0 + 5 } } ?? false }

    private func value(_ cell: Cell, better: Bool, isMarked: Bool) -> some View {
        HStack(spacing: 6) {
            if cell.score != nil { CheckIcon(score: cell.score, isOnTarget: cell.isOnTarget).font(.callout) }
            if isMarked, cell.text != "–" { MarkedValue(text: cell.text, isMarked: true) } else {
                Text(cell.text).font(.callout.weight(better ? .bold : .regular)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
