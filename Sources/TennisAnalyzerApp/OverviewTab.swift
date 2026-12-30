import SwiftUI
import TennisKit

/// The short version of a session: how good it was, what to work on, what already works.
struct OverviewTab: View {
    let record: SessionRecord
    let report: AnalysisReport
    @Environment(SessionStore.self) private var store
    @Environment(\.speedUnit) private var unit
    @Environment(\.session) private var session

    var body: some View {
        if !session.hasVideo {
            Notice("The video was removed to save space. Everything that was measured in it is still here, and the strokes are drawn. If you have the original, you can add it again.", symbol: "film") {
                ImportButtons(restores: record.id).labelStyle(.titleOnly).buttonStyle(QuietButtonStyle())
            }
        }
        if let model = record.roleModel { modelCard(model) }
        if report.heightAssumed, !record.isDemo { HeightPrompt(name: record.roleModel?.shortName) }
        if !store.isBusy(record.id), session.hasVideo, record.isScanOutdated || record.readingAgainHelps == true {
            Notice(record.isScanOutdated ? "This video was read by an older version of the app. Reading it again finds more, above all the ball."
                : "Now that the court is known, reading the video again finds more of the ball’s flight.", symbol: "arrow.triangle.2.circlepath") {
                Button("Read Again") { store.retry(record.id) }.buttonStyle(QuietButtonStyle())
            }
        }
        if report.strokes.isEmpty {
            Card("No strokes found") {
                Text("The app needs to see your whole body and your hitting arm, with the camera standing still. If the wrong person was followed, point yourself out in the settings of this video. Your movement was measured anyway.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Settings of This Video…") { session.openSettings() }.buttonStyle(QuietButtonStyle())
            }
        } else {
            headline
            ballSpeeds
            if record.roleModel == nil {
                let points = QualityScorer.workPoints(report.strokes, limit: 4)
                if points.isEmpty { nothingWrong } else { FocusCard(report: report, points: points) }
            }
            strengths
            TurnCard(report: report)
            kinds
            ChecksCard(report: report)
        }
        numbers
        if !session.isFixed { NotesCard(record: record) }
        if !record.isDemo, record.roleModel == nil { FilmingAdviceCard(check: filming) }
        about
    }

    private func modelCard(_ model: RoleModel) -> some View {
        Card(model.name, subtitle: "Somebody to learn from. This doesn’t count as one of your sessions.") {
            Button { store.selection = .learn } label: { Label("Next to Yours", systemImage: "star") }.buttonStyle(QuietButtonStyle())
            if let credit = model.credit { Text(LearnView.line(credit)).font(.caption).foregroundStyle(.secondary).tint(Theme.accent).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private var filming: FilmingCheck { FilmingCheck(report) }

    // MARK: Headline

    private var headline: some View {
        let scores = report.scoreSummary
        return Card {
            HStack(alignment: .center, spacing: 14) {
                ScoreRing(score: report.summary.overallScore, label: "Overall", size: 94)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Average of \(Format.count(report.strokes.count, "stroke"))").font(.headline)
                    if let technique = scores.technique {
                        Text("Measured technique \(Int(technique.rounded()))/100").font(.callout).monospacedDigit()
                    }
                    if scores.evidenceCount > 0 {
                        Text("\(Format.count(scores.evidenceCount, "rating")) limited by tracking").font(.caption).foregroundStyle(Theme.court)
                    }
                    if scores.missCount > 0 {
                        Text(scores.missCount == 1 ? "1 rating limited by a likely miss" : "\(scores.missCount) ratings limited by likely misses").font(.caption).foregroundStyle(Theme.poor)
                    }
                    if scores.unmeasuredCount > 0 {
                        Text("No reliable checks on \(Format.count(scores.unmeasuredCount, "stroke"))").font(.caption).foregroundStyle(.secondary)
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
            Text(sentence).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            ForEach(report.summary.categoryScores) { c in
                HStack(spacing: 8) {
                    Text(c.category.displayName).font(.caption).foregroundStyle(.secondary).frame(width: 112, alignment: .leading)
                    ScoreBar(score: c.score)
                    Text("\(Int(c.score.rounded()))").font(.figure(14)).frame(width: 26, alignment: .trailing)
                }.accessibilityElement(children: .combine)
            }
            Text("Phase averages use visible checks. Overall averages the final stroke ratings, including any limits on individual shots.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("See stroke breakdowns") { session.open(.strokes) }.buttonStyle(QuietButtonStyle())
        }
    }

    /// No measurement is far enough off for advice, not even in a few strokes: the finer points show next to somebody better.
    private var nothingWrong: some View {
        Card("What to work on") {
            Text("Nothing the camera shows is clearly off in this video. The finer points come out next to a professional.").font(.callout).fixedSize(horizontal: false, vertical: true)
            Button { store.selection = .learn } label: { Label("Next to Djokovic", systemImage: "star") }.buttonStyle(QuietButtonStyle())
        }
    }

    private var sentence: String {
        let all = report.summary.categoryScores
        if record.roleModel != nil { return "What the app measures when \(record.roleModel?.shortName ?? "a role model") plays." }
        guard let best = all.max(by: { $0.score < $1.score }), let worst = all.min(by: { $0.score < $1.score }) else {
            return "There were too few visible checks to compare phases."
        }
        if worst.score.rounded() >= 90 { return "All measured phases averaged 90 or above." }
        if best.score - worst.score < 8 { return "The measured phases scored similarly. Individual shots show where points were lost." }
        let lead = best.score.rounded() >= 85 ? "\(best.category.displayName) was a strength." : "\(best.category.displayName) scored highest."
        return "\(lead) Review \(worst.category.displayName.lowercased()) first."
    }

    // MARK: The ball

    @ViewBuilder private var ballSpeeds: some View {
        let balls = report.strokes.filter { $0.ballSpeed != nil }
        if let top = balls.max(by: { $0.ballSpeed! < $1.ballSpeed! }) {
            Card("Ball speed", subtitle: record.roleModel == nil ? "As it leaves your racket" : "As it leaves the racket") {
                HStack(alignment: .firstTextBaseline, spacing: 22) {
                    fact("Fastest, \(top.type.displayName.lowercased()) \(report.number(of: top))") { BallSpeedText(stroke: top, size: 34) }
                    ForEach(report.summary.byType.filter { $0.averageBallSpeed != nil && $0.type != .unknown }.prefix(3)) { t in
                        fact("\(t.type.displayName)\(t.count > 1 ? ", average" : "")") {
                            HStack(alignment: .firstTextBaseline, spacing: 3) { Text(unit.number(t.averageBallSpeed ?? 0)).font(.figure(22)); Text(unit.symbol).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    Spacer(minLength: 0)
                }
                if balls.count > 1 { SpeedBars(report: report, strokes: report.strokes, selected: nil, speed: \.ballSpeed) }
                Button("Every Shot, and Where It Landed") { session.open(.speed) }.buttonStyle(QuietButtonStyle())
            }
        }
    }

    private func fact<V: View>(_ name: String, @ViewBuilder _ value: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            value()
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Strengths and kinds

    @ViewBuilder private var strengths: some View {
        let points = QualityScorer.strongPoints(report.strokes, limit: 3)
        if !points.isEmpty {
            Card(record.roleModel == nil ? "What already works" : "What to look at", subtitle: "Averages. \(tapVerb) a line to see it on the body, in a stroke that shows it best.") {
                ForEach(points) { p in
                    let example = report.strokes.first { $0.id == p.example }.flatMap { report.highlight(p.key, of: $0) == nil ? nil : $0 }
                    Button { if let example { session.mark(example, p.key) } } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.good)
                            Text("\(p.key.displayName)") + Text("  \(p.type.displayName)").foregroundStyle(.secondary)
                            Spacer(minLength: 8)
                            Text(p.key.format(p.average, height: report.heightMeters, speed: unit)).fontWeight(.semibold).monospacedDigit()
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary).opacity(example == nil ? 0 : 1)
                        }
                        .font(.callout)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .allowsHitTesting(example != nil)
                    .findable("strength \(p.id)")
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var kinds: some View {
        Card("By kind of stroke") {
            ForEach(report.summary.byType) { t in
                Button { open(t.type) } label: {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 2).fill(Theme.color(for: t.type)).frame(width: 4, height: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(t.type.displayName) × \(t.count)").font(.callout.weight(.semibold))
                            Text(details(t)).font(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 8)
                        ScoreBadge(score: t.averageScore, size: 38)
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                if t.id != report.summary.byType.last?.id { Divider() }
            }
        }
    }

    private func open(_ type: StrokeType) {
        if let best = report.strokes.filter({ $0.type == type }).max(by: { $0.score < $1.score }) { session.select(best) }
        session.open(type == .serve ? .serve : .strokes)
    }

    private func details(_ t: StrokeTypeSummary) -> String {
        var parts: [String] = []
        if let b = t.averageBallSpeed { parts.append("ball \(unit.format(b))") }
        if t.averageHandSpeed > 0 { parts.append("hand \(unit.format(t.averageHandSpeed))") }
        if let c = t.consistency { parts.append(ServeSummary.word(for: c).lowercased()) }
        return parts.isEmpty ? "Too blurred for speeds" : parts.joined(separator: ", ")
    }

    // MARK: Numbers

    private var numbers: some View {
        let distance = Format.distance(report.movement.distanceMeters, unit)
        return Card("In numbers") {
            TileGrid(minimum: 112) {
                StatTile(title: "Strokes", value: "\(report.strokes.count)")
                if let v = report.summary.maxBallSpeed { StatTile(title: "Fastest ball", value: unit.number(v), unit: unit.symbol) }
                if let v = report.summary.maxHandSpeed.nonZero { StatTile(title: "Fastest hand", value: unit.number(v), unit: unit.symbol) }
                StatTile(title: "Distance run", value: distance.number, unit: distance.unit)
                if let v = report.movement.maxSpeed.nonZero { StatTile(title: "Fastest run", value: unit.number(v), unit: unit.symbol) }
                if let r = report.movement.splitStepRate { StatTile(title: "Split steps", value: "\(Int((r * 100).rounded()))", unit: "%") }
            }
        }
    }

    // MARK: About

    private var about: some View {
        Card {
            Expandable("How this was measured") {
                VStack(alignment: .leading, spacing: 8) {
                    InfoRow(label: "Camera", value: report.cameraView.displayName + (report.settings.cameraView == .auto ? ", found automatically (\(Format.percent(report.cameraViewConfidence)) sure)" : ""))
                    if let place = filming.place { InfoRow(label: "It stood", value: place.text(unit)) }
                    if report.motion != nil { InfoRow(label: "It moved", value: "yes, and the app followed it") }
                    InfoRow(label: "Hitting hand", value: (report.handedness == .right ? "Right" : "Left") + (report.handednessDetected ? ", found automatically" : ""))
                    InfoRow(label: record.roleModel == nil ? "Your height" : "Height", value: String(format: "%.0f cm", report.heightMeters * 100) + (report.heightAssumed ? ", assumed" : report.heightMeasured == true ? ", measured against the court" : ""))
                    InfoRow(label: "Video", value: String(format: "%.0f × %.0f, %.0f pictures a second, ", report.video.displayWidth, report.video.displayHeight, report.video.frameRate) + Format.length(report.video.duration) + (report.video.isHDR == true ? ", HDR" : ""))
                    InfoRow(label: record.roleModel == nil ? "You were seen in" : "Seen in", value: "\(Format.percent(report.playerCoverage)) of the pictures")
                    InfoRow(label: "Distances from", value: report.court == nil ? "your size in the picture" : report.settings.court == nil ? "the court's lines, found automatically" : "the court you marked")
                    Text("All speeds and lengths are estimates from one camera. They are good for comparing your own strokes, filmed from the same place.")
                        .font(.caption).foregroundStyle(.secondary).padding(.top, 2)
                    if !session.isFixed { Button("Settings of This Video…") { session.openSettings() }.buttonStyle(QuietButtonStyle()) }
                }
            }
            // What the player should know stays visible, unless the page says it elsewhere.
            ForEach(report.warnings.filter { w in !["Speeds assume", "No strokes", "Recorded at", "The player is small"].contains { w.hasPrefix($0) } }, id: \.self) {
                IconLine($0, symbol: "exclamationmark.triangle.fill", color: Theme.fair)
            }
        }
    }
}

/// Asks for the height right where it matters.
private struct HeightPrompt: View {
    /// Nil = the player.
    var name: String?
    @Environment(\.session) private var session
    @State private var height: Double?

    var body: some View {
        Card(name.map { "How tall is \($0)?" } ?? "How tall are you?",
             subtitle: "Every speed and length is measured against \(name == nil ? "your" : "the player’s") height. Until you enter it, 175 cm is assumed.") {
            HStack(spacing: 12) {
                HeightField(centimeters: $height, label: false)
                Button("Update") { if let height { session.setHeight(height) } }
                    .buttonStyle(AccentButtonStyle())
                    .disabled(height == nil)
            }
        }
    }
}

private struct NotesCard: View {
    let record: SessionRecord
    @Environment(SessionStore.self) private var store
    @State private var text = ""

    var body: some View {
        Card("Your notes") {
            TextField("Notes", text: $text, prompt: Text("What did you try? How did it feel?"), axis: .vertical)
                .labelsHidden()
                .textFieldStyle(.plain)
                .lineLimit(2...8)
                .padding(10)
                .innerBackground()
        }
        .onAppear { text = record.notes ?? "" }
        .onDisappear { store.setNotes(record.id, text) }
        .task(id: text) {
            // Saved when the typing pauses.
            try? await Task.sleep(nanoseconds: 800_000_000)
            if !Task.isCancelled { store.setNotes(record.id, text) }
        }
    }
}
