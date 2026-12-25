import SwiftUI
import TennisKit

// The building blocks for showing one stroke: its key moments as pictures, and what was checked in each.

/// The key moments of a stroke side by side.
struct KeyMomentStrip: View {
    let report: AnalysisReport
    let stroke: StrokeResult
    @Environment(\.session) private var session

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(stroke.keyMoments) { m in
                Button { session.show(m.time) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        StrokeStill(report: report, videoURL: session.videoURL, stroke: stroke, time: m.time)
                        Text(m.title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        Text(report.beforeHit(m.time, stroke)).font(.caption2).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    }
                    .frame(maxWidth: 150)
                }
                .buttonStyle(.plain)
                .help("Show this moment in the video")
            }
        }
        .frame(maxWidth: .infinity)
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
    var isOpen = false
    @State private var expanded: Bool?
    @Environment(\.speedUnit) private var unit
    @Environment(\.session) private var session

    var body: some View {
        let open = expanded ?? isOpen, isOnTarget = metric.isOnTarget(height: height, speed: unit)
        let model = session.model(type), theirs = model?.averages[metric.key]
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded = !open }
            } label: {
                HStack(spacing: 9) {
                    CheckIcon(score: metric.score, isOnTarget: isOnTarget)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(metric.name).font(.callout).lineLimit(2).multilineTextAlignment(.leading)
                        if let ideal = metric.idealText(height: height, speed: unit) {
                            Text("Target \(ideal)" + (metric.reliability < 0.5 ? ", hard to see from here" : "")).font(.caption).foregroundStyle(.secondary)
                        }
                        if let model, let theirs, metric.key.unit != .boolean {
                            HStack(spacing: 4) { ModelMark().frame(width: 10, height: 10); Text("\(model.name) \(theirs.text(height: model.report.heightMeters, speed: unit))") }
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(metric.text(height: height, speed: unit)).font(.callout.weight(.semibold)).monospacedDigit().lineLimit(1)
                        if let gauge = QualityScorer.gauge(for: metric.key, type: type) {
                            TargetGauge(gauge: gauge, value: metric.value, score: metric.score, isOnTarget: isOnTarget, height: 7, model: theirs?.value).frame(width: 78)
                        }
                    }
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(open ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: 4) {
                    Text(metric.key.explanation).foregroundStyle(.secondary)
                    if let tip = metric.tip { Text(tip) }
                }
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 27)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// A key moment: the picture, what it should look like, and what was checked.
struct MomentCard: View {
    let report: AnalysisReport
    let stroke: StrokeResult
    let moment: KeyMoment
    @Environment(\.session) private var session

    private var checks: [Metric] { stroke.metrics.filter { $0.score != nil && $0.key.moment(in: stroke.type) == moment.kind } }
    private var facts: [Metric] { stroke.metrics.filter { $0.score == nil && $0.key.moment(in: stroke.type) == moment.kind && $0.key.unit != .metersPerSecond } }

    var body: some View {
        let rows = checks + facts, model = session.model(stroke.type), there = model?.stroke.moment(moment.kind)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 8) {
                    picture
                    if let model, let there { modelPicture(model, there.time) }
                }
                .frame(width: rows.isEmpty ? 72 : 118)
                VStack(alignment: .leading, spacing: 4) {
                    heading
                    if !rows.isEmpty { table(rows).padding(.top, 4) }
                }
            }
            .frame(minWidth: 400, idealWidth: 400, maxWidth: .infinity, alignment: .leading)
            // On a phone the checks get the whole width.
            VStack(alignment: .leading, spacing: 10) {
                if let model, let there {
                    VStack(alignment: .leading, spacing: 4) { heading }
                    HStack(alignment: .top, spacing: 10) { picture; modelPicture(model, there.time) }.frame(maxWidth: 260)
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        picture.frame(width: rows.isEmpty ? 72 : 96)
                        VStack(alignment: .leading, spacing: 4) { heading }
                    }
                }
                if !rows.isEmpty { table(rows) }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }

    private var picture: some View {
        Button { session.show(moment.time) } label: {
            StrokeStill(report: report, videoURL: session.videoURL, stroke: stroke, time: moment.time)
        }
        .buttonStyle(.plain)
        .help("Show this moment in the video")
        .accessibilityLabel("Show \(moment.title.lowercased()) in the video")
    }

    private func modelPicture(_ model: ModelStroke, _ time: Double) -> some View {
        Button { session.compareWithModel(stroke, moment.kind) } label: {
            TaggedStill(tag: model.name, report: model.report, videoURL: model.videoURL, stroke: model.stroke, time: time)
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

    private func table(_ rows: [Metric]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { m in
                Divider()
                CheckRow(metric: m, type: stroke.type, height: report.heightMeters)
            }
        }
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
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                ScoreRing(score: stroke.score, label: stroke.grade, size: 88)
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
                    Text("At \(Format.clock(stroke.contactTime))" + (stroke.typeEditedByUser ? ", kind set by you" : stroke.typeConfidence < 0.6 ? ", kind uncertain" : ""))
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
                    if let model { Button { session.compareWithModel(stroke, nil) } label: { Label("Next to \(model)", systemImage: "star") } }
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
            if stroke.categoryScores.count > 1 {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(stroke.categoryScores) { c in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(Int(c.score.rounded()))").font(.figure(16))
                            ScoreBar(score: c.score, height: 5)
                            Text(c.category.displayName(for: stroke.type)).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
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
        Text((share < 0.6 ? "Only \(Format.percent(share)) of the checks could be measured here, so take the score with a pinch of salt. " : "")
             + "Seen \(report.cameraView.isEndOn ? "from \(report.cameraView == .back ? "behind" : "the front")" : report.cameraView == .side ? "from the side" : "from a diagonal"). What this angle shows poorly counts less, and what it can't show is left out.")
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

    var body: some View {
        if let first = points.first {
            Card("Work on this first") {
                full(first)
                ForEach(points.dropFirst()) { p in
                    Divider()
                    if open == p.id { full(p) } else {
                        Button { withAnimation(.easeInOut(duration: 0.15)) { open = p.id } } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                CheckIcon(score: p.score, isOnTarget: false)
                                Text(p.tip).font(.callout).lineLimit(2).multilineTextAlignment(.leading)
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
        VStack(alignment: .leading, spacing: 10) {
            Text(p.tip).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            if let gauge = QualityScorer.gauge(for: p.key, type: p.type) {
                VStack(alignment: .leading, spacing: 5) {
                    TargetGauge(gauge: gauge, value: p.average, score: p.score, isOnTarget: false, height: 10)
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(p.key.displayName): ").foregroundStyle(.secondary) + Text(p.key.format(p.average, height: report.heightMeters, speed: unit)).bold() + Text(isAverage ? " on average" : "").foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        if let target = target(p) { Text("Target \(target)").foregroundStyle(.secondary) }
                    }
                    .font(.caption)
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
            if let example = report.strokes.first(where: { $0.id == p.example }), let moment = example.moment(p.key.moment(in: p.type)) ?? example.moment(.contact) {
                Button {
                    session.select(example)
                    session.show(moment.time)
                } label: {
                    Label("Show me in \(example.type.displayName.lowercased()) \(report.number(of: example))", systemImage: "play.rectangle")
                }
                .buttonStyle(QuietButtonStyle())
            }
        }
    }

    private func target(_ p: QualityScorer.Point) -> String? {
        Metric(key: p.key, value: p.average, idealLow: p.idealLow, idealHigh: p.idealHigh).idealText(height: report.heightMeters, speed: unit)
    }
}
