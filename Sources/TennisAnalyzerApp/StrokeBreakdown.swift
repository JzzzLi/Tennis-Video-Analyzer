import SwiftUI
import TennisKit

// The building blocks for showing one stroke: its key moments as pictures, and what was checked in each.

/// The key moments of a stroke as pictures, as large as they can be in the room there is: in one row, or in several.
struct KeyMomentStrip: View {
    let report: AnalysisReport
    let stroke: StrokeResult
    let room: CGSize
    @Environment(\.session) private var session

    /// The lines of text below each picture, and the space between pictures.
    static let caption: CGFloat = 34, spacing: CGFloat = 8

    /// How many pictures of this shape go next to each other, and how wide each of them is then.
    static func arrangement(of count: Int, in room: CGSize, aspect: CGFloat = 3.0 / 4, largest: CGFloat = 240) -> (columns: Int, width: CGFloat) {
        var best = (columns: max(1, count), width: CGFloat(0))
        for rows in 1...max(1, count) {
            let columns = (count + rows - 1) / rows
            let across = (room.width - CGFloat(columns - 1) * spacing) / CGFloat(max(1, columns))
            let up = ((room.height - CGFloat(rows - 1) * spacing) / CGFloat(rows) - caption) * aspect
            let width = min(across, up, largest)
            // One more row has to be worth it.
            if width > best.width * 1.1 { best = (columns, width) }
        }
        return (best.columns, max(24, best.width.rounded(.down)))
    }

    var body: some View {
        let moments = stroke.keyMoments, (columns, width) = Self.arrangement(of: moments.count, in: room)
        VStack(alignment: .leading, spacing: Self.spacing) {
            ForEach(Array(stride(from: 0, to: moments.count, by: max(1, columns))), id: \.self) { first in
                HStack(alignment: .top, spacing: Self.spacing) {
                    ForEach(moments[first..<min(moments.count, first + columns)]) { m in picture(m).frame(width: width) }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func picture(_ m: KeyMoment) -> some View {
        Button { session.show(m.time) } label: {
            VStack(alignment: .leading, spacing: 3) {
                StrokeStill(report: report, videoURL: session.videoURL, stroke: stroke, time: m.time)
                Text(m.title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(report.beforeHit(m.time, stroke)).font(.caption2).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .help("Show this moment in the video")
    }
}

extension AnalysisReport {
    /// "0.42 s before the hit", in real time.
    func beforeHit(_ time: Double, _ stroke: StrokeResult) -> String {
        let s = (time - stroke.contactTime) / max(1, settings.slowMotionFactor)
        if abs(s) < 0.02 { return "the hit" }
        return String(format: "%.2f s %@", abs(s), s < 0 ? "before" : "after")
    }
}

/// One check: what was measured, against its target. Opens to say what it means.
struct CheckRow: View {
    let metric: Metric
    let type: StrokeType
    /// The player's height, m.
    let height: Double
    let isOpen: Bool
    /// The picture next to it shows on the body what this is about. The value looks like the one there.
    let isMarked: Bool
    let click: () -> Void
    /// Shows it on the video; nil = there is nothing to show.
    let show: (() -> Void)?
    /// Written in place of the value.
    var text: String?
    /// Something to know about the number, and what it comes from.
    var note: String?
    var why: String?
    /// The color of what it is about in a drawing next to it.
    var color: Color?
    @Environment(\.speedUnit) private var unit
    @Environment(\.session) private var session

    var body: some View {
        let isOnTarget = metric.isOnTarget(height: height, speed: unit)
        let model = session.model(type), theirs = model?.averages[metric.key]
        VStack(alignment: .leading, spacing: 6) {
            Button(action: click) {
                HStack(spacing: 9) {
                    CheckIcon(score: metric.score, isOnTarget: isOnTarget)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(metric.name).font(.callout.weight(isMarked ? .semibold : .regular)).lineLimit(2).multilineTextAlignment(.leading)
                            if let color { Capsule().fill(color).frame(width: 16, height: 6).accessibilityHidden(true) }
                        }
                        if let ideal = metric.idealText(height: height, speed: unit) {
                            Text("Target \(ideal)" + (metric.reliability < 0.5 ? ", hard to see from here" : "")).font(.caption).foregroundStyle(.secondary)
                        }
                        if let model, let theirs, metric.key.unit != .boolean {
                            let text = theirs.text(height: model.report.heightMeters, speed: unit)
                            // The picture next to it shows one of their strokes, which may have another number.
                            let isAverage = model.stroke.metric(metric.key)?.text(height: model.report.heightMeters, speed: unit) != text
                            HStack(spacing: 4) {
                                ModelMark().frame(width: 10, height: 10)
                                ViewThatFits(in: .horizontal) {
                                    if isAverage { Text("\(model.name) \(text) on average") }
                                    Text("\(model.name) \(text)")
                                }
                                .lineLimit(1)
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                        if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 3) {
                        MarkedValue(text: text ?? metric.text(height: height, speed: unit), isMarked: isMarked)
                        if let gauge = QualityScorer.gauge(for: metric.key, type: type) {
                            TargetGauge(gauge: gauge, value: metric.value, score: metric.score, isOnTarget: isOnTarget, height: 7, model: theirs?.value).frame(width: 78)
                        }
                    }
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(show == nil ? "What this means" : "What this means, and where it is on the body")
            if isOpen {
                VStack(alignment: .leading, spacing: 6) {
                    Text(metric.key.explanation).foregroundStyle(.secondary)
                    if metric.sight?.isRead == true { Text("Not measured by the app, but read from the pictures by eye. It may be 10° more or less.").foregroundStyle(.secondary) }
                    else if metric.isRough, let error = metric.sight?.error { Text("In this stroke it is only a rough value: it may be \(Int(error.rounded()))° more or less.").foregroundStyle(.secondary) }
                    if let note, let why { Text("\(note). In the others it couldn’t be measured: \(why).").foregroundStyle(.secondary) }
                    if let tip = metric.tip { Text(tip) }
                    if let text = metric.key.markText, let show {
                        MarkText(text)
                        Button(action: show) { Label("Show on the Video", systemImage: "play.rectangle") }.buttonStyle(QuietButtonStyle())
                    }
                }
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 27)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isMarked ? .isSelected : [])
    }
}

/// A value, and whether it is the one that is marked on the picture: then it looks the same as there.
struct MarkedValue: View {
    let text: String
    let isMarked: Bool

    var body: some View {
        Text(text).font(.callout.weight(.semibold)).monospacedDigit().lineLimit(1).fixedSize()
            .foregroundStyle(isMarked ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, isMarked ? 8 : 0).padding(.vertical, 1)
            .background { if isMarked { Capsule().fill(Theme.markLabel) } }
    }
}

/// In front of what can be shown on the body: filled while it is.
struct MarkDot: View {
    let isOn: Bool
    var body: some View {
        Circle().strokeBorder(Theme.mark, lineWidth: 1.6).background { if isOn { Circle().fill(Theme.mark) } }.frame(width: 10, height: 10)
            .accessibilityHidden(true)
    }
}

/// What was measured, as the first thing in a line of a table. A circle in front says that a click shows it on the body.
struct MeasureName: View {
    let name: String
    let note: String?
    let canShow: Bool
    var isMarked = false
    /// False where no line of the table has a circle.
    var hasDots = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if hasDots { MarkDot(isOn: isMarked).opacity(canShow ? 1 : 0) }
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.callout.weight(isMarked ? .semibold : .regular)).multilineTextAlignment(.leading)
                if let note { Text(note).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Says what the pink lines on a picture are.
struct MarkText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(Theme.mark).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.secondary)
    }
}

/// A key moment: the picture, what it should look like, and what was checked. The picture shows on the body what one of the checks
/// is about.
struct MomentCard: View {
    let report: AnalysisReport
    let stroke: StrokeResult
    let moment: KeyMoment
    @Environment(\.session) private var session
    @Environment(SessionStore.self) private var store: SessionStore?
    /// The check the player wants to see on the picture; nil = none chosen yet. It stays when another stroke is chosen.
    @State private var chosen: MetricKey?
    @State private var open: Set<MetricKey> = []
    /// What there is inside the card.
    @State private var room: CGFloat = 0
    /// The card stays where it is while the size of the pictures is changed on it.
    @State private var place = KeptPlace()

    private var checks: [Metric] { stroke.metrics.filter { $0.score != nil && $0.key.moment(in: stroke.type) == moment.kind } }
    private var facts: [Metric] { stroke.metrics.filter { $0.score == nil && $0.key.moment(in: stroke.type) == moment.kind && $0.key.unit != .metersPerSecond } }
    /// What couldn't be measured: it is said, with the reason.
    private var missing: [Unmeasured] { (stroke.unmeasured ?? []).filter { $0.key.moment(in: stroke.type) == moment.kind && $0.key.unit != .metersPerSecond } }

    /// What can be shown on the body.
    private func shown(_ rows: [Metric]) -> [Metric] { rows.filter { report.highlight($0.key, of: stroke) != nil } }

    /// Unless the player chose one: what is worth working on, else an angle.
    private func marked(_ shown: [Metric]) -> MetricKey? {
        if let chosen, shown.contains(where: { $0.key == chosen }) { return chosen }
        let weakest = shown.filter { ($0.score ?? 100) < 85 }.min { ($0.score ?? 100) < ($1.score ?? 100) }
        return (weakest ?? shown.first { $0.key.unit == .degrees } ?? shown.first)?.key
    }

    /// The least width for the checks, and the space between them and the pictures and between two pictures.
    private static let table: CGFloat = 236, gap: CGFloat = 14, between: CGFloat = 8

    /// How wide each picture is if it is wanted `side` wide, and whether the one of the role model lies next to the player's: where
    /// the checks don't need the height of both, and there is room.
    private func arrangement(_ side: CGFloat, checks: Int, isPair: Bool) -> (width: CGFloat, isAcross: Bool) {
        guard isPair else { return (side, false) }
        // A single check reads well in a narrow column, several don't.
        let table = checks < 2 ? Self.table : 330, across = min(side, ((room - table - Self.gap - Self.between) / 2).rounded(.down)), needed = 46 + 56 * CGFloat(checks)
        return across >= 0.85 * side && 2 * side * 4 / 3 + Self.between > needed + 30 ? (across, true) : (side, false)
    }

    var body: some View {
        let rows = checks + facts, lines = rows.count + UnmeasuredGroup.all(missing).count, shown = shown(rows), mark = marked(shown), model = session.model(stroke.type), there = model?.stroke.moment(moment.kind)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: Self.gap) {
                let range: ClosedRange<CGFloat> = .sizes(84, max(84, room - Self.table - Self.gap)), side = range.fitting(store?.layout[.picture] ?? 150)
                let (width, isAcross) = arrangement(lines == 0 ? (side * 0.56).rounded() : side, checks: lines, isPair: there != nil)
                pictures(width, isAcross: isAcross, mark, model, there?.time)
                    .overlay(alignment: .trailing) {
                        if let store, lines > 0 {
                            ResizeGrip(axis: .horizontal, name: "the pictures", size: side, range: range, gain: isAcross ? 0.5 : 1, thickness: Self.gap, isChanging: { place.isKept = $0 }) { store.layout[.picture] = $0 }.offset(x: Self.gap)
                        }
                    }
                VStack(alignment: .leading, spacing: 4) {
                    heading
                    if lines > 0 { table(rows, shown, mark).padding(.top, 4) }
                }
            }
            .frame(minWidth: 400, idealWidth: 400, maxWidth: .infinity, alignment: .leading)
            // On a phone the checks get the whole width.
            VStack(alignment: .leading, spacing: 10) {
                if let model, let there {
                    VStack(alignment: .leading, spacing: 4) { heading }
                    HStack(alignment: .top, spacing: 10) { picture(mark); modelPicture(model, there.time, mark) }.frame(maxWidth: 330)
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        picture(mark).frame(width: lines == 0 ? 72 : 140)
                        VStack(alignment: .leading, spacing: 4) { heading }
                    }
                }
                if lines > 0 { table(rows, shown, mark) }
            }
        }
        .background { GeometryReader { g in Color.clear.onAppear { room = g.size.width }.onChange(of: g.size.width) { _, new in room = new } } }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
        // The pictures of the cards above change with it.
        .keeps(place)
    }

    /// The player, and the one to learn from.
    private func pictures(_ side: CGFloat, isAcross: Bool, _ mark: MetricKey?, _ model: ModelStroke?, _ there: Double?) -> some View {
        let layout = isAcross ? AnyLayout(HStackLayout(alignment: .top, spacing: Self.between)) : AnyLayout(VStackLayout(spacing: Self.between))
        return layout {
            picture(mark).frame(width: side)
            if let model, let there { modelPicture(model, there, mark).frame(width: side) }
        }
    }

    private func picture(_ mark: MetricKey?) -> some View {
        let time = mark.flatMap { report.sightTime($0, of: stroke) } ?? moment.time
        return Button {
            if let mark { session.mark(stroke, mark) } else { session.show(moment.time) }
        } label: {
            VStack(spacing: 3) {
                StrokeStill(report: report, videoURL: session.videoURL, stroke: stroke, time: moment.time, mark: mark)
                // Some things are measured a little before or after the moment itself.
                if abs(time - moment.time) > 0.04 * max(1, report.settings.slowMotionFactor) {
                    Text(report.beforeHit(time, stroke)).font(.caption2).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show this on the video")
        .accessibilityLabel("Show \(moment.title.lowercased()) in the video")
    }

    private func modelPicture(_ model: ModelStroke, _ time: Double, _ mark: MetricKey?) -> some View {
        Button { session.compareWithModel(stroke, moment.kind, mark) } label: {
            TaggedStill(tag: model.name, report: model.report, videoURL: model.videoURL, stroke: model.stroke, time: time, mark: mark)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(session.hasVideo)
        .help("Play both side by side")
        .accessibilityLabel("\(moment.title) of \(model.name). Play both side by side")
    }

    @ViewBuilder private var heading: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(stroke.type == .serve && moment.kind == .trophy ? "Trophy position" : moment.title).font(.headline)
            Spacer(minLength: 4)
            Text(report.beforeHit(moment.time, stroke)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        Text(Coaching.cue(for: moment.kind, type: stroke.type)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func table(_ rows: [Metric], _ shown: [Metric], _ mark: MetricKey?) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { m in
                let canShow = shown.contains { $0.key == m.key }
                Divider()
                CheckRow(metric: m, type: stroke.type, height: report.heightMeters, isOpen: open.contains(m.key), isMarked: m.key == mark,
                         click: { click(m.key, canShow: canShow, isMarked: m.key == mark) }, show: canShow ? { chosen = m.key; session.mark(stroke, m.key) } : nil)
            }
            ForEach(UnmeasuredGroup.all(missing)) { g in
                Divider()
                UnmeasuredRow(group: g)
            }
        }
    }

    /// The first click on a check always shows it: on the picture, and what it means.
    private func click(_ key: MetricKey, canShow: Bool, isMarked: Bool) {
        withAnimation(.easeInOut(duration: 0.15)) {
            if open.contains(key), isMarked || !canShow { open.remove(key) } else { open.insert(key) }
            if canShow { chosen = key }
        }
    }
}

/// Above the key moments: how to find out what a number is about.
struct MarkHint: View {
    var body: some View {
        MarkText("Pink shows on the body what was measured. \(tapVerb) a check to see it on the picture, and the picture to see it on the video.")
            .font(.caption).padding(.horizontal, 4)
    }
}

/// Number, kind, time, speeds and score of a stroke, and what can be done with it.
struct StrokeHeader: View {
    let report: AnalysisReport
    let stroke: StrokeResult
    @Environment(\.session) private var session
    @Environment(\.speedUnit) private var unit
    @Environment(SessionStore.self) private var store

    var body: some View {
        let model = session.isModel ? nil : store.model(for: stroke.type, view: report.cameraView)?.name
        let detail = report.scoreBreakdown(for: stroke)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                ScoreRing(score: detail.technique == nil ? nil : stroke.score,
                          label: detail.technique == nil ? "Unrated" : detail.limit == nil ? stroke.grade : "Overall", size: 88)
                VStack(alignment: .leading, spacing: 5) {
                    if session.isFixed { Text("\(stroke.type.displayName) \(report.number(of: stroke))").font(.title3.bold()) } else { Menu {
                        ForEach(StrokeType.allCases.filter { $0 != .unknown }) { t in
                            Button {
                                if t != stroke.type { session.changeType(stroke, t) }
                            } label: {
                                if t == stroke.type { Label(t.displayName, systemImage: "checkmark") } else { Text(t.displayName) }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text("\(stroke.type.displayName) \(report.number(of: stroke))").font(.title3.bold())
                            Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("Not a \(stroke.type.displayName.lowercased())? Pick what it was, and it is scored again.") }
                    Text("At \(Format.clock(stroke.contactTime))" + (stroke.typeEditedByUser ? ", kind set by you" : stroke.typeConfidence < 0.7 ? ", kind uncertain" : ""))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        if stroke.ballSpeed != nil {
                            HStack(alignment: .firstTextBaseline, spacing: 4) { Text("Ball").font(.caption).foregroundStyle(.secondary); BallSpeedText(stroke: stroke, size: 24) }
                        }
                        if let v = stroke.peakHandSpeed.nonZero { speed("Hand", v) } else if stroke.ballSpeed == nil { Text("Too blurred for speeds").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Spacer(minLength: 0)
            }
            FlowRow(spacing: 8, lineSpacing: 8) {
                Button { session.play(stroke) } label: { Label("Slow Motion", systemImage: "play.fill") }
                if session.hasVideo {
                    if let model { Button { session.compareWithModel(stroke, nil, nil) } label: { Label("Next to \(model)", systemImage: "star") } }
                    Button { session.compare(stroke) } label: { Label("Compare", systemImage: "rectangle.split.2x1") }
                    if !session.isFixed { Button { session.share(stroke) } label: { Label("Clip", systemImage: "square.and.arrow.up") } }
                }
            }
            .buttonStyle(QuietButtonStyle())
            if let model {
                Toggle(isOn: Binding(get: { store.profile.showsModel ?? true }, set: { store.profile.showsModel = $0 })) {
                    Text("Show \(model) at the same moments").font(.caption).foregroundStyle(.secondary)
                }
                .toggleStyle(.switch).controlSize(.mini)
            }
            Divider()
            StrokeScoreDetails(report: report, stroke: stroke, detail: detail).id(stroke.id)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }

    private func speed(_ name: String, _ v: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(unit.number(v)).font(.figure(18))
            Text(unit.symbol).font(.caption).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .fixedSize()
        .help("Estimated from the video")
        .accessibilityElement(children: .combine)
    }
}

/// How much of a stroke could be judged from where the camera stood.
struct MeasuredNote: View {
    let report: AnalysisReport
    let stroke: StrokeResult
    var body: some View {
        let share = stroke.measuredShare ?? 1
        Text((share < 0.6 ? "Only \(Format.percent(share)) of the checks could be measured here. " : "")
             + "Seen \(report.cameraView.isEndOn ? "from \(report.cameraView == .back ? "behind" : "the front")" : report.cameraView == .side ? "from the side" : "from a diagonal"). The camera angle determines the available checks. Missing evidence limits the rating.")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

/// The most important things to work on, the first one in full.
struct FocusCard: View {
    let report: AnalysisReport
    let points: [QualityScorer.Point]
    /// Averages over several strokes, or the values of a single one.
    var isAverage = true
    @State private var open: String?
    @Environment(\.session) private var session
    @Environment(\.speedUnit) private var unit
    @Environment(SessionStore.self) private var store: SessionStore?

    var body: some View {
        if let first = points.first {
            Card("Work on this first", subtitle: first.times == nil ? nil : "Nothing is clearly off on average. In some strokes it is.") {
                full(first)
                ForEach(points.dropFirst()) { p in
                    Divider()
                    if open == p.id { full(p) } else {
                        Button { withAnimation(.easeInOut(duration: 0.15)) { open = p.id } } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                CheckIcon(score: p.score, isOnTarget: false)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(p.tip).font(.callout).lineLimit(2).multilineTextAlignment(.leading)
                                    if isAverage { Text(p.scope).font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func full(_ p: QualityScorer.Point) -> some View {
        let example = report.strokes.first { $0.id == p.example }, shown = example.flatMap { report.highlight(p.key, of: $0) == nil ? nil : $0 }
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(p.tip).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                if isAverage { Text(p.scope).font(.callout).foregroundStyle(.secondary) }
            }
            if let gauge = QualityScorer.gauge(for: p.key, type: p.type) {
                VStack(alignment: .leading, spacing: 5) {
                    TargetGauge(gauge: gauge, value: p.average, score: p.score, isOnTarget: false, height: 10)
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(p.key.displayName): ").foregroundStyle(.secondary) + Text(p.key.format(p.average, height: report.heightMeters, speed: unit)).bold() + Text(!isAverage || p.measured == 1 ? "" : p.times == nil ? " on average" : p.times == 1 ? " in this one" : " on average in these").foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        if let target = target(p) { Text("Target \(target)").foregroundStyle(.secondary) }
                    }
                    .font(.caption)
                }
            }
            if let shown {
                let model = session.model(p.type), side = min(240, max(84, store?.layout[.picture] ?? 150))
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 14) { pictures(shown, p.key, model, side); whatIsMarked(p.key).frame(minWidth: 180, idealWidth: 180, maxWidth: .infinity, alignment: .leading) }
                    VStack(alignment: .leading, spacing: 8) { pictures(shown, p.key, model, side); whatIsMarked(p.key) }
                    VStack(alignment: .leading, spacing: 8) { pictures(shown, p.key, model, nil); whatIsMarked(p.key) }
                }
            }
            if let drill = p.drill {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Exercise: \(drill.title)").font(.callout.weight(.semibold))
                    Text(drill.steps).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .innerBackground()
            }
            if let example, shown != nil || (example.moment(p.key.moment(in: p.type)) ?? example.moment(.contact)) != nil {
                Button { show(p, example) } label: { Label("Show me in \(example.type.displayName.lowercased()) \(report.number(of: example))", systemImage: "play.rectangle") }
                    .buttonStyle(QuietButtonStyle())
            }
        }
    }

    /// The stroke that shows it most clearly, and the one to learn from. `side` = the width of each; nil = what there is.
    private func pictures(_ example: StrokeResult, _ key: MetricKey, _ model: ModelStroke?, _ side: CGFloat?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button { session.mark(example, key) } label: {
                TaggedStill(tag: "\(example.type.displayName) \(report.number(of: example))", isYours: true, report: report, videoURL: session.videoURL, stroke: example, time: example.contactTime, mark: key)
            }
            .buttonStyle(.plain)
            .help("Show this on the video")
            .frame(width: side)
            // Without his own number there is nothing to compare.
            if let model, model.report.highlight(key, of: model.stroke) != nil {
                Button { session.compareWithModel(example, key.moment(in: example.type), key) } label: {
                    TaggedStill(tag: model.name, report: model.report, videoURL: model.videoURL, stroke: model.stroke, time: model.stroke.contactTime, mark: key)
                }
                .buttonStyle(.plain)
                .allowsHitTesting(session.hasVideo)
                .help("Play both side by side")
                .frame(width: side)
            }
        }
    }

    @ViewBuilder private func whatIsMarked(_ key: MetricKey) -> some View { if let text = key.markText { MarkText(text).font(.caption) } }

    private func show(_ p: QualityScorer.Point, _ example: StrokeResult) {
        if report.highlight(p.key, of: example) != nil { return session.mark(example, p.key) }
        guard let moment = example.moment(p.key.moment(in: p.type)) ?? example.moment(.contact) else { return }
        session.select(example)
        session.show(moment.time)
    }

    private func target(_ p: QualityScorer.Point) -> String? {
        Metric(key: p.key, value: p.average, idealLow: p.idealLow, idealHigh: p.idealHigh).idealText(height: report.heightMeters, speed: unit)
    }
}

/// Shows exactly where a rating came from. The large number is the rating. Each
/// technique phase can be opened to see the measured checks and what was missing.
struct StrokeScoreDetails: View {
    let report: AnalysisReport
    let stroke: StrokeResult
    let detail: ScoreBreakdown
    @Environment(\.speedUnit) private var unit
    @Environment(\.session) private var session

    var body: some View {
        if let technique = detail.technique {
            VStack(alignment: .leading, spacing: 12) {
                if let limit = detail.limit {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Measured technique \(Int(technique.rounded()))  →  Overall \(Int(detail.rating.rounded()))")
                            .font(.headline).monospacedDigit()
                        Label(limit.cause.title + " · −\(detail.limitedPoints) points",
                              systemImage: limit.cause == .likelyMiss ? "tennisball" : "info.circle")
                            .font(.callout.weight(.semibold)).foregroundStyle(limit.cause == .likelyMiss ? Theme.poor : Theme.court)
                        Text(limit.explanation + (limit.cause == .visibility ? " Hidden checks limit confidence in the score." : ""))
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12).innerBackground()
                } else if let note = stroke.scoreNote {
                    Label(note, systemImage: "info.circle").font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                if let strength = detail.strength {
                    example("What worked", strength, good: true)
                }
                if let focus = detail.priority {
                    example("Work on", focus, good: false)
                } else if detail.limit?.cause == .visibility && detail.phases.allSatisfy({ $0.checks.allSatisfy { $0.score == 100 } }) {
                    Text("All visible checks met their targets. No technique fault was identified.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Text("Technique by phase").font(.headline)
                    Spacer()
                    Text("\(Int(technique.rounded()))/100").font(.figure(18))
                }
                ForEach(detail.phases) { phase in
                    phaseRow(phase)
                }
                DisclosureGroup("How the points add up") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Each phase is scored out of 100. All measured checks together determine 75% of the technique score. The weakest phase determines the remaining 25%. Larger misses count more. The deductions show each phase’s share of the points lost.")
                        let losses = detail.phases.map(\.pointsLost).filter { $0 > 0 }.map { " − \($0)" }.joined()
                        if !losses.isEmpty {
                            Text("Technique  100\(losses) = \(Int(technique.rounded()))").fontWeight(.medium).monospacedDigit()
                        }
                        if let limit = detail.limit {
                            if let rule = limit.rule { Text(rule) }
                            Text("Only the lowest applicable limit affects the overall score.")
                            Text("Overall  \(Int(technique.rounded())) − \(detail.limitedPoints) = \(Int(detail.rating.rounded()))")
                                .fontWeight(.medium).monospacedDigit()
                        }
                    }.padding(.top, 4).fixedSize(horizontal: false, vertical: true)
                }.font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Label("The camera could not measure enough of this stroke to assess technique.", systemImage: "video.slash")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func example(_ heading: String, _ metric: Metric, good: Bool) -> some View {
        let category = detail.phases.first { $0.checks.contains(metric) }?.category.displayName(for: stroke.type)
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: good ? "checkmark.circle.fill" : "scope")
                .foregroundStyle(good ? Theme.good : Theme.fair)
            VStack(alignment: .leading, spacing: 3) {
                Text(heading + (category.map { " · " + $0 } ?? "")).font(.callout.weight(.semibold))
                measurement(metric)
                if !good, !session.isModel, let tip = metric.tip {
                    Text(tip).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func phaseRow(_ phase: ScoreBreakdown.Phase) -> some View {
        let count = phase.checks.count, total = count + phase.missing.count
        return DisclosureGroup {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(phase.checks) { m in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(Int((m.score ?? 0).rounded()))").font(.figure(15)).frame(width: 28, alignment: .trailing)
                            .foregroundStyle(Theme.scoreColor(m.score))
                        measurement(m)
                    }
                }
                if !phase.missing.isEmpty {
                    Text("Not visible · " + phase.missing.map(\.displayName).joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(.vertical, 6)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(phase.score.map { "\(Int($0.rounded()))" } ?? "–").font(.figure(17)).frame(width: 30, alignment: .leading)
                    Text(phase.category.displayName(for: stroke.type)).font(.callout.weight(.medium))
                    Spacer(minLength: 2)
                    if phase.pointsLost > 0 {
                        Text("−\(phase.pointsLost) pt\(phase.pointsLost == 1 ? "" : "s")")
                            .font(.callout.weight(.medium)).monospacedDigit()
                    } else if phase.score == 100 && phase.missing.isEmpty {
                        Image(systemName: "checkmark.circle").foregroundStyle(Theme.good).accessibilityLabel("No points lost")
                    }
                }
                if let score = phase.score { ScoreBar(score: score, height: 4) }
                if count < total {
                    Text("\(count) of \(total) checks visible").font(.caption).foregroundStyle(.secondary)
                }
            }.contentShape(Rectangle())
        }
    }

    private func measurement(_ metric: Metric) -> some View {
        let target = metric.idealText(height: report.heightMeters, speed: unit)
        let marked = report.highlight(metric.key, of: stroke) != nil
        return Button {
            if marked { session.mark(stroke, metric.key) }
            else { session.show(stroke.moment(metric.key.moment(in: stroke.type))?.time ?? stroke.contactTime) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(metric.name + "  " + metric.text(height: report.heightMeters, speed: unit)).font(.callout)
                    if let target {
                        Text("Target \(target)" + (metric.isRough || metric.reliability < 0.5 ? " · Rough estimate" : ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "play.rectangle").font(.caption).foregroundStyle(Theme.accent)
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Show this check on the video")
    }
}
