import SwiftUI
import AVFoundation
import TennisKit

/// One of the videos a film is cut from.
struct FilmClip {
    var record: SessionRecord
    var report: AnalysisReport
    var url: URL
}

/// Everything there is of somebody to learn from as one film: at full speed first, then stroke by stroke in slow motion,
/// stopping at the key moments to say what to look at.
struct FilmCard: View {
    let clips: [FilmClip]
    @Environment(\.speedUnit) private var unit
    @State private var playback = PlaybackModel()
    @State private var film = Film()
    @State private var problem: String?

    /// To see another moment of it on development screenshots.
    static var preview = 0.0

    var body: some View {
        VStack(spacing: 10) {
            FilmStage(film: film, clips: clips, playback: playback)
            if let problem { IconLine(problem, symbol: "exclamationmark.triangle.fill", color: Theme.fair) }
            FilmControls(film: film, playback: playback)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.stage))
        .environment(\.colorScheme, .dark)
        .task(id: Cut(clips: clips.map(\.record.id), made: clips.map(\.report.createdAt), unit: unit)) { await prepare() }
        .onDisappear { playback.unload() }
    }

    private struct Cut: Equatable { var clips: [UUID], made: [Date], unit: SpeedUnit }

    private func prepare() async {
        let film = Film.lesson(clips.map(\.report), speed: unit), at = max(playback.time, Self.preview)
        self.film = film
        do {
            let composition = try await film.composition(of: clips.map(\.url))
            guard !Task.isCancelled else { return }
            playback.layers = [.body, .ball, .swing]
            playback.load(AVPlayerItem(asset: composition), duration: film.duration, frameRate: 30)
            // Also to the very start: left alone, the player begins at the next picture it can jump to, half a second later.
            playback.seek(to: at)
        } catch {
            problem = "The film can't be shown: \(error.localizedDescription)"
        }
    }
}

/// The picture of the film at the current moment, close up in slow motion, with the analysis and a caption on top.
private struct FilmStage: View {
    let film: Film
    let clips: [FilmClip]
    let playback: PlaybackModel
    @State private var poster: CGImage?
    @State private var width: CGFloat = 700

    var body: some View {
        let part = film.part(at: playback.time)
        ZStack {
            Color.black
            if let part, clips.indices.contains(part.clip) {
                picture(part, of: clips[part.clip].report)
                caption(part)
            } else {
                ProgressView()
            }
        }
        .aspectRatio(16.0 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { playback.togglePlay() }
        .background { GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, new in width = new } } }
        .task(id: film.duration) {
            // Until the player has its first picture.
            guard let part = film.part(at: FilmCard.preview), clips.indices.contains(part.clip) else { return }
            let image = await Stills.shared.image(clips[part.clip].url, at: part.videoTime(at: FilmCard.preview), longSide: 1280)
            if !Task.isCancelled { poster = image }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The film. " + [part?.title, part?.text].compactMap { $0 }.joined(separator: ". "))
        .accessibilityAddTraits(.isButton)
    }

    private func picture(_ part: Film.Part, of report: AnalysisReport) -> some View {
        GeometryReader { geo in
            let video = report.video.displaySize, crop = part.crop ?? CGRect(origin: .zero, size: video)
            let k = min(geo.size.width / crop.width, geo.size.height / crop.height)
            ZStack(alignment: .topLeading) {
                if let poster {
                    Image(decorative: poster, scale: 1).resizable().frame(width: video.width * k, height: video.height * k).offset(x: -crop.minX * k, y: -crop.minY * k)
                }
                PlayerSurface(player: playback.player)
                    .frame(width: video.width * k, height: video.height * k)
                    .offset(x: -crop.minX * k, y: -crop.minY * k)
                OverlayCanvas(report: report, time: { part.videoTime(at: playback.time) }, layers: playback.layers, crop: crop)
                    .frame(width: crop.width * k, height: crop.height * k)
            }
            .frame(width: crop.width * k, height: crop.height * k, alignment: .topLeading)
            .clipped()
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        // The stage around it takes the clicks.
        .allowsHitTesting(false)
    }

    private func caption(_ part: Film.Part) -> some View {
        let type = film.chapters.indices.contains(part.chapter) ? film.chapters[part.chapter].type : nil, isSmall = width < 520
        return VStack(alignment: .leading) {
            HStack(spacing: 6) {
                if let type { Circle().fill(Theme.color(for: type)).frame(width: 8, height: 8) }
                Text(type?.displayName ?? "At full speed").fontWeight(.semibold)
                if type != nil, !part.isStill { Text("slow motion").foregroundStyle(.white.opacity(0.8)) }
            }
            .font(isSmall ? .caption : .callout)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(.black.opacity(0.55)))
            Spacer()
            if part.isStill, let title = part.title {
                let lines = (part.text ?? "").split(separator: "\n").map(String.init)
                VStack(alignment: .leading, spacing: isSmall ? 1 : 3) {
                    Text(title).font(isSmall ? .callout.bold() : .title3.bold())
                    ForEach(lines.indices, id: \.self) { i in
                        Text(lines[i]).font(isSmall ? .caption2 : .callout)
                            .foregroundStyle(i == 0 ? .white : Theme.ball).fontWeight(i == 0 ? .regular : .semibold)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(isSmall ? 8 : 12)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.66)))
                .frame(maxWidth: isSmall ? .infinity : 460, alignment: .leading)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(isSmall ? 8 : 12)
        .allowsHitTesting(false)
    }
}

private struct FilmControls: View {
    let film: Film
    @Bindable var playback: PlaybackModel

    /// Where a stroke, or a whole video, begins.
    private var starts: [Double] {
        film.parts.enumerated().compactMap { i, p in
            guard i > 0 else { return p.start }
            let before = film.parts[i - 1]
            return p.stroke != before.stroke || p.clip != before.clip || p.chapter != before.chapter ? p.start : nil
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                button("backward.end.fill", "Previous stroke") { if let t = starts.last(where: { $0 < playback.time - 1 }) { playback.seek(to: t) } }
                Button { playback.togglePlay() } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 16, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 38, height: 38).background(Circle().fill(Theme.ball)).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
                #if os(macOS)
                .keyboardShortcut(.space, modifiers: [])
                #endif
                button("forward.end.fill", "Next stroke") { if let t = starts.first(where: { $0 > playback.time + 0.1 }) { playback.seek(to: t) } }
                FilmSlider(film: film, playback: playback)
                FilmClock(playback: playback, duration: film.duration)
                Menu {
                    Toggle("Body", isOn: layer(.body))
                    Toggle("Ball", isOn: layer(.ball))
                    Toggle("Path of the hand", isOn: layer(.swing))
                } label: {
                    Image(systemName: "eye").font(.system(size: 15, weight: .medium)).frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("What is shown")
                .accessibilityLabel("What is shown")
            }
            if film.chapters.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(film.chapters) { c in ChapterChip(chapter: c, film: film, playback: playback) }
                    }
                }
            }
        }
        .foregroundStyle(.primary)
        .disabled(film.parts.isEmpty)
    }

    private func layer(_ l: OverlayRenderer.Layers) -> Binding<Bool> {
        Binding(get: { playback.layers.contains(l) }, set: { if $0 { playback.layers.insert(l) } else { playback.layers.remove(l) } })
    }

    private func button(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).frame(width: 30, height: 32).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .help(name)
            .accessibilityLabel(name)
    }
}

private struct ChapterChip: View {
    let chapter: Film.Chapter
    let film: Film
    let playback: PlaybackModel
    var body: some View {
        let on = film.chapter(at: playback.time)?.id == chapter.id
        Button { playback.seek(to: chapter.start) } label: {
            Text(chapter.title).font(.subheadline.weight(on ? .semibold : .medium))
                .foregroundStyle(on ? AnyShapeStyle(.black) : AnyShapeStyle(.primary))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(on ? AnyShapeStyle(Theme.ball) : AnyShapeStyle(Color.white.opacity(0.10))))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct FilmClock: View {
    let playback: PlaybackModel
    let duration: Double
    private func text(_ t: Double) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }
    var body: some View {
        Text("\(text(playback.time)) / \(text(duration))").font(.caption).monospacedDigit().lineLimit(1).fixedSize()
            .accessibilityLabel("Time \(text(playback.time)) of \(text(duration))")
    }
}

/// Moves through the film. The gaps are where a new chapter begins.
private struct FilmSlider: View {
    let film: Film
    let playback: PlaybackModel

    var body: some View {
        GeometryReader { g in
            let w = max(1, g.size.width), total = max(0.1, film.duration), x = { (t: Double) -> CGFloat in CGFloat(t / total) * w }
            ZStack(alignment: .leading) {
                ForEach(film.chapters) { c in
                    let end = film.chapters.first { $0.id == c.id + 1 }?.start ?? film.duration
                    Capsule().fill(c.type.map { Theme.color(for: $0).opacity(0.75) } ?? Color.white.opacity(0.3))
                        .frame(width: max(2, x(end - c.start) - 2), height: 5).offset(x: x(c.start))
                }
                Circle().fill(.white).shadow(color: .black.opacity(0.4), radius: 1).frame(width: 15, height: 15)
                    .position(x: x(playback.time).clamped(to: 7.5...max(7.5, w - 7.5)), y: g.size.height / 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { playback.scrub(to: Double($0.location.x / w).clamped(to: 0...1) * total, done: false) }
                .onEnded { playback.scrub(to: Double($0.location.x / w).clamped(to: 0...1) * total, done: true) })
        }
        .frame(height: 32)
        .accessibilityElement()
        .accessibilityLabel("Place in the film")
        .accessibilityValue(Format.clock(playback.time))
        .accessibilityAdjustableAction { playback.seek(to: playback.time + ($0 == .increment ? 5 : -5)) }
    }
}
