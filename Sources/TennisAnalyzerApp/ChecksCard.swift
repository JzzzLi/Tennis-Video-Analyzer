import SwiftUI
import TennisKit

// What was checked in all strokes of a kind together: how far the body turns, drawn from above, and every measurement with its target.

/// The body from above with the net ahead: the shoulders, and the hips below them.
struct TurnDrawing: View {
    /// Degrees: 0 = facing the net, 90 = sideways, more = the back turns to the net.
    let shoulders: Double
    let hips: Double?
    /// The side to which the body turns: to the right for the forehand of a right-hander.
    let isRight: Bool

    var body: some View {
        Canvas { ctx, size in
            let unit = min(size.width, size.height) / 100, c = CGPoint(x: size.width / 2, y: size.height / 2 + 9 * unit), away: CGFloat = isRight ? 1 : -1
            func line(_ a: CGPoint, _ b: CGPoint, _ width: CGFloat, _ color: Color, dash: [CGFloat] = []) {
                ctx.stroke(Path { $0.move(to: a); $0.addLine(to: b) }, with: .color(color), style: StrokeStyle(lineWidth: width * unit, lineCap: .round, dash: dash.map { $0 * unit }))
            }
            // The shoulder that goes back starts on the side to which the body turns.
            func back(_ turn: Double, _ r: CGFloat) -> CGPoint {
                let a = turn * .pi / 180
                return CGPoint(x: away * cos(a) * r * unit, y: sin(a) * r * unit)
            }
            func bar(_ turn: Double, _ r: CGFloat, _ width: CGFloat, _ color: Color, dash: [CGFloat] = []) {
                let d = back(turn, r)
                line(CGPoint(x: c.x - d.x, y: c.y - d.y), CGPoint(x: c.x + d.x, y: c.y + d.y), width, color, dash: dash)
            }
            ctx.draw(Text("Net").font(.system(size: 9 * unit, weight: .medium)).foregroundStyle(.secondary), at: CGPoint(x: c.x, y: c.y - 53 * unit))
            line(CGPoint(x: c.x - 40 * unit, y: c.y - 45 * unit), CGPoint(x: c.x + 40 * unit, y: c.y - 45 * unit), 1.8, .primary.opacity(0.55))
            bar(0, 36, 1.6, .primary.opacity(0.35), dash: [4, 4])
            // How far the shoulders have come round.
            var way = Path()
            way.move(to: c)
            way.addArc(center: c, radius: 25 * unit, startAngle: .degrees(isRight ? 0 : 180), endAngle: .degrees(isRight ? shoulders : 180 - shoulders), clockwise: !isRight)
            way.closeSubpath()
            ctx.fill(way, with: .color(Theme.mark.opacity(0.24)))
            if let hips { bar(hips, 21, 12, Theme.quiet) }
            bar(shoulders, 33, 10, Theme.mark)
            // The head, and where the face points when it goes with the shoulders.
            let ahead = back(shoulders - 90, 1), nose = CGPoint(x: c.x + ahead.x * 15, y: c.y + ahead.y * 15), root = CGPoint(x: c.x + ahead.x * 5, y: c.y + ahead.y * 5)
            let wide = CGPoint(x: -ahead.y * 5, y: ahead.x * 5)
            let head = Path { p in
                p.addEllipse(in: CGRect(x: c.x - 8.5 * unit, y: c.y - 8.5 * unit, width: 17 * unit, height: 17 * unit))
                p.move(to: nose); p.addLine(to: CGPoint(x: root.x + wide.x, y: root.y + wide.y)); p.addLine(to: CGPoint(x: root.x - wide.x, y: root.y - wide.y)); p.closeSubpath()
            }
            ctx.fill(head, with: .color(Color(light: 0x24302B, dark: 0xE6ECE8)))
        }
        .aspectRatio(1, contentMode: .fit)
        .padding(4)
        .innerBackground(12)
        .accessibilityHidden(true)
    }
}

/// How far the shoulders and the hips turn before the swing, for each kind of groundstroke: as a drawing next to the one of somebody
/// to learn from, in numbers, and what follows from it.
struct TurnCard: View {
    let report: AnalysisReport
    @Environment(\.session) private var session
    @State private var open: Set<String> = []

    private static let keys: [MetricKey] = [.shoulderTurn, .hipTurn, .hipShoulderSeparation]
    private var kinds: [StrokeType] { [.forehand, .backhand].filter { t in report.strokes.contains { $0.type == t } } }

    var body: some View {
        if !kinds.isEmpty {
            Card(session.isModel ? "How far the body turns" : "How far you turn", subtitle: "Shoulders and hips just before the swing, seen from above. Averages.") {
                ForEach(kinds) { t in
                    if t != kinds.first { Divider() }
                    part(t)
                }
                Text("At 0° you face the net, at 90° you stand sideways, and beyond that your back turns to the net. The average of several strokes is good to about 10°.\(source)")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Where the numbers come from, if not from the app.
    private var source: String {
        if report.settings.hasReadTurns { return " Here it was read from the pictures by eye." }
        guard let model = kinds.compactMap({ session.model($0) }).first(where: { $0.report.settings.hasReadTurns }) else { return "" }
        return " \(model.name)’s was read from the pictures by eye."
    }

    @ViewBuilder private func part(_ type: StrokeType) -> some View {
        let checks = CheckAverage.all(type, of: report.strokes).filter { Self.keys.contains($0.key) }, model = session.model(type)
        let shoulders = checks.first { $0.key == .shoulderTurn }?.metric, hips = checks.first { $0.key == .hipTurn }?.metric
        let theirs = model?.averages[.shoulderTurn], isRight = (type == .forehand) == (report.handedness == .right)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle().fill(Theme.color(for: type)).frame(width: 8, height: 8)
                Text("\(type.displayName) × \(report.strokes.filter { $0.type == type }.count)").font(.callout.weight(.semibold))
            }
            if let shoulders {
                verdict(type, shoulders, hips, model)
                let drawings = HStack(alignment: .top, spacing: 8) {
                    drawing(session.isModel ? nil : "You", shoulders, hips, isRight)
                    if let model, let theirs { drawing(model.name, theirs, model.averages[.hipTurn], (type == .forehand) == (model.report.handedness == .right)) }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 14) {
                        drawings.frame(width: theirs == nil ? 124 : 236)
                        rows(type, checks).frame(minWidth: 250, idealWidth: 250, maxWidth: .infinity)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        drawings.frame(maxWidth: theirs == nil ? 160 : 330)
                        rows(type, checks)
                    }
                }
            } else {
                ForEach(UnmeasuredGroup.all(checks.compactMap(\.reason))) { UnmeasuredRow(group: $0) }
            }
        }
    }

    private func drawing(_ name: String?, _ shoulders: Metric, _ hips: Metric?, _ isRight: Bool) -> some View {
        VStack(spacing: 4) {
            TurnDrawing(shoulders: shoulders.value, hips: hips?.value, isRight: isRight)
            if let name { Text("\(name) \(shoulders.text(height: 1))").font(.caption.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8) }
        }
        .accessibilityElement(children: .combine)
    }

    private func rows(_ type: StrokeType, _ checks: [CheckAverage]) -> some View {
        VStack(spacing: 0) {
            ForEach(checks) { c in
                if c.id != checks.first?.id { Divider() }
                AverageRow(report: report, type: type, check: c, color: c.key == .shoulderTurn ? Theme.mark : c.key == .hipTurn ? Theme.quiet : nil,
                           isOpen: Binding(get: { open.contains(type.rawValue + c.id) }, set: { if $0 { open.insert(type.rawValue + c.id) } else { open.remove(type.rawValue + c.id) } }))
            }
        }
    }

    /// What follows from it, in a sentence or two.
    private func verdict(_ type: StrokeType, _ shoulders: Metric, _ hips: Metric?, _ model: ModelStroke?) -> some View {
        let isEnough = shoulders.isOnTarget(height: 1) != false
        var text = shoulders.value >= 100 ? "the back turns to the net before the swing." : "sideways to the net before the swing."
        if !session.isModel {
            if let tip = shoulders.tip { text = tip } else if !isEnough {
                text = "Nearly far enough. Turn your shoulders a little more before you swing, until your back starts to face the net."
            } else {
                let isBeyond = shoulders.value >= 100
                text = isBeyond ? "Far enough: your back turns to the net before you swing, as it does with professionals." : "Far enough: you stand sideways to the net before you swing."
                if let hips, let tip = hips.tip { text += " But your hips stay behind. " + tip }
                else if !isBeyond { text += " Professionals often turn a little further, until their back starts to face the net." }
                // (Both are only good to about 10°.)
                else if let model, let theirs = model.averages[.shoulderTurn], shoulders.value > theirs.value + 25 { text += " It turns even further than \(model.name)’s, so there is no need to turn more." }
                else { text += " There is no need to turn more." }
            }
        } else { text = text.prefix(1).uppercased() + text.dropFirst() }
        return Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
    }
}

/// Everything that is checked in a kind of stroke, averaged over all of them, and what couldn't be measured.
struct ChecksCard: View {
    let report: AnalysisReport
    @Environment(\.session) private var session
    /// Nil = the kind with the most strokes.
    @State private var chosen: StrokeType?
    @State private var open: Set<String> = []

    var body: some View {
        let kinds = report.summary.byType.filter { $0.type != .unknown }
        if let type = kinds.first(where: { $0.type == chosen })?.type ?? kinds.max(by: { $0.count < $1.count })?.type {
            let checks = CheckAverage.all(type, of: report.strokes), count = checks.first?.strokes ?? 0
            let seen = checks.filter { $0.metric != nil }, missing = checks.filter { $0.metric == nil }
            Card("Every check", subtitle: "\(count == 1 ? "One \(type.displayName.lowercased())" : "Averages of \(count) \(type.displayName.lowercased())s"). \(tapVerb) a line to read what it means, and to see it on the body.") {
                if kinds.count > 1 {
                    ChoiceBar(choices: kinds.map { ($0.type, "\($0.type.displayName) \($0.count)") }, selection: Binding(get: { type }, set: { chosen = $0 }))
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(KeyMoment.Kind.allCases, id: \.self) { kind in
                        let part = seen.filter { $0.key.moment(in: type) == kind }
                        if !part.isEmpty {
                            Text(title(kind, type)).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, kind == first(seen, type) ? 0 : 14).padding(.bottom, 4)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(part) { c in
                                Divider()
                                AverageRow(report: report, type: type, check: c, color: nil,
                                           isOpen: Binding(get: { open.contains(c.id) }, set: { if $0 { open.insert(c.id) } else { open.remove(c.id) } }))
                            }
                        }
                    }
                    if !missing.isEmpty {
                        Text("Not measured").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 14).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                        ForEach(UnmeasuredGroup.all(missing.compactMap(\.reason))) { g in
                            Divider()
                            UnmeasuredRow(group: g)
                        }
                    }
                }
            }
        }
    }

    private func first(_ checks: [CheckAverage], _ type: StrokeType) -> KeyMoment.Kind? { checks.first?.key.moment(in: type) }

    private func title(_ kind: KeyMoment.Kind, _ type: StrokeType) -> String {
        switch kind {
        case .start: return "Before the ball comes"
        case .release: return "The toss"
        case .trophy: return "Trophy position"
        case .drop: return "The push from the legs"
        case .racketBack: return "Before the swing"
        case .contact: return "At the hit"
        case .finish: return "After the hit"
        }
    }
}

/// One check, averaged over several strokes. It opens to say what it means, and shows it on the stroke closest to the average.
struct AverageRow: View {
    let report: AnalysisReport
    let type: StrokeType
    let check: CheckAverage
    /// The color it has in a drawing next to it.
    let color: Color?
    @Binding var isOpen: Bool
    @Environment(\.session) private var session

    var body: some View {
        if let metric = check.metric {
            let example = isOpen ? example(metric.value) : nil
            CheckRow(metric: metric, type: type, height: report.heightMeters, isOpen: isOpen, isMarked: false, click: { withAnimation(.easeInOut(duration: 0.15)) { isOpen.toggle() } },
                     show: example.map { s in { session.mark(s, check.key) } }, text: check.times.map { "\($0) of \(check.measured)" },
                     note: check.measured < check.strokes ? "Seen in \(check.measured) of \(check.strokes) strokes" : nil, why: check.reason?.text, color: color)
        } else if let reason = check.reason { UnmeasuredRow(group: UnmeasuredGroup(keys: [check.key], reason: reason.text)) }
    }

    /// Of the strokes on which it can be shown, the one closest to the average.
    private func example(_ average: Double) -> StrokeResult? {
        report.strokes.filter { $0.type == type }.compactMap { s in s.metric(check.key).map { (stroke: s, off: abs($0.value - average)) } }
            .sorted { $0.off < $1.off }.first { report.highlight(check.key, of: $0.stroke) != nil }?.stroke
    }
}

/// What couldn't be measured, and why not.
struct UnmeasuredRow: View {
    let group: UnmeasuredGroup

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "eye.slash").font(.caption).foregroundStyle(Theme.quiet).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(group.names).font(.callout).foregroundStyle(.secondary)
                Text("Not measured: \(group.reason)").font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}
