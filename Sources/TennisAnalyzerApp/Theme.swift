import SwiftUI
import TennisKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What one does to a spot on the screen here.
#if os(macOS)
let tapVerb = "Click"
#else
let tapVerb = "Tap"
#endif

/// Whether a list that runs sideways shows a scroll bar: with a plain mouse it can't be moved without. The system leaves the bar
/// out for those with a trackpad.
#if os(macOS)
let hasSidewaysBar = true
#else
let hasSidewaysBar = false
#endif

extension Color {
    /// A color with one value for light and one for dark surroundings.
    init(light: UInt32, dark: UInt32) {
        func part(_ rgb: UInt32, _ shift: UInt32) -> CGFloat { CGFloat((rgb >> shift) & 0xFF) / 255 }
        #if os(macOS)
        self.init(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: part(rgb, 16), green: part(rgb, 8), blue: part(rgb, 0), alpha: 1)
        })
        #else
        self.init(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: part(rgb, 16), green: part(rgb, 8), blue: part(rgb, 0), alpha: 1)
        })
        #endif
    }
}

extension Font {
    /// For figures that are read at a glance.
    static func figure(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font { .system(size: size, weight: weight).width(.condensed) }
}

enum Theme {
    // Surfaces: the page, cards on it, and boxes inside cards.
    static let canvas = Color(light: 0xF4F6F4, dark: 0x101513)
    static let surface = Color(light: 0xFFFFFF, dark: 0x1A211E)
    static let raised = Color(light: 0xEFF3F0, dark: 0x252D29)
    static let hairline = Color.primary.opacity(0.09)
    /// Around the video: dark in both appearances, so that nothing outshines the picture.
    static let stage = Color(light: 0x0E1412, dark: 0x0A0E0C)

    static let accent = Color(light: 0x12734F, dark: 0x35B583)
    static let court = Color(light: 0x2C6199, dark: 0x2F6AA6)
    static let ball = Color(red: 0.84, green: 0.95, blue: 0.15)
    /// Marks that only give context, such as what professionals do.
    static let quiet = Color(light: 0x8A938E, dark: 0x7D8782)
    static let left = Color(cgColor: OverlayRenderer.leftColor)
    static let right = Color(cgColor: OverlayRenderer.rightColor)
    static let hero = LinearGradient(colors: [Color(light: 0x0B3D2E, dark: 0x0A3327), Color(light: 0x14614A, dark: 0x114F3D)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)

    // How good something is. Never used for anything else, and never without a number, an icon or a word.
    static let good = Color(light: 0x16874E, dark: 0x3CC27E)
    static let okay = Color(light: 0x7C9A14, dark: 0xA9CB3F)
    static let fair = Color(light: 0xC77F08, dark: 0xF0B03C)
    static let poor = Color(light: 0xC8412A, dark: 0xF07A5F)

    static func scoreColor(_ s: Double?) -> Color {
        guard let s else { return quiet }
        switch s {
        case 80...: return good
        case 65..<80: return okay
        case 50..<65: return fair
        default: return poor
        }
    }

    /// One color per kind of stroke, the same everywhere. Checked to stay apart for color-blind viewers too.
    static func color(for type: StrokeType) -> Color {
        switch type {
        case .forehand: return Color(light: 0xF47230, dark: 0xE76624)
        case .backhand: return Color(light: 0x257DE0, dark: 0x338CED)
        case .serve: return Color(light: 0xA62B92, dark: 0xC2388F)
        case .overhead: return Color(light: 0x00B894, dark: 0x00A888)
        case .forehandVolley: return Color(light: 0xF2A600, dark: 0xD28E05)
        case .backhandVolley: return Color(light: 0x6A4CE2, dark: 0x9887EF)
        case .unknown: return quiet
        }
    }

    static func symbol(for view: CameraView) -> String {
        switch view {
        case .auto: return "camera.viewfinder"
        case .back: return "arrow.up"
        case .sideBack: return "arrow.up.left"
        case .side: return "arrow.left"
        case .sideFront: return "arrow.down.left"
        case .front: return "arrow.down"
        }
    }
}

// MARK: - Containers

/// A titled box on the page.
struct Card<Content: View>: View {
    var title: String?
    var subtitle: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                    if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }
}

extension View {
    func cardBackground(_ radius: CGFloat = 16) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.hairline))
    }
    /// A box inside a card.
    func innerBackground(_ radius: CGFloat = 10) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.raised))
    }
}

/// A part that opens and closes. The whole row is the switch, not only a little arrow.
struct Expandable<Content: View>: View {
    var title: String
    var subtitle: String?
    var font: Font
    @ViewBuilder var content: Content
    @State private var isOpen: Bool

    init(_ title: String, subtitle: String? = nil, font: Font = .headline, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.font = font
        self.content = content()
        _isOpen = State(initialValue: ExpandableDefaults.isOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.25)) { isOpen.toggle() }
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(font)
                        if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.body.weight(.semibold)).foregroundStyle(Theme.accent).rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isOpen ? "Closes this part" : "Opens this part")
            if isOpen { content.padding(.top, 12).frame(maxWidth: .infinity, alignment: .leading) }
        }
    }
}

@MainActor enum ExpandableDefaults {
    /// To see on development screenshots what is inside.
    static var isOpen = false
}

/// Heads a part of a page.
struct SectionTitle: View {
    var text: String
    var note: String?
    init(_ text: String, note: String? = nil) { self.text = text; self.note = note }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if let note { Text(note).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Something the player should know, with an optional way to act on it.
struct Notice<Action: View>: View {
    var symbol: String
    var color: Color
    var text: String
    @ViewBuilder var action: Action

    init(_ text: String, symbol: String = "info.circle.fill", color: Color = Theme.accent, @ViewBuilder action: () -> Action = { EmptyView() }) {
        self.text = text
        self.symbol = symbol
        self.color = color
        self.action = action()
    }

    var body: some View {
        let words = Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color)
            // The button goes below where the text would become a narrow column.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    words.frame(minWidth: 200, idealWidth: 200, maxWidth: .infinity, alignment: .leading)
                    action
                }
                VStack(alignment: .leading, spacing: 10) {
                    words.frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 8) { action }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(color.opacity(0.10)))
    }
}

struct Pill: View {
    var text: String
    var symbol: String?
    var color: Color = Theme.quiet
    init(_ text: String, symbol: String? = nil, color: Color = Theme.quiet) { self.text = text; self.symbol = symbol; self.color = color }
    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).foregroundStyle(color) }
            Text(text)
        }
        .font(.caption.weight(.medium))
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.16)))
    }
}

/// A row of choices of which one is on, for tabs and filters.
struct ChoiceBar<Value: Hashable>: View {
    var choices: [(value: Value, title: String)]
    @Binding var selection: Value
    @Namespace private var space

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.value) { choice in
                let on = choice.value == selection
                Button {
                    withAnimation(.snappy(duration: 0.2)) { selection = choice.value }
                } label: {
                    Text(choice.title)
                        .font(.subheadline.weight(on ? .semibold : .medium))
                        .foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surface)
                                    .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "on", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.raised))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Theme.hairline))
    }
}

/// The main button of a view.
struct AccentButtonStyle: ButtonStyle {
    var color: Color = Theme.accent
    var ink: Color = .white
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Capsule().fill(color.opacity(configuration.isPressed ? 0.8 : 1)))
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Capsule())
    }
}

struct QuietButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule(style: .circular).fill(Theme.raised))
            .overlay(Capsule(style: .circular).strokeBorder(Theme.hairline))
            .opacity(configuration.isPressed ? 0.7 : isEnabled ? 1 : 0.5)
            .contentShape(Capsule())
    }
}

// MARK: - Scores

/// A small round badge with a 0–100 score.
struct ScoreBadge: View {
    var score: Double?
    var size: CGFloat = 34
    var body: some View {
        ZStack {
            Circle().fill(Theme.surface)
            Circle().stroke(Theme.scoreColor(score).opacity(0.25), lineWidth: size * 0.09)
            Circle().trim(from: 0, to: CGFloat((score ?? 0) / 100))
                .stroke(Theme.scoreColor(score), style: StrokeStyle(lineWidth: size * 0.09, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(score.map { "\(Int($0.rounded()))" } ?? "–")
                .font(.figure(size * 0.42))
                .foregroundStyle(.primary)
        }
        .padding(size * 0.045)
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(score.map { "Score \(Int($0.rounded())) out of 100" } ?? "No score")
    }
}

/// A large ring with the overall score.
struct ScoreRing: View {
    var score: Double?
    var label: String?
    var size: CGFloat = 120
    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.09), lineWidth: size * 0.085)
            Circle()
                .trim(from: 0, to: CGFloat((score ?? 0) / 100))
                .stroke(Theme.scoreColor(score), style: StrokeStyle(lineWidth: size * 0.085, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: -2) {
                Text(score.map { "\(Int($0.rounded()))" } ?? "–").font(.figure(size * 0.38))
                if let label { Text(label).font(.system(size: max(10, size * 0.105), weight: .medium)).foregroundStyle(.secondary) }
            }
        }
        .padding(size * 0.045)          // the ring is drawn on both sides of its outline
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(score.map { "Score \(Int($0.rounded())) out of 100" + (label.map { ", \($0)" } ?? "") } ?? "No score")
    }
}

/// Horizontal 0–100 bar.
struct ScoreBar: View {
    var score: Double?
    var height: CGFloat = 6
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.09))
                Capsule().fill(Theme.scoreColor(score))
                    .frame(width: max(height, g.size.width * CGFloat(((score ?? 0) / 100).clamped(to: 0...1))))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Whether something was fine or needs work: never by color alone.
struct CheckIcon: View {
    var score: Double?
    /// Whether the value meets its target; nil = go by the score alone.
    var isOnTarget: Bool?
    var body: some View {
        let mark = Self.mark(score, isOnTarget)
        Image(systemName: mark.symbol).foregroundStyle(mark.color).accessibilityLabel(mark.words)
    }

    /// A full check mark is for values that meet their target only; an outlined one for those that miss it by too
    /// little to worry about.
    static func mark(_ score: Double?, _ isOnTarget: Bool? = nil) -> (symbol: String, color: Color, words: String) {
        guard let score else { return ("circle.dotted", Theme.quiet, "Not scored") }
        if score >= 70 {
            return isOnTarget ?? (score >= 97) ? ("checkmark.circle.fill", Theme.good, "On target") : ("checkmark.circle", Theme.okay, "Close to the target")
        }
        return score >= 40 ? ("exclamationmark.circle.fill", Theme.fair, "Needs work") : ("exclamationmark.triangle.fill", Theme.poor, "Far from the target")
    }
}

/// Where a value lies between too little and too much, with the target marked.
struct TargetGauge: View {
    var gauge: QualityScorer.Gauge
    var value: Double
    var score: Double?
    var isOnTarget: Bool?
    var height: CGFloat = 8
    /// The value of somebody to learn from.
    var model: Double?

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, a = gauge.position(gauge.target.lowerBound) * w, b = gauge.position(gauge.target.upperBound) * w
            let place = { (v: Double) -> CGFloat in (gauge.position(v) * w).clamped(to: height * 0.75...max(height, w - height * 0.75)) }
            let x = place(value)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.09)).frame(height: height * 0.75)
                Capsule().fill(Theme.good.opacity(0.38)).frame(width: max(height, b - a), height: height * 0.75).offset(x: a)
                if let model {
                    ModelMark().frame(width: height * 1.5, height: height * 1.5).position(x: place(model), y: g.size.height / 2)
                }
                Circle().fill(CheckIcon.mark(score, isOnTarget).color)
                    .overlay(Circle().stroke(Theme.surface, lineWidth: 2))
                    .frame(width: height * 1.6, height: height * 1.6)
                    .position(x: x, y: g.size.height / 2)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: height * 1.6)
        .accessibilityHidden(true)
    }
}

/// Marks the value of somebody to learn from.
struct ModelMark: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 1.5).fill(Theme.court)
            .overlay(RoundedRectangle(cornerRadius: 1.5).stroke(Theme.surface, lineWidth: 1.5))
            .aspectRatio(1, contentMode: .fit)
            .scaleEffect(0.78)
            .rotationEffect(.degrees(45))
            .accessibilityHidden(true)
    }
}

// MARK: - Numbers

/// One number with its name.
struct StatTile: View {
    var title: String
    var value: String
    var unit: String = ""
    var note: String?
    /// Directly on the page instead of inside a card.
    var isOnPage = false
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.figure(26))
                if !unit.isEmpty { Text(unit).font(.caption.weight(.medium)).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            if let note { Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { if isOnPage { Color.clear.cardBackground(12) } else { Color.clear.innerBackground() } }
        .accessibilityElement(children: .combine)
    }
}

/// Lays tiles out in rows that all fill the width: no lone tile is left over with a gap beside it.
struct TileGrid: Layout {
    var minimum: CGFloat = 120
    /// A few tiles alone on a wide page don't have to fill it.
    var maximum: CGFloat = .infinity
    var spacing: CGFloat = 8

    /// How many tiles each row gets: as few rows as possible, filled as evenly as possible.
    private func rows(_ count: Int, _ width: CGFloat) -> [Int] {
        guard count > 0 else { return [] }
        let fit = max(1, Int((width + spacing) / (minimum + spacing))), n = (count + fit - 1) / fit
        return (0..<n).map { count / n + ($0 < count % n ? 1 : 0) }
    }

    private func frames(_ subviews: Subviews, _ width: CGFloat) -> [CGRect] {
        var out: [CGRect] = [], y: CGFloat = 0, next = 0
        for n in rows(subviews.count, width) {
            let w = min(maximum, max(1, (width - spacing * CGFloat(n - 1)) / CGFloat(n))), row = subviews[next..<(next + n)]
            let h = row.map { $0.sizeThatFits(ProposedViewSize(width: w, height: nil)).height }.max() ?? 0
            for i in 0..<n { out.append(CGRect(x: CGFloat(i) * (w + spacing), y: y, width: w, height: h)) }
            y += h + spacing
            next += n
        }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.map { $0.isFinite ? $0 : nil } ?? nil
        let w = width ?? CGFloat(subviews.count) * (minimum + spacing)
        return CGSize(width: w, height: frames(subviews, w).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, f) in zip(subviews, frames(subviews, bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }
}

struct InfoRow: View {
    var label: String
    var value: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary).frame(width: 128, alignment: .leading)
            Text(value).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
        }
        .font(.callout)
    }
}

/// A line of text with an icon that stays at its first line.
struct IconLine: View {
    var text: String
    var symbol: String
    var color: Color
    init(_ text: String, symbol: String, color: Color) { self.text = text; self.symbol = symbol; self.color = color }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color).frame(width: 18)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }
}

/// Dots and names for charts with several series, and what a dashed line means.
struct TypeLegend: View {
    var types: [StrokeType]
    var dashed: String?
    var body: some View {
        FlowRow(spacing: 14) {
            ForEach(types) { t in
                HStack(spacing: 5) {
                    Circle().fill(Theme.color(for: t)).frame(width: 9, height: 9)
                    Text(t.displayName)
                }
            }
            if let dashed {
                HStack(spacing: 5) {
                    Path { p in p.move(to: CGPoint(x: 0, y: 4.5)); p.addLine(to: CGPoint(x: 18, y: 4.5)) }
                        .stroke(.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])).frame(width: 18, height: 9)
                    Text(dashed)
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// Views next to each other, continued on the next line when there is no more room.
struct FlowRow: Layout {
    var spacing: CGFloat = 10
    var lineSpacing: CGFloat = 5

    private func frames(_ subviews: Subviews, _ width: CGFloat) -> [CGRect] {
        var out: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += line + lineSpacing; line = 0 }
            out.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            line = max(line, size.height)
        }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let all = frames(subviews, proposal.width ?? .infinity)
        return CGSize(width: all.map(\.maxX).max() ?? 0, height: all.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, f) in zip(subviews, frames(subviews, bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }
}

extension View {
    /// The size of a sheet on the Mac; on a phone or tablet the system decides.
    @ViewBuilder func sheetSize(width: ClosedRange<CGFloat>, height: ClosedRange<CGFloat>) -> some View {
        #if os(macOS)
        if SheetSize.isFree { self } else {
            frame(minWidth: width.lowerBound, idealWidth: width.upperBound, minHeight: height.lowerBound, idealHeight: height.upperBound)
        }
        #else
        self
        #endif
    }
}

@MainActor enum SheetSize {
    /// To see on the Mac how a sheet looks on a phone.
    static var isFree = false
}

private struct SpeedUnitKey: EnvironmentKey { static let defaultValue = SpeedUnit.kmh }

extension EnvironmentValues {
    /// The unit all speeds are shown in (chosen in the settings).
    var speedUnit: SpeedUnit {
        get { self[SpeedUnitKey.self] }
        set { self[SpeedUnitKey.self] = newValue }
    }
}

extension Double {
    /// nil for zero / non-finite values (shown as "–").
    var nonZero: Double? { (isFinite && self > 0) ? self : nil }
}

enum Format {
    static func clock(_ t: Double) -> String {
        guard t.isFinite else { return "0:00.0" }
        let m = Int(t) / 60, s = t - Double(m * 60)
        return String(format: "%d:%04.1f", m, s)
    }
    /// How long a video is: "24 s", "3:05 min".
    static func length(_ t: Double) -> String {
        guard t.isFinite else { return "" }
        let s = Int(t.rounded())
        return s < 60 ? "\(s) s" : String(format: "%d:%02d min", s / 60, s % 60)
    }
    /// Distances on court: meters, or feet with miles.
    static func distance(_ v: Double?, _ unit: SpeedUnit) -> (number: String, unit: String) {
        guard let v, v.isFinite else { return ("–", "") }
        return unit == .mph ? (String(format: "%.0f", v / 0.3048), "ft") : (String(format: v < 10 ? "%.1f" : "%.0f", v), "m")
    }
    static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }
    static func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
}
