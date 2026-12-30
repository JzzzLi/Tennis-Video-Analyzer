import SwiftUI
import TennisKit

/// The score in the picture and in the scorecard use the same set columns.
struct MatchBoard: View {
    let card: MatchCard
    let score: MatchScore
    let width: CGFloat
    private let ink = Color(red: 0.025, green: 0.105, blue: 0.12)
    private let green = Color(red: 0.04, green: 0.36, blue: 0.29)

    /// Lay out at a constant type size and rasterize at the movie's resolution.
    /// Padding keeps the shadow inside the transparent image.
    @MainActor static func exportImage(card: MatchCard, score: MatchScore, size: CGSize) -> CGImage? {
        let board = MatchBoard(card: card, score: score, width: 590).fixedSize().padding(5)
        let renderer = ImageRenderer(content: board)
        renderer.scale = min(size.width / 620, size.height / 560)
        return renderer.cgImage
    }

    // Fit the player column around all five sets even in a narrow portrait video.
    private var unit: CGFloat {
        let columns = score.completed.count + (score.winner == nil ? 2 : 0)
        return min(19, max(8, min(width / 31, (width - 14) / (8 + CGFloat(columns) * 1.65))))
    }

    var body: some View {
        let u = unit
        VStack(alignment: .leading, spacing: 0) {
            if let caption = score.caption {
                Text(caption.uppercased()).tracking(0.8)
                    .font(.system(size: max(8, u * 0.66), weight: .bold))
                    .foregroundStyle(ink).padding(.horizontal, 8).frame(height: u * 1.34)
                    .background(score.unscored > 0 ? Color.white : Theme.ball)
            }
            VStack(spacing: 0) {
                row(.first)
                Color.white.opacity(0.22).frame(height: 0.6)
                row(.second)
            }
            .fixedSize()
            .background(ink.opacity(0.96))
        }
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
        .font(.system(size: u, weight: .semibold).monospacedDigit())
        .foregroundStyle(.white)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
    }

    private func row(_ side: MatchPlayer) -> some View {
        let u = unit
        return HStack(spacing: 0) {
            HStack(spacing: 0) {
                ZStack {
                    if score.winner == side {
                        Image(systemName: "checkmark").font(.system(size: u * 0.72, weight: .heavy))
                    } else if score.server == side {
                        Circle().frame(width: u * 0.48, height: u * 0.48)
                    }
                }
                .foregroundStyle(Theme.ball).frame(width: u * 1.3)
                Text(card.name(side)).lineLimit(1).minimumScaleFactor(0.76)
                    .font(.system(size: u * 0.91, weight: .semibold)).padding(.trailing, 4)
            }
            .frame(width: u * 7.4, alignment: .leading)
            ForEach(score.completed.indices, id: \.self) { i in
                let set = score.completed[i]
                Text("\(set.games[side])")
                    .overlay(alignment: .topTrailing) {
                        if let points = set.tiebreak, set.winner != side {
                            Text("\(points[side])").font(.system(size: u * 0.55, weight: .semibold))
                                .fixedSize().offset(x: u * 0.42, y: -u * 0.12)
                        }
                    }
                    .foregroundStyle(.white.opacity(set.winner == side ? 1 : 0.68))
                    .frame(width: u * 1.55, height: u * 1.62)
                    .background(.white.opacity(i.isMultiple(of: 2) ? 0.10 : 0.05))
            }
            if score.winner == nil {
                Text("\(score.games[side])").frame(width: u * 1.6, height: u * 1.62).background(green)
                Text(score.pointText(side)).fontWeight(.bold)
                    .foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.65)
                    .frame(width: u * 2.1, height: u * 1.62).background(Theme.ball)
            }
        }
        .frame(height: u * 1.62)
    }

    private var summary: String {
        var parts = [score.caption].compactMap { $0 }
        for side in MatchPlayer.allCases {
            parts.append(card.name(side))
            if score.server == side { parts.append("serving") }
            if score.winner == side { parts.append("winner") }
            parts += score.completed.map { String($0.games[side]) }
            if score.winner == nil { parts.append("\(score.games[side]) games, \(score.pointText(side)) points") }
        }
        return parts.joined(separator: ", ")
    }
}

struct MatchOverlay: View {
    let match: MatchTimeline
    let playback: PlaybackModel
    let edit: () -> Void

    var body: some View {
        let t = playback.time, rally = match.rally(at: t)
        GeometryReader { geo in
            Button(action: edit) {
                MatchBoard(card: match.card, score: rally.score(at: t), width: geo.size.width)
            }
            .buttonStyle(.plain)
            .help("Edit players, match format and results")
            .accessibilityHint("Opens the scorecard")
            .findable("scoreboard")
            .padding(max(6, min(18, geo.size.width * 0.02)))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
    }
}

/// Keep the transport and scoreboard usable without opening an analysis tab.
/// Replacing a result recalculates the following rallies and never counts it twice.
struct RallyScoreControls: View {
    let match: MatchTimeline
    let playback: PlaybackModel
    let edit: () -> Void
    let save: (MatchCard) -> Void

    var body: some View {
        let t = playback.time, rally = match.rally(at: t)
        let result = rally.hasRevealed(at: t) ? rally.result : nil
        HStack(spacing: 6) {
            Button(action: edit) {
                HStack(spacing: 5) {
                    Image(systemName: "list.number")
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Rally \(rally.id + 1)/\(match.rallies.count)").monospacedDigit()
                        if rally.hasRevealed(at: t), rally.before.winner == nil {
                            if let call = rally.automatic {
                                Text("Auto · \(call.reason.rawValue)").foregroundStyle(Theme.ball).font(.caption2)
                            } else if let service = result?.service {
                                Text(service.rawValue).foregroundStyle(Theme.ball).font(.caption2)
                            } else if result == nil && match.card.options.automatic {
                                Text(rally.reviewNote ?? "Needs review").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }.lineLimit(1)
                }.frame(height: 32).contentShape(Rectangle())
            }
            .help("Open scorecard")
            Spacer(minLength: 0)
            if rally.before.winner != nil {
                Text("Match complete").foregroundStyle(Theme.ball)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        forPlayer(.first, rally, result)
                        forPlayer(.second, rally, result)
                    }
                    .fixedSize()
                    Menu {
                        ForEach(MatchPlayer.allCases, id: \.self) { side in
                            Button(match.card.name(side)) { mark(side, rally) }
                        }
                    } label: {
                        Text(result?.winner.map { match.card.name($0) } ?? "Point to…")
                            .lineLimit(1).frame(height: 32)
                    }
                }
            }
            Menu {
                Button("Edit Scorecard…", action: edit)
                Divider()
                ForEach(MatchCard.Service.allCases, id: \.self) { service in
                    Button(service.rawValue) {
                        var card = match.card
                        card.recordService(service, for: rally.id, position: rally.position(at: playback.time))
                        save(card)
                    }
                }
                Button("No Point", action: { mark(nil, rally) }).disabled(rally.before.winner != nil)
                Button("Clear Result") {
                    var card = match.card
                    card.clear(rally.id)
                    save(card)
                }.disabled(rally.result == nil)
                if match.card.options.automatic && (match.card.results[rally.id] != nil || match.card.isCleared(rally.id)) {
                    Button("Use Automatic Result") {
                        var card = match.card
                        card.useAutomatic(rally.id)
                        save(card)
                    }
                }
                Divider()
                Button("Replay Rally") { jump(rally.start) }
                Button("Previous Rally") { jump(match.rallies[max(0, rally.id - 1)].start) }.disabled(rally.id == 0)
                Button("Next Rally") { jump(rally.end) }.disabled(rally.id + 1 == match.rallies.count)
            } label: {
                Image(systemName: result != nil && result?.winner == nil ? "minus.circle.fill" : "ellipsis.circle")
                    .font(.system(size: 16)).frame(width: 30, height: 32).contentShape(Rectangle())
            }
            .menuIndicator(.hidden).fixedSize().accessibilityLabel("Rally options")
        }
        .font(.callout.weight(.medium))
        .menuStyle(.button).buttonStyle(.plain)
        .frame(height: 32)
    }

    private func forPlayer(_ side: MatchPlayer, _ rally: MatchTimeline.Rally, _ result: MatchCard.Result?) -> some View {
        let name = match.card.name(side), selected = result?.winner == side
        return Button { mark(side, rally) } label: {
            HStack(spacing: 5) {
                Image(systemName: selected ? "checkmark" : "plus").font(.caption.bold())
                Text(name).lineLimit(1).frame(maxWidth: 106)
            }
            .foregroundStyle(selected ? Color.black : Color.white)
            .padding(.horizontal, 10).frame(height: 28)
            .background(selected ? Theme.ball : Color.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 7))
        }
        .help("Award rally \(rally.id + 1) to \(name)")
        .accessibilityLabel("Point to \(name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .findable("point \(side.rawValue)")
    }

    private func mark(_ side: MatchPlayer?, _ rally: MatchTimeline.Rally) {
        var card = match.card
        card.record(side, for: rally.id, position: rally.position(at: playback.time))
        save(card)
    }

    private func jump(_ t: Double) {
        playback.pause()
        playback.loopRange = nil
        playback.parts = nil
        playback.seek(to: t)
    }
}

/// A draft keeps name changes and corrections local until the player saves.
struct MatchScorecard: View {
    @State var card: MatchCard
    let calls: [Int: RallyCall]
    let report: AnalysisReport
    /// A nil playback time means the user is reviewing an export copy.
    let time: Double?
    var cut: PlayCut? = nil
    let save: (MatchCard, Double?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let match = MatchTimeline(card: card, report: report, cut: cut, calls: calls)
        let current = time.map { match.rally(at: $0) }
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Card("Match settings") {
                            HStack {
                                TextField("Player 1", text: $card.firstName)
                                TextField("Player 2", text: $card.secondName)
                            }
                            .textFieldStyle(.roundedBorder)
                            Picker("Serves first", selection: $card.firstServer) {
                                ForEach(MatchPlayer.allCases, id: \.self) { side in
                                    Text(card.name(side)).tag(side)
                                }
                            }
                            Picker("Format", selection: $card.format) {
                                Text("One set").tag(MatchCard.Format.oneSet)
                                Text("Best of 3").tag(MatchCard.Format.bestOfThree)
                                Text("Best of 5").tag(MatchCard.Format.bestOfFive)
                            }
                            Picker("Scoring at 40–40", selection: $card.options.scoring) {
                                Text("Advantage").tag(MatchCard.Scoring.advantage)
                                Text("No-Ad").tag(MatchCard.Scoring.noAd)
                            }.pickerStyle(.segmented)
                            Text(card.options.scoring == .advantage
                                 ? "At deuce, win two points in a row to take the game."
                                 : "At 40–40, the next point wins the game. Tiebreaks still require a two-point lead.")
                                .font(.caption).foregroundStyle(.secondary)
                            Toggle("10-point tiebreak at 6–6 in the deciding set", isOn: $card.tenPointDecider)
                        }
                        Card("Rally winners") {
                            Toggle("Score rallies automatically", isOn: $card.options.automatic)
                            if card.options.automatic {
                                if !report.settings.trackBall {
                                    Label("Turn on ball tracking in the video settings to detect rally winners.", systemImage: "info.circle")
                                        .font(.callout)
                                } else if report.court == nil && calls.isEmpty {
                                    Label("Mark the court in the video settings so the app can check where the ball landed.", systemImage: "info.circle")
                                        .font(.callout)
                                }
                                Picker("Analyzed player at the start", selection: $card.options.trackedPlayer) {
                                    ForEach(MatchPlayer.allCases, id: \.self) { side in
                                        Text(card.name(side)).tag(side)
                                    }
                                }
                                Toggle("Switch players at changeovers", isOn: $card.options.switchEnds)
                                Text("Use this if the camera follows one end and the players switch sides. Check unscored points first, since they can affect later changeovers.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Card("Score after the last rally") {
                            MatchBoard(card: card, score: match.total, width: 450)
                            HStack {
                                Text("Double faults").fontWeight(.medium)
                                Spacer()
                                ForEach(MatchPlayer.allCases, id: \.self) { side in
                                    Text("\(card.name(side)) \(match.total.doubleFaults[side])")
                                        .lineLimit(1).monospacedDigit()
                                }
                            }.font(.callout)
                            if card.options.automatic {
                                Text("\(match.rallies.filter { $0.automatic != nil }.count) automatic · \(match.total.unscored) to review")
                                    .font(.callout.weight(.semibold)).monospacedDigit()
                                if let next = match.rallies.first(where: { $0.result == nil && $0.before.winner == nil }) {
                                    Button("Review rally \(next.id + 1)") { reader.scrollTo(next.id, anchor: .center) }
                                        .buttonStyle(.borderless)
                                }
                            }
                            Text("First fault starts a second serve. Service let repeats the serve. Double fault awards the point to the receiver. Use No Point to skip a clip.")
                                .font(.callout).foregroundStyle(.secondary)
                            Text(time == nil ? "Changes apply only to this export." : "Select a time to save and jump to that rally.")
                                .font(.callout).foregroundStyle(.secondary)
                            if let current {
                                Button("Go to current rally · \(current.id + 1)") { reader.scrollTo(current.id, anchor: .center) }
                                    .buttonStyle(.borderless)
                            }
                        }
                        LazyVStack(spacing: 0) {
                            ForEach(match.rallies) { rally in
                                rallyRow(rally, current: current?.id == rally.id).id(rally.id)
                                Divider()
                            }
                        }
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(16).sheetColumn()
                }
            }
            .background(Theme.canvas)
            .navigationTitle(time == nil ? "Export scorecard" : "Scorecard")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(time == nil ? "Apply" : "Save") { save(card, nil); dismiss() } }
            }
        }
        .sheetSize("scorecard", width: 450...560, height: 520...760)
    }

    private func rallyRow(_ rally: MatchTimeline.Rally, current: Bool) -> some View {
        let result = rally.result, finished = rally.before.winner != nil
        return HStack(spacing: 10) {
            Text("\(rally.id + 1)").fontWeight(.semibold).frame(minWidth: 24)
            VStack(alignment: .leading, spacing: 2) {
                if time == nil {
                    Text(Format.clock(rally.start)).monospacedDigit()
                } else {
                    Button {
                        save(card, rally.start)
                        dismiss()
                    } label: {
                        Label(Format.clock(rally.start), systemImage: "play.circle").monospacedDigit()
                    }
                    .buttonStyle(.borderless)
                }
                if !finished {
                    if let call = rally.automatic {
                        Text("Auto · \(call.reason.rawValue)").font(.caption).foregroundStyle(Theme.accent)
                    } else if let service = result?.service {
                        Text("Manual · \(service.rawValue)").font(.caption).foregroundStyle(.secondary)
                    } else if result != nil {
                        Text("Manual").font(.caption).foregroundStyle(.secondary)
                    } else if let note = rally.reviewNote {
                        Text(note).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            if finished {
                Text("After match").foregroundStyle(.secondary)
            } else {
                Menu {
                    ForEach(MatchPlayer.allCases, id: \.self) { side in
                        Button(card.name(side)) {
                            let position = rally.automatic.map { rally.position(at: $0.time) }
                            card.record(side, for: rally.id, position: position)
                        }
                    }
                    Divider()
                    ForEach(MatchCard.Service.allCases, id: \.self) { service in
                        Button(service.rawValue) {
                            card.recordService(service, for: rally.id, position: rally.automatic.map { rally.position(at: $0.time) })
                        }
                    }
                    Button("No Point") { card.record(nil, for: rally.id) }
                    Divider()
                    Button("Clear Result") { card.clear(rally.id) }.disabled(result == nil)
                    if card.options.automatic && (card.results[rally.id] != nil || card.isCleared(rally.id)) {
                        Button("Use Automatic Result") { card.useAutomatic(rally.id) }
                    }
                } label: {
                    Text(result?.winner.map { card.name($0) } ?? result?.service?.rawValue ?? (result == nil ? "Unscored" : "No Point"))
                        .foregroundStyle(result == nil ? Color.secondary : Color.primary)
                        .lineLimit(1)
                }
                .frame(maxWidth: 160)
            }
        }
        .font(.callout).padding(.horizontal, 12).frame(minHeight: 50)
        .background(current ? Theme.accent.opacity(0.12) : .clear)
    }
}
