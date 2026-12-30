import SwiftUI
import TennisKit

/// Every stroke, one at a time.
struct StrokesTab: View {
    let report: AnalysisReport
    let selected: StrokeResult?
    @Environment(\.session) private var session
    /// Nil = all kinds.
    @State private var kind: StrokeType?

    private var kinds: [StrokeType] { StrokeType.allCases.filter { t in report.strokes.contains { $0.type == t } } }

    var body: some View {
        if report.strokes.isEmpty {
            Card("No strokes found") { Text("No swings were found in this video.").font(.callout).foregroundStyle(.secondary) }
        } else {
            if kinds.count > 1 {
                ScrollView(.horizontal, showsIndicators: hasSidewaysBar) {
                    HStack(spacing: 6) {
                        chip("All \(report.strokes.count)", on: kind == nil) { kind = nil }
                        ForEach(kinds) { t in
                            chip("\(t.displayName) \(report.strokes.filter { $0.type == t }.count)", color: Theme.color(for: t), on: kind == t) {
                                kind = t
                                if selected?.type != t, let first = report.strokes.first(where: { $0.type == t }) { session.select(first) }
                            }
                        }
                    }
                }
            }
            StrokePicker(report: report, strokes: report.strokes.filter { kind == nil || $0.type == kind }, selected: selected?.id)
            if let stroke = selected ?? report.strokes.first {
                StrokeHeader(report: report, stroke: stroke)
                ShotCard(report: report, stroke: stroke)
                if !session.isModel { FocusCard(report: report, points: QualityScorer.focusPoints(of: stroke, limit: 3), isAverage: false) }
                MarkHint()
                ForEach(stroke.keyMoments.filter { $0.kind != .start || stroke.metric(.splitStep) != nil || stroke.unmeasured?.contains { $0.key == .splitStep } == true }) { MomentCard(report: report, stroke: stroke, moment: $0) }
                MeasuredNote(report: report, stroke: stroke)
            }
        }
    }

    private func chip(_ title: String, color: Color? = nil, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let color { Circle().fill(color).frame(width: 8, height: 8) }
                Text(title).font(.subheadline.weight(on ? .semibold : .medium))
            }
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background(Capsule(style: .circular).fill(on ? Theme.surface : Theme.raised))
            .overlay(Capsule(style: .circular).strokeBorder(on ? Theme.accent : Theme.hairline, lineWidth: on ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Small cards to pick one of several strokes.
struct StrokePicker: View {
    let report: AnalysisReport
    let strokes: [StrokeResult]
    let selected: Int?
    @Environment(\.session) private var session

    var body: some View {
        StrokeRow(strokes: strokes, selected: selected) { s in
            let on = selected == s.id
            Button { session.select(s) } label: { StrokeTag(report: report, stroke: s, isOn: on) }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        }
    }
}

/// Strokes side by side, the chosen one in sight. If there are more than fit, the row fades out where it goes on, and on the Mac
/// arrows beside it move it: a plain mouse can't scroll sideways.
struct StrokeRow<Tag: View>: View {
    let strokes: [StrokeResult]
    let selected: Int?
    var spacing: CGFloat = 8
    @ViewBuilder let tag: (StrokeResult) -> Tag
    @State private var place = RowPlace()

    var body: some View {
        ScrollViewReader { scroll in
            HStack(spacing: 6) {
                #if os(macOS)
                if place.isTooLong { RowArrow(place: place, way: -1) { move(-1, scroll) } }
                #endif
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: spacing) { ForEach(strokes) { tag($0).id($0.id) } }
                        .padding(1)
                        .background {
                            GeometryReader { g in
                                let frame = g.frame(in: .named("strokes"))
                                Color.clear.onAppear { place.content = frame }.onChange(of: frame) { _, new in place.content = new }
                            }
                        }
                }
                .coordinateSpace(name: "strokes")
                .background { GeometryReader { g in Color.clear.onAppear { place.width = g.size.width }.onChange(of: g.size.width) { _, new in place.width = new } } }
                .mask { RowFade(place: place) }
                #if os(macOS)
                if place.isTooLong { RowArrow(place: place, way: 1) { move(1, scroll) } }
                #endif
            }
            .background { GeometryReader { g in Color.clear.onAppear { place.room = g.size.width }.onChange(of: g.size.width) { _, new in place.room = new } } }
            .onAppear { if let selected { scroll.scrollTo(selected, anchor: .center) } }
            .onChange(of: selected) { _, new in if let new { glide { scroll.scrollTo(new, anchor: .center) } } }
            // Other strokes, or less room for them beside the arrows.
            .onChange(of: strokes.count) { _, _ in if let selected { scroll.scrollTo(selected, anchor: .center) } }
            .onChange(of: place.isTooLong) { _, _ in if let selected { scroll.scrollTo(selected, anchor: .center) } }
        }
    }

    private func move(_ way: Int, _ scroll: ScrollViewProxy) {
        guard !strokes.isEmpty else { return }
        glide { scroll.scrollTo(strokes[place.next(way, of: strokes.count)].id, anchor: .leading) }
    }
}

/// How far a row has been moved. An object of its own, so that moving it doesn't draw all of its strokes again.
@Observable private final class RowPlace {
    /// The strokes, as seen from the part of them that shows.
    var content = CGRect.zero { didSet { check() } }
    /// How much of them shows.
    var width: CGFloat = 0
    /// What there is for them and the arrows.
    var room: CGFloat = 0 { didSet { check() } }
    private(set) var isTooLong = false

    private func check() {
        let now = room > 0 && content.width > room + 2
        if now != isTooLong { isTooLong = now }
    }

    func goesOn(_ way: Int) -> Bool { width > 0 && (way < 0 ? content.minX < -3 : content.maxX > width + 3) }

    /// The stroke to bring to the left edge to see the ones after (1) or before (-1).
    func next(_ way: Int, of count: Int) -> Int {
        let one = max(1, content.width / CGFloat(max(1, count))), first = -content.minX / one, page = max(1, (width / one).rounded(.down) - 1)
        return min(count - 1, max(0, Int((first + CGFloat(way) * page).rounded())))
    }
}

private struct RowFade: View {
    let place: RowPlace
    var body: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(place.goesOn(-1) ? 0 : 1), .black], startPoint: .leading, endPoint: .trailing).frame(width: 22)
            Color.black
            LinearGradient(colors: [.black, .black.opacity(place.goesOn(1) ? 0 : 1)], startPoint: .leading, endPoint: .trailing).frame(width: 22)
        }
    }
}

#if os(macOS)
/// Stays where it is at the end of the row, so that one click too many doesn't choose a stroke.
private struct RowArrow: View {
    let place: RowPlace
    let way: Int
    let action: () -> Void

    var body: some View {
        let goesOn = place.goesOn(way), help = way < 0 ? "Show the strokes before" : "Show the strokes after"
        Button(action: action) {
            Image(systemName: way < 0 ? "chevron.left" : "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.accent)
                .frame(width: 26, height: 40)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.raised))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(goesOn ? 1 : 0.35)
        .disabled(!goesOn)
        .help(help)
        .accessibilityLabel(help)
    }
}
#endif

/// A stroke on a small card: score, number, ball speed and time.
struct StrokeTag: View {
    let report: AnalysisReport
    let stroke: StrokeResult
    let isOn: Bool
    /// Score and number only.
    var isSmall = false
    /// In a comparison: the other side, if that is where it is shown already.
    var shownAs: StrokePair.Side?
    @Environment(\.speedUnit) private var unit

    var body: some View {
        let speed = stroke.ballSpeedText(unit)
        HStack(spacing: isSmall ? 6 : 8) {
            ScoreBadge(score: stroke.categoryScores.isEmpty ? nil : stroke.score, size: isSmall ? 28 : 34)
                .overlay(alignment: .bottomTrailing) {
                    if let note = stroke.scoreNote {
                        Image(systemName: "info.circle.fill").font(.caption)
                            .foregroundStyle(Theme.court).background(Theme.surface, in: Circle())
                            .offset(x: 3, y: 2).help(note).accessibilityLabel(note)
                    }
                }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Circle().fill(Theme.color(for: stroke.type)).frame(width: 7, height: 7)
                    Text("\(stroke.type.shortName) \(report.number(of: stroke))").font(.callout.weight(.semibold))
                    if let shownAs { LetterBadge(side: shownAs, size: 16).padding(.vertical, -2) }
                }
                if !isSmall {
                    Text(speed ?? "no speed").font(.caption.weight(.medium)).monospacedDigit()
                    Text(Format.clock(stroke.contactTime)).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .padding(.leading, 6).padding(.trailing, isSmall ? 9 : 12).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isOn ? Theme.surface : Theme.raised))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isOn ? Theme.accent : Theme.hairline, lineWidth: isOn ? 2 : 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stroke.type.displayName) \(report.number(of: stroke)), score \(Int(stroke.score.rounded()))" + (speed.map { ", ball \($0)" } ?? "") + (shownAs.map { ", shown as \($0.letter)" } ?? ""))
    }
}
