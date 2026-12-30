import SwiftUI
import TennisKit

/// The start page: bring in a video, find earlier ones, and see what the app can do.
struct HomeView: View {
    @Environment(SessionStore.self) private var store
    @State private var width: CGFloat = 800
    @State private var removal: Removal?

    private var own: [SessionRecord] { store.own.filter { !$0.isDemo && $0.status == .ready && ($0.strokeCount ?? 0) > 0 } }
    private var isNarrow: Bool { width < 640 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                hero
                news
                if !store.own.isEmpty { sessions }
                if !own.isEmpty { bests }
                LearnTeaser(isNarrow: isNarrow)
                features
                filming
            }
            .padding(isNarrow ? 16 : 28)
            .frame(maxWidth: 1180)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas)
        .background { GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, new in width = new } } }
        .navigationTitle("Tennis Analyzer")
        .removalDialog($removal)
    }

    /// What the app does with earlier sessions after it was improved.
    @ViewBuilder private var news: some View {
        if let r = store.rereading {
            Notice("The app now finds more in your videos, so it is reading \(r.all == 1 ? "your earlier one again." : "your earlier ones again: number \(r.done + 1) of \(r.all).") Your settings and corrections are kept.",
                   symbol: "arrow.triangle.2.circlepath") { ProgressView().controlSize(.small) }
        } else if let e = store.evaluating {
            Notice("The app now measures more, and more exactly, so it is taking a closer look at \(e.all == 1 ? "your earlier video." : "your earlier videos: number \(e.done + 1) of \(e.all).") This can take some minutes; you can go on using it. Your settings and corrections are kept.",
                   symbol: "arrow.triangle.2.circlepath") { ProgressView().controlSize(.small) }
        } else if store.rereadCount + store.updatedCount > 0 {
            let read = store.rereadCount, updated = store.updatedCount
            Notice((read > 0 ? "\(read == 1 ? "One earlier video was" : "\(read) earlier videos were") read again" : "\(updated == 1 ? "One earlier session was" : "\(updated) earlier sessions were") evaluated again")
                   + " with the improved analysis. Strokes, speeds and scores may have changed. Your settings and corrections were kept.", symbol: "arrow.triangle.2.circlepath") {
                Button { store.rereadCount = 0; store.updatedCount = 0 } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Close")
            }
        }
    }

    // MARK: Hero

    private var hero: some View {
        let advice = own.first { $0.focusTip != nil }
        return Group {
            if isNarrow {
                VStack(alignment: .leading, spacing: 18) {
                    ServeSequence().frame(height: 130)
                    heroText(advice)
                }
                .padding(20)
            } else {
                HStack(alignment: .bottom, spacing: 24) {
                    heroText(advice).frame(maxWidth: 430, alignment: .leading).padding(.vertical, 4)
                    ServeSequence().frame(minHeight: 200, maxHeight: 250)
                }
                .padding(28)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.hero))
        .foregroundStyle(.white)
    }

    private func heroText(_ advice: SessionRecord?) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let advice, let tip = advice.focusTip {
                Text("Work on next" + (advice.focusType.map { ": \($0.displayName.lowercased())" } ?? "")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ball)
                Text(tip).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                if let drill = advice.focusDrill { Text("Exercise: \(drill)").font(.callout).foregroundStyle(.white.opacity(0.8)) }
            } else {
                Text("Film a few strokes.\nSee what to work on.").font(.system(size: isNarrow ? 28 : 34, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                Text("Serves, groundstrokes and volleys: how you move, how fast you are, and what to improve first. Your videos stay on this device.")
                    .font(.callout).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { heroButtons(advice) }
                VStack(alignment: .leading, spacing: 10) { heroButtons(advice) }
            }
        }
    }

    @ViewBuilder private func heroButtons(_ advice: SessionRecord?) -> some View {
        ImportButtons(style: AccentButtonStyle(color: Theme.ball, ink: .black))
        if let advice {
            Button("See How") { store.open(advice.id, tab: .overview) }.buttonStyle(AccentButtonStyle(color: .white.opacity(0.18)))
        } else {
            Menu {
                ExampleMenuItems()
            } label: {
                Text("Try an Example")
            }
            .menuStyle(.button)
            .buttonStyle(AccentButtonStyle(color: .white.opacity(0.18)))
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    // MARK: Sessions

    private var sessions: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Your sessions")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: isNarrow ? 155 : 220, maximum: 340), spacing: 14)], spacing: 14) {
                ForEach(store.own) { record in
                    Button { store.open(record.id) } label: { SessionCard(record: record) }
                        .buttonStyle(.plain)
                        .contextMenu { SessionFileItems(record: record, removal: $removal) }
                }
            }
        }
    }

    // MARK: Personal bests

    private var bests: some View {
        let unit = store.profile.unit
        let score = own.filter { $0.overallScore != nil }.max { ($0.overallScore ?? 0) < ($1.overallScore ?? 0) }
        let hand = own.filter { $0.maxHandSpeed.flatMap(\.nonZero) != nil }.max { ($0.maxHandSpeed ?? 0) < ($1.maxHandSpeed ?? 0) }
        func fastest(_ type: StrokeType) -> (Double, SessionRecord)? {
            own.compactMap { s in s.byType?.first { $0.type == type }.flatMap { $0.maxBallSpeed ?? $0.averageBallSpeed }.map { ($0, s) } }.max { $0.0 < $1.0 }
        }
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Personal bests")
            TileGrid(minimum: 150, maximum: 300) {
                if let score { best("Best session", "\(Int((score.overallScore ?? 0).rounded()))", "of 100", score) }
                ForEach([StrokeType.serve, .forehand, .backhand]) { type in
                    if let (speed, record) = fastest(type) { best("Fastest \(type.displayName.lowercased())", unit.number(speed), unit.symbol, record) }
                }
                if let hand { best("Fastest hand", unit.number(hand.maxHandSpeed ?? 0), unit.symbol, hand) }
            }
        }
    }

    private func best(_ title: String, _ value: String, _ unit: String, _ record: SessionRecord) -> some View {
        Button { store.open(record.id) } label: {
            StatTile(title: title, value: value, unit: unit, note: record.date.formatted(date: .abbreviated, time: .omitted), isOnPage: true)
        }
        .buttonStyle(.plain)
        .help("From “\(record.title)”")
    }

    // MARK: What the app can do

    private var features: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("What you can look at", note: own.isEmpty ? "Each of these opens an example, played by a drawn figure." : nil)
            TileGrid(minimum: isNarrow ? 150 : 240, spacing: 12) {
                feature("Serve", "Toss, trophy position, leg drive and contact, step by step, and how alike your serves are.", figure: Figure.serve[3]) {
                    store.openExample(tab: .serve, of: .serves) { $0.count(of: .serve) > 0 }
                }
                feature("Strokes", "Every forehand, backhand and volley, scored, with the picture that shows why.", figure: Figure.groundstrokes.first) {
                    store.openExample(tab: .strokes, of: .rally) { ($0.strokeCount ?? 0) > 0 }
                }
                feature("Speed", "How fast your hand and the ball are, stroke by stroke.", symbol: "gauge.with.dots.needle.67percent") {
                    store.openExample(tab: .speed, of: .rally) { ($0.strokeCount ?? 0) > 0 }
                }
                feature("Movement", "How far and how fast you run, and where on the court.", symbol: "figure.run") {
                    store.openExample(tab: .movement, of: .rally) { $0.distanceMeters != nil }
                }
                feature("Compare", "Two strokes side by side, in step with each other.", symbol: "rectangle.split.2x1") { store.selection = .compare }
                feature("Share", "Slow-motion clips with the analysis drawn in, and a summary picture.", symbol: "square.and.arrow.up") {
                    store.openExample(tab: .overview, of: .serves) { ($0.strokeCount ?? 0) > 0 }
                }
            }
        }
    }

    private func feature(_ title: String, _ text: String, figure: Figure? = nil, symbol: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Group {
                    if let figure { FigureIcon(figure: figure, color: Theme.accent, isLeading: true).frame(width: 90) }
                    if let symbol { Image(systemName: symbol).font(.system(size: 28)).foregroundStyle(Theme.accent) }
                }
                .frame(height: 52, alignment: .bottomLeading)
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .cardBackground()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: How to film

    private var filming: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("How to film", note: "Where the camera stands decides how exact everything else is.")
            BestPlaceCard(isNarrow: isNarrow) { store.selection = .filming }
        }
    }
}

/// A session with its picture.
struct SessionCard: View {
    let record: SessionRecord
    @Environment(SessionStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay { SessionThumbnail(record: record) }
                .clipped()
                .overlay(alignment: .bottomTrailing) {
                    if record.status == .ready { ScoreBadge(score: record.overallScore, size: 42).padding(8) }
                }
                .overlay(alignment: .topLeading) {
                    if let tag = record.isDemo ? "Example" : store.hasVideo(record.id) ? nil : "Video removed" {
                        Text(tag).font(.caption2.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(.black.opacity(0.55))).foregroundStyle(.white).padding(8)
                    }
                }
                .overlay {
                    if record.status == .failed {
                        ZStack { Color.black.opacity(0.45); Image(systemName: "exclamationmark.triangle.fill").font(.title2).foregroundStyle(Theme.ball) }
                    }
                }
            if record.status == .analyzing {
                ProgressView(value: store.progress[record.id]?.fraction ?? 0).progressViewStyle(.linear).padding(.horizontal, 12).padding(.top, 8)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title).font(.callout.weight(.semibold)).lineLimit(1)
                Text(record.subtitle(store.progress[record.id], marksExample: false)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(12)
        }
        .cardBackground()
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension SessionRecord {
    /// One line about what is in it.
    func subtitle(_ progress: AnalysisProgress?, marksExample: Bool = true) -> String {
        switch status {
        case .review: return "Review rallies"
        case .analyzing: return progress.map { "\($0.stage), \(Format.percent($0.fraction))" } ?? "Waiting…"
        case .failed: return errorMessage ?? "Didn't work"
        case .ready:
            let start = isDemo ? (marksExample ? "Example" : nil) : date.formatted(date: .abbreviated, time: .omitted)
            return [start, content].compactMap { $0 }.joined(separator: " · ")
        }
    }

    /// "5 serves", or "6 strokes" if there are several kinds.
    var content: String? {
        if let kinds = byType, kinds.count == 1, let only = kinds.first { return Format.count(only.count, only.type.displayName.lowercased()) }
        return strokeCount.map { $0 == 0 ? "no strokes" : Format.count($0, "stroke") }
    }
}

/// The examples one can open.
struct ExampleMenuItems: View {
    @Environment(SessionStore.self) private var store
    var body: some View {
        ForEach(DemoSession.Kind.allCases) { kind in
            Section(kind.displayName) {
                ForEach([CameraView.side, .sideBack, .back], id: \.self) { view in
                    Button(view.shortName) { store.requestedTab = kind == .serves ? .serve : nil; store.createDemo(kind, view: view) }
                }
            }
        }
    }
}

