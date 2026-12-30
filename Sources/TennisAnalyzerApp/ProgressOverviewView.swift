import SwiftUI
import Charts
import TennisKit

/// Trends across all analyzed sessions.
struct ProgressOverviewView: View {
    @Environment(SessionStore.self) private var store
    @State var includeDemos = false
    @State private var measure: Measure = .score
    /// The session under the pointer.
    @State private var pointed: String?

    enum Measure: String, CaseIterable, Identifiable {
        case score, ball, hand
        var id: String { rawValue }
        var title: String { self == .score ? "Score" : self == .ball ? "Ball speed" : "Hand speed" }
    }

    private var sessions: [SessionRecord] {
        store.own
            .filter { $0.status == .ready && ($0.strokeCount ?? 0) > 0 && (includeDemos || !$0.isDemo) }
            .sorted { $0.date < $1.date }
    }

    private struct TypePoint: Identifiable {
        var id: String { slot + type.rawValue }
        let slot: String
        let type: StrokeType
        let value: Double
    }

    private func points(_ sessions: [SessionRecord], _ measure: Measure) -> [TypePoint] {
        let unit = store.profile.unit
        return sessions.flatMap { s in
            (s.byType ?? []).filter { $0.type != .unknown }.compactMap { t -> TypePoint? in
                let value: Double?
                switch measure {
                case .score: value = t.averageScore
                case .ball: value = t.averageBallSpeed.map(unit.value)
                case .hand: value = t.averageHandSpeed.nonZero.map(unit.value)
                }
                return value.map { TypePoint(slot: s.slot, type: t.type, value: $0) }
            }
        }
    }

    var body: some View {
        let sessions = sessions
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    SectionTitle("Your progress")
                    if store.sessions.contains(where: \.isDemo) {
                        Toggle("Include examples", isOn: $includeDemos).toggleStyle(.switch).fixedSize().font(.callout)
                    }
                }
                if sessions.count < 2 {
                    ContentUnavailableView {
                        Label("Not enough sessions yet", systemImage: "chart.line.uptrend.xyaxis")
                    } description: {
                        Text("Analyze at least two videos to see how your scores and speeds change over time.")
                    } actions: {
                        HStack(spacing: 10) { ImportButtons(style: AccentButtonStyle()) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 360)
                } else {
                    charts(sessions)
                }
            }
            .padding(20)
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas)
        .navigationTitle("Progress")
    }

    @ViewBuilder private func charts(_ sessions: [SessionRecord]) -> some View {
        let unit = store.profile.unit, points = points(sessions, measure)
        // Colors keep their meaning whatever is shown.
        let types = StrokeType.allCases.filter { t in points.contains { $0.type == t } }
        change(sessions)
        Card("Overall score", subtitle: "Average of all strokes in a session") {
            AdjustableHeight(.progress, "the chart", usual: 180) { height in
                Chart(sessions) { s in
                    LineMark(x: .value("Session", s.slot), y: .value("Score", s.overallScore ?? 0)).foregroundStyle(Theme.accent).lineStyle(StrokeStyle(lineWidth: 2))
                    PointMark(x: .value("Session", s.slot), y: .value("Score", s.overallScore ?? 0)).foregroundStyle(Theme.accent).symbolSize(60)
                        .annotation(position: .top, spacing: 4) {
                            if s.id == sessions.last?.id || s.slot == pointed { Text("\(Int((s.overallScore ?? 0).rounded()))").font(.caption.weight(.semibold)) }
                        }
                    if s.slot == pointed { RuleMark(x: .value("Session", s.slot)).foregroundStyle(Color.secondary.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1)) }
                }
                .sessionAxis(sessions)
                .chartYScale(domain: 0...100)
                .chartXSelection(value: $pointed)
                .frame(height: height)
            }
            caption(sessions)
        }
        Card("By kind of stroke") {
            ChoiceBar(choices: Measure.allCases.map { ($0, $0.title) }, selection: $measure).frame(maxWidth: 380)
            if points.isEmpty {
                Text("None of these sessions has this measurement.").font(.callout).foregroundStyle(.secondary).frame(height: 200)
            } else {
                let top = points.map(\.value).max() ?? 1
                AdjustableHeight(.progress, "the chart", usual: 210) { height in
                    Chart(points) { p in
                        LineMark(x: .value("Session", p.slot), y: .value(measure.title, p.value), series: .value("Stroke", p.type.rawValue))
                            .foregroundStyle(Theme.color(for: p.type)).lineStyle(StrokeStyle(lineWidth: 2))
                        PointMark(x: .value("Session", p.slot), y: .value(measure.title, p.value))
                            .foregroundStyle(Theme.color(for: p.type)).symbolSize(60)
                            .annotation(position: .top, spacing: 4) { if p.slot == pointed { Text(measure == .score ? "\(Int(p.value.rounded()))" : String(format: unit == .mps ? "%.1f" : "%.0f", p.value)).font(.caption.weight(.semibold)) } }
                    }
                    .sessionAxis(sessions)
                    .chartYScale(domain: 0...(measure == .score ? 100 : top * 1.2))
                    .chartYAxisLabel(measure == .score ? "" : unit.symbol, position: .topLeading)
                    .chartXSelection(value: $pointed)
                    .frame(height: height)
                }
                TypeLegend(types: types)
                caption(sessions)
            }
        }
        if sessions.contains(where: { ($0.topSpeed ?? 0) > 0 }) {
            Card("Fastest run") {
                AdjustableHeight(.progress, "the chart", usual: 160) { height in
                    Chart(sessions.filter { ($0.topSpeed ?? 0) > 0 }) { s in
                        BarMark(x: .value("Session", s.slot), y: .value("Fastest run", unit.value(s.topSpeed ?? 0)), width: .fixed(min(22, 480 / CGFloat(sessions.count))))
                            .foregroundStyle(Theme.accent.opacity(pointed == nil || pointed == s.slot ? 1 : 0.45))
                            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                            .annotation(position: .top, spacing: 3) { if s.slot == pointed || s.topSpeed == sessions.compactMap(\.topSpeed).max() { Text(unit.number(s.topSpeed ?? 0)).font(.caption.weight(.semibold)) } }
                    }
                    .sessionAxis(sessions)
                    .chartYAxisLabel(unit.symbol, position: .topLeading)
                    .chartXSelection(value: $pointed)
                    .frame(height: height)
                }
                caption(sessions)
            }
        }
        Text("Compare sessions filmed from the same direction: some measurements depend on it.").font(.caption).foregroundStyle(.secondary)
    }

    /// Which session the pointer is on.
    @ViewBuilder private func caption(_ sessions: [SessionRecord]) -> some View {
        if let s = sessions.first(where: { $0.slot == pointed }) {
            Text("\(s.title), \(s.date.formatted(date: .abbreviated, time: .omitted)), \((s.cameraView ?? .auto).shortName.lowercased())").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    /// The latest session next to the average of those before it.
    private func change(_ sessions: [SessionRecord]) -> some View {
        let last = sessions[sessions.count - 1], before = sessions.dropLast().suffix(5)
        let unit = store.profile.unit
        func tile(_ title: String, _ value: Double?, _ earlier: [Double], _ show: (Double) -> String, _ symbol: String) -> some View {
            let mean = Stats.mean(earlier), diff = value.flatMap { v in mean.map { v - $0 } }
            let note = diff.map { d -> String in show(abs(d)) == show(0) ? "As before" : "\(d > 0 ? "▲" : "▼") \(show(abs(d))) \(d > 0 ? "more" : "less") than before" }
            return StatTile(title: title, value: value.map(show) ?? "–", unit: value == nil ? "" : symbol, note: note)
        }
        let whole: (Double) -> String = { "\(Int($0.rounded()))" }
        return Card("Latest session", subtitle: "“\(last.title)”, compared with the \(before.count == 1 ? "one" : "\(before.count)") before") {
            TileGrid(minimum: 150) {
                tile("Score", last.overallScore, before.compactMap(\.overallScore), whole, "of 100")
                if last.maxBallSpeed != nil { tile("Fastest ball", last.maxBallSpeed, before.compactMap(\.maxBallSpeed), unit.number, unit.symbol) }
                if last.maxHandSpeed?.nonZero != nil { tile("Fastest hand", last.maxHandSpeed, before.compactMap { $0.maxHandSpeed?.nonZero }, unit.number, unit.symbol) }
                tile("Strokes", last.strokeCount.map(Double.init), before.compactMap { $0.strokeCount.map(Double.init) }, whole, "")
            }
        }
    }
}

/// Defaults used when importing a new video, and how speeds are shown (the Settings window on the Mac).
struct ProfileForm: View {
    @Environment(SessionStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Picker("Hitting hand", selection: $store.profile.handedness) {
                    ForEach(Handedness.allCases) { Text($0.displayName).tag($0) }
                }
                HeightField(centimeters: $store.profile.heightCm)
            } header: {
                Text("You")
            } footer: {
                Text("Filled in for every new video. Sessions you already have keep their own.")
            }
            Section {
                Picker("Usual lens", selection: $store.profile.lens) {
                    ForEach(PlayerProfile.Lens.allCases) { Text($0.displayName).tag($0) }
                }
            } header: {
                Text("Camera")
            } footer: {
                Text("Used when a video doesn't say which lens it was filmed with.")
            }
            Section("Display") {
                Picker("Speeds in", selection: Binding(get: { store.profile.unit }, set: { store.profile.speedUnit = $0 })) {
                    ForEach(SpeedUnit.allCases) { Text($0.displayName).tag($0) }
                }
            }
            #if os(iOS)
            if UIDevice.current.userInterfaceIdiom == .phone {
                Section { NavigationLink("Storage", value: SidebarItem.storage) } footer: { Text("How much space your videos take, and how to make room.") }
            }
            #endif
        }
        .formStyle(.grouped)
    }
}

private extension SessionRecord {
    /// Its place on the charts' x axis.
    var slot: String { id.uuidString }
}

private extension View {
    /// Every session gets the same room, so the clips of one practice don't pile up on one date.
    /// The date stands under the first session of a day (of some days, if there are many).
    func sessionAxis(_ sessions: [SessionRecord]) -> some View {
        let calendar = Calendar.current
        let firsts = sessions.indices.filter { $0 == 0 || !calendar.isDate(sessions[$0].date, inSameDayAs: sessions[$0 - 1].date) }
        let every = max(1, (firsts.count + 5) / 6)
        let marked = firsts.enumerated().filter { $0.offset % every == 0 }.map { sessions[$0.element] }
        let sameYear = calendar.component(.year, from: sessions.first?.date ?? .now) == calendar.component(.year, from: sessions.last?.date ?? .now)
        let format = sameYear ? Date.FormatStyle.dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year(.twoDigits)
        let labels = Dictionary(marked.map { ($0.slot, $0.date.formatted(format)) }, uniquingKeysWith: { a, _ in a })
        return chartXScale(domain: sessions.map(\.slot))
            .chartXAxis {
                AxisMarks(values: marked.map(\.slot)) { mark in
                    AxisValueLabel { Text(mark.as(String.self).flatMap { labels[$0] } ?? "") }
                }
            }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)); AxisValueLabel() } }
    }
}
