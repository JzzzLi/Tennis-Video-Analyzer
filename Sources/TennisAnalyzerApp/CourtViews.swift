import SwiftUI
import AVFoundation
import TennisKit

// The court in the picture: found by the app, or marked by hand.

/// What is known about the court of a video while its settings are open.
enum CourtSearch: Equatable {
    case looking
    /// `moves`: the camera turned or zoomed while it filmed.
    case nothing(moves: Bool)
    /// `time`: the moment whose picture this camera belongs to, if it moves.
    case found(CourtCamera, time: Double?)

    init(_ survey: CourtFinder.Survey) { self = survey.camera.map { .found($0, time: survey.time) } ?? .nothing(moves: survey.moves) }

    var moves: Bool {
        switch self {
        case .looking: false
        case .nothing(let moves): moves
        case .found(_, let time): time != nil
        }
    }
}

extension AnalysisSettings {
    /// The camera these settings lead to.
    func courtCamera(found: CourtSearch, video: VideoInfo?) -> CourtCamera? {
        if let court, let video { return court.camera(width: video.displayWidth, height: video.displayHeight, fieldOfView: lensFieldOfViewDegrees) }
        if case .found(let camera, _) = found, ignoresFoundCourt != true { return camera }
        return nil
    }
}

/// The court's lines the way a camera sees them, to lie over its picture.
struct CourtLines: View {
    let camera: CourtCamera
    var body: some View {
        Canvas { ctx, size in
            let k = size.width / camera.width
            func path(_ rows: [[Vec2]]) -> Path {
                var p = Path()
                for row in rows { p.addLines(row.map { CGPoint(x: $0.x * k, y: $0.y * k) }) }
                return p
            }
            let lines = path(camera.seenLines()), net = path(camera.seenNet())
            ctx.stroke(lines, with: .color(.black.opacity(0.4)), lineWidth: 3.5)
            ctx.stroke(lines, with: .color(Theme.ball), lineWidth: 1.6)
            ctx.stroke(net, with: .color(.black.opacity(0.4)), style: StrokeStyle(lineWidth: 3.5, dash: [6, 4]))
            ctx.stroke(net, with: .color(Theme.ball), style: StrokeStyle(lineWidth: 1.6, dash: [6, 4]))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Part of a video's settings: shows what the app takes for the court, right on the picture, and lets the player
/// correct it.
struct CourtCard: View {
    @Binding var settings: AnalysisSettings
    let found: CourtSearch
    let videoURL: URL
    let info: VideoInfo?
    @State private var picture: CGImage?
    @State private var marking = false

    private var camera: CourtCamera? { settings.courtCamera(found: found, video: info) }
    private var foundCamera: CourtCamera? { if case .found(let c, _) = found { c } else { nil } }
    /// The moment whose picture is shown: the lines belong to it if the camera moves.
    private var time: Double {
        if let marked = settings.court { return marked.time ?? usualTime }
        if case .found(_, let time?) = found { return time }
        return usualTime
    }
    private var usualTime: Double { min(1, (info?.duration ?? 0) / 2) }
    private var aspect: CGFloat { info.map { $0.displaySize.height > 0 ? $0.displaySize.width / $0.displaySize.height : 16 / 9 } ?? 16 / 9 }

    var body: some View {
        Card("The court", subtitle: "Its lines tell how far away everything is. That makes ball speeds and distances exact.") {
            ZStack {
                Theme.hero
                if let picture { Image(decorative: picture, scale: 1).resizable() }
                if let camera { CourtLines(camera: camera) }
                if found == .looking, settings.court == nil {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Looking for the lines…").font(.callout.weight(.medium)) }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Capsule().fill(.regularMaterial))
                }
            }
            .aspectRatio(aspect, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            // A video filmed upright would fill the whole sheet.
            .frame(height: aspect < 1.3 ? 320 : nil)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(camera == nil ? "A picture of your video" : "A picture of your video with the court's lines drawn over it")

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) { verdict.frame(minWidth: 220, idealWidth: 220, maxWidth: .infinity, alignment: .leading); buttons }
                VStack(alignment: .leading, spacing: 10) { verdict; buttons }
            }
        }
        .task(id: time) { if let new = await Stills.shared.image(videoURL, at: time, longSide: 1100), !Task.isCancelled { picture = new } }
        .workSheet(isPresented: $marking) {
            CourtMarkupView(videoURL: videoURL, info: info, settings: $settings, start: settings.court?.marks ?? foundCamera?.bestLandmarks() ?? [],
                            moves: found.moves, startTime: time)
        }
    }

    @ViewBuilder private var verdict: some View {
        if settings.court != nil {
            if camera != nil {
                IconLine("Marked by you. The yellow lines should lie on the court’s lines.", symbol: "checkmark.circle.fill", color: Theme.good)
            } else {
                IconLine("The points you marked don’t fit together.", symbol: "exclamationmark.triangle.fill", color: Theme.fair)
            }
        } else {
            switch found {
            case .looking: Text("You can also mark it yourself.").font(.callout).foregroundStyle(.secondary)
            case .found where settings.ignoresFoundCourt == true:
                IconLine("The court isn’t used, so speeds and distances are only rough.", symbol: "circle.slash", color: Theme.quiet)
            case .found:
                VStack(alignment: .leading, spacing: 4) {
                    IconLine("Found! If the yellow lines don’t lie on the court’s lines, move them.", symbol: "checkmark.circle.fill", color: Theme.good)
                    if found.moves { Text("The camera moves in this video. The app follows it.").font(.caption).foregroundStyle(.secondary) }
                }
            case .nothing(let moves):
                IconLine(moves ? "The camera moves in this video, and the app couldn’t find the lines by itself. Show it four points where lines meet."
                         : "The app couldn’t find the lines by itself. Show it four points where lines meet.", symbol: "hand.point.up.left.fill", color: Theme.fair)
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: 8) {
            if settings.court != nil {
                Button("Remove") { settings.court = nil }.buttonStyle(QuietButtonStyle())
                Button("Change…") { marking = true }.buttonStyle(QuietButtonStyle())
            } else if foundCamera != nil {
                if settings.ignoresFoundCourt == true {
                    Button("Use It") { settings.ignoresFoundCourt = nil }.buttonStyle(QuietButtonStyle())
                } else {
                    Button("Don’t Use It") { settings.ignoresFoundCourt = true }.buttonStyle(QuietButtonStyle())
                    Button("Move Lines…") { marking = true }.buttonStyle(QuietButtonStyle())
                }
            } else {
                Button("Mark the Court…") { marking = true }.buttonStyle(AccentButtonStyle())
            }
        }
        .fixedSize()
    }
}

extension View {
    /// A sheet for work with the finger on a picture. On a phone it covers the screen: dragging would pull a sheet down.
    @ViewBuilder func workSheet<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(iOS)
        fullScreenCover(isPresented: isPresented, content: content)
        #else
        sheet(isPresented: isPresented, content: content)
        #endif
    }
}

// MARK: - Marking

/// Marking the court in a picture of the video: any four points where lines meet, picked on a map if the suggested one
/// can't be seen. The lines that follow from them are drawn right away, and jump onto the lines in the picture if they are near.
struct CourtMarkupView: View {
    let videoURL: URL
    let info: VideoInfo?
    @Binding var settings: AnalysisSettings
    /// What is marked already.
    let start: [CourtMark]
    /// The camera moves: then all points have to be marked in the same picture.
    var moves = false
    /// The moment whose picture comes first.
    var startTime: Double? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var marks: [CourtMark] = []
    /// The point to show next.
    @State private var current: CourtLandmark?
    /// From the marks alone, and moved onto the lines in the picture.
    @State private var rough: CourtCamera?
    @State private var exact: CourtCamera?
    @State private var snaps = true
    /// Points put where they are by hand, not taken from what the app found.
    @State private var placed: Set<Int> = []
    @State private var isPressed = false
    @State private var moving: Int?
    @State private var aim: Vec2?
    @State private var time = 0.0
    @State private var image: CGImage?
    /// The same for the search for lines, and when it is from.
    @State private var grey: CourtFinder.Picture?
    @State private var greyTime: Double?

    private var size: CGSize { info?.displaySize ?? CGSize(width: image?.width ?? 16, height: image?.height ?? 9) }
    private var camera: CourtCamera? { snaps ? exact ?? rough : rough }
    /// Four are enough, unless they all lie on one line.
    private var isDone: Bool { marks.count >= 4 && CourtModel.besideTheLine(marks.map(\.landmark.place)) > 0 }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                if geo.size.width > 620 {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 10) { picture; slider }
                        VStack(alignment: .leading, spacing: 12) {
                            instruction
                            map.frame(maxWidth: .infinity)
                            buttons
                        }
                        .frame(width: 236)
                    }
                    .padding(16)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        picture.frame(height: min(geo.size.height * 0.42, geo.size.width / max(0.5, size.width / max(1, size.height))))
                        slider
                        HStack(alignment: .top, spacing: 14) {
                            VStack(alignment: .leading, spacing: 12) { instruction; buttons }.frame(maxWidth: .infinity, alignment: .leading)
                            map
                        }
                    }
                    .padding(12)
                }
            }
            .background(Theme.canvas)
            .navigationTitle("Mark the Court")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: finish).disabled(camera == nil) }
            }
        }
        .onAppear {
            marks = start
            current = isDone ? nil : CourtModel.nextLandmark(after: nil, marked: marks.map(\.id))
            if time == 0 { time = startTime ?? min(1, (info?.duration ?? 0) / 2) }
            refit()
            #if DEBUG
            Self.done = finish
            #endif
        }
        .task(id: time) { await load() }
        // Jumps onto the lines once the points rest.
        .task(id: Attempt(marks: marks, picture: greyTime, rests: moving == nil)) { await snap() }
        .sheetSize("court", width: 820...1040, height: 560...700)
    }

    #if DEBUG
    /// Where the parts are in the window, for clicks in development checks.
    static var frames: [String: CGRect] = [:]
    /// What “Done” does.
    static var done: () -> Void = {}
    #endif

    private struct Attempt: Equatable { var marks: [CourtMark], picture: Double?, rests: Bool }

    // MARK: Parts

    private var instruction: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let current {
                Text(isDone ? "\(tapVerb) on" : marks.count < 4 ? "Point \(marks.count + 1) of 4" : "One more, as all of these lie on one line").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Text(current.name.prefix(1).uppercased() + current.name.dropFirst()).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Text("\(tapVerb) it in the picture. Left and right are as you face the net. Not in the picture? Pick another point on the map.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if camera == nil {
                Text("These points don’t fit together").font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Text("Compare them with the map, and drag the wrong one to its place.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Do the yellow lines lie on the court’s lines?").font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Text("If not, drag a point to where it belongs, or add one from the map.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if exact != nil { Toggle("Jump onto the lines", isOn: $snaps).font(.callout) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var map: some View {
        MarkingMap(marks: marks, current: current?.id) { current = $0 }
            .frame(minWidth: 120, maxWidth: 156, minHeight: 200, maxHeight: 330)
            #if DEBUG
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("window")) } action: { Self.frames["map"] = $0 }
            #endif
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Button("Undo") {
                guard let last = marks.popLast() else { return }
                current = last.landmark
                refit()
            }
            .disabled(marks.isEmpty)
            Button("Start Over") {
                marks = []
                placed = []
                current = CourtModel.landmarks.first
                refit()
            }
            .disabled(marks.isEmpty)
        }
        .buttonStyle(QuietButtonStyle())
    }

    @ViewBuilder private var slider: some View {
        if moves, !marks.isEmpty {
            Text("The camera moves in this video, so all points have to be marked in this one picture. Start over to take another one.")
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 10) {
                Text("Other picture").font(.caption).foregroundStyle(.secondary).fixedSize()
                Slider(value: $time, in: 0...max(0.1, (info?.duration ?? 1) - 0.05)).labelsHidden()
                Text(Format.clock(time)).monospacedDigit().font(.caption)
            }
            .help("Another moment of the video, if somebody stands in the way")
        }
    }

    private var picture: some View {
        GeometryReader { geo in
            let rect = aspectFitRect(size, in: CGRect(origin: .zero, size: geo.size)), k = rect.width / max(1, size.width)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.stage)
                ZStack(alignment: .topLeading) {
                    if let image { Image(decorative: image, scale: 1).resizable() } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                    if let camera { CourtLines(camera: camera) }
                    ForEach(marks) { m in
                        let at = shown(m), on = moving == m.id
                        Circle().strokeBorder(Theme.ball, lineWidth: 2.5).background(Circle().fill(.black.opacity(0.25)))
                            .frame(width: on ? 24 : 16, height: on ? 24 : 16)
                            .shadow(color: .black.opacity(0.6), radius: 1.5)
                            .position(x: at.x * k, y: at.y * k)
                    }
                    if let aim, let image { loupe(image, at: aim, k: k, in: rect.size) }
                }
                .frame(width: rect.width, height: rect.height)
                #if DEBUG
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("window")) } action: { Self.frames["picture"] = $0 }
                #endif
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .offset(x: rect.minX, y: rect.minY)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let p = spot(g.location, in: rect)
                    if !isPressed { isPressed = true; grab(at: spot(g.startLocation, in: rect), scale: k) }
                    aim = p
                    if let moving, let i = marks.firstIndex(where: { $0.id == moving }), g.translation != .zero {
                        marks[i].spot = p
                        placed.insert(moving)
                        refit()
                    }
                }
                .onEnded { g in
                    if moving == nil, let current { place(current, at: spot(g.location, in: rect)) }
                    isPressed = false
                    moving = nil
                    aim = nil
                })
            #if os(macOS)
            .onContinuousHover { phase in
                guard moving == nil else { return }
                if case .active(let q) = phase, current != nil, rect.contains(q) { aim = spot(q, in: rect) } else { aim = nil }
            }
            #endif
        }
        .accessibilityLabel("Picture of the video to mark the court in")
    }

    private func spot(_ q: CGPoint, in rect: CGRect) -> Vec2 {
        let k = rect.width / max(1, size.width)
        return Vec2(((q.x - rect.minX) / k).clamped(to: 0...size.width), ((q.y - rect.minY) / k).clamped(to: 0...size.height))
    }

    /// The surroundings of the pointer enlarged, so that a line can be hit exactly.
    private func loupe(_ image: CGImage, at p: Vec2, k: CGFloat, in frame: CGSize) -> some View {
        let r: CGFloat = 58, zoom = max(4 * k, 1.2), q = CGPoint(x: p.x * k, y: p.y * k)
        return Canvas { ctx, _ in
            ctx.fill(Path(CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r)), with: .color(.black))
            ctx.draw(Image(decorative: image, scale: 1), in: CGRect(x: r - p.x * zoom, y: r - p.y * zoom, width: size.width * zoom, height: size.height * zoom))
            var cross = Path()
            for (dx, dy) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] { cross.move(to: CGPoint(x: r + 5 * dx, y: r + 5 * dy)); cross.addLine(to: CGPoint(x: r + 16 * dx, y: r + 16 * dy)) }
            ctx.stroke(cross, with: .color(.black.opacity(0.5)), lineWidth: 3)
            ctx.stroke(cross, with: .color(Theme.ball), lineWidth: 1.5)
        }
        .frame(width: 2 * r, height: 2 * r)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white, lineWidth: 2))
        .shadow(radius: 4)
        // Above the pointer, where neither it nor a finger hides it; beside it where there is no room.
        .position(q.y > 2 * r + 24 ? CGPoint(x: q.x.clamped(to: r...max(r, frame.width - r)), y: q.y - r - 24)
            : CGPoint(x: q.x + (q.x > frame.width / 2 ? -1 : 1) * (r + 44), y: q.y.clamped(to: r...max(r, frame.height - r))))
        .allowsHitTesting(false)
    }

    // MARK: Work

    /// Where a mark is drawn: on the line it jumped to, unless it is being moved.
    private func shown(_ m: CourtMark) -> Vec2 {
        guard snaps, moving == nil, let exact, let p = exact.project(Vec3(m.landmark.place.x, 0, m.landmark.place.y)) else { return m.spot }
        return p
    }

    /// Takes hold of a mark close by. While a point is still wanted only of one right there: far away on the court they
    /// lie close together.
    private func grab(at p: Vec2, scale: CGFloat) {
        let reach = (current == nil ? 22.0 : 9.0) / scale
        guard let near = marks.min(by: { shown($0).distance(to: p) < shown($1).distance(to: p) }), shown(near).distance(to: p) < reach else { return }
        // The others stay where they were seen when one is pulled off its line.
        for i in marks.indices { marks[i].spot = shown(marks[i]) }
        moving = near.id
    }

    private func place(_ landmark: CourtLandmark, at p: Vec2) {
        marks.removeAll { $0.id == landmark.id }
        marks.append(CourtMark(landmark: landmark, spot: p))
        placed.insert(landmark.id)
        current = isDone ? nil : CourtModel.nextLandmark(after: landmark.id, marked: marks.map(\.id))
        refit()
    }

    private func refit() {
        exact = nil
        rough = nil
        guard isDone, let c = CourtCalibration(marks: marks).camera(width: size.width, height: size.height, fieldOfView: settings.lensFieldOfViewDegrees) else { return }
        // Marks at the wrong places of the court don't fit any camera.
        let worst = marks.map { m in c.project(Vec3(m.landmark.place.x, 0, m.landmark.place.y))?.distance(to: m.spot) ?? .infinity }.max() ?? 0
        if worst < 0.02 * size.width { rough = c }
    }

    private func snap() async {
        guard moving == nil, let rough, let grey else { return }
        let found = await Task.detached(priority: .userInitiated) { CourtFinder.snap(rough, to: grey)?.camera }.value.map { $0.scaled(to: size.width) }
        guard !Task.isCancelled, let found else { return }
        // Not away from where somebody put a point: they know better which line it is.
        let furthest = marks.filter { placed.contains($0.id) }.map { m in found.project(Vec3(m.landmark.place.x, 0, m.landmark.place.y))?.distance(to: m.spot) ?? .infinity }.max() ?? 0
        guard furthest < 0.015 * size.width else { return }
        withAnimation(.snappy(duration: 0.25)) { exact = found }
    }

    private func load() async {
        // While the slider moves only the picture where it stops matters.
        if image != nil { try? await Task.sleep(nanoseconds: 120_000_000) }
        guard !Task.isCancelled, let picture = await Stills.shared.image(videoURL, at: time, longSide: 1920), !Task.isCancelled else { return }
        image = picture
        let taken = time, plain = await Task.detached { CourtFinder.Picture(picture) }.value
        guard !Task.isCancelled else { return }
        grey = plain
        greyTime = taken
    }

    private func finish() {
        // In one go: in an analyzed session every change is worked out at once.
        var new = settings
        new.court = CourtCalibration(marks: marks.map { CourtMark(landmark: $0.landmark, spot: shown($0)) }, fitted: snaps ? exact : nil)
        new.court?.time = time
        new.ignoresFoundCourt = nil
        settings = new
        dismiss()
    }
}

/// The court from above, the player's own side at the bottom, with the points that can be marked.
struct MarkingMap: View {
    let marks: [CourtMark]
    let current: Int?
    let pick: (CourtLandmark) -> Void

    private static let across = 13.4, along = 26.6         // m shown, with some room around

    static func spot(of landmark: CourtLandmark, in frame: CGRect) -> CGPoint { spot(landmark.place, in: frame) }
    private static func scale(_ size: CGSize) -> CGFloat { min(size.width / across, size.height / along) }
    private static func spot(_ p: Vec2, in frame: CGRect) -> CGPoint {
        CGPoint(x: frame.midX + p.x * scale(frame.size), y: frame.midY + (CourtModel.length / 2 - p.y) * scale(frame.size))
    }

    var body: some View {
        GeometryReader { geo in
            let s = Self.scale(geo.size), place = { (p: Vec2) in Self.spot(p, in: CGRect(origin: .zero, size: geo.size)) }
            Canvas { ctx, size in
                ctx.fill(Path(roundedRect: CGRect(x: size.width / 2 - Self.across / 2 * s, y: size.height / 2 - Self.along / 2 * s, width: Self.across * s, height: Self.along * s), cornerRadius: 8),
                         with: .color(Color(light: 0xDCE8E1, dark: 0x1C2C26)))
                let a = place(Vec2(-CourtModel.doublesHalfWidth, CourtModel.length)), b = place(Vec2(CourtModel.doublesHalfWidth, 0))
                ctx.fill(Path(CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)), with: .color(Theme.court))
                var lines = Path(), net = Path()
                for (p, q) in CourtModel.lines { lines.move(to: place(p)); lines.addLine(to: place(q)) }
                ctx.stroke(lines, with: .color(.white.opacity(0.9)), lineWidth: 1)
                net.move(to: place(CourtModel.netLine.0)); net.addLine(to: place(CourtModel.netLine.1))
                ctx.stroke(net, with: .color(.primary.opacity(0.7)), lineWidth: 2)
                for l in CourtModel.landmarks {
                    let q = place(l.place), isMarked = marks.contains { $0.id == l.id }, isNext = l.id == current, r: CGFloat = isNext ? 7.5 : 4.5
                    let dot = Path(ellipseIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r))
                    ctx.fill(dot, with: .color(isNext || isMarked ? Theme.ball : .white))
                    ctx.stroke(dot, with: .color(.black.opacity(isNext || isMarked ? 0.8 : 0.35)), lineWidth: isNext ? 2 : 1)
                    if isMarked, !isNext { ctx.fill(Path(ellipseIn: CGRect(x: q.x - 1.8, y: q.y - 1.8, width: 3.6, height: 3.6)), with: .color(.black.opacity(0.8))) }
                }
                ctx.draw(Text("You").font(.system(size: 10, weight: .bold)).foregroundStyle(.primary), at: place(Vec2(0, -0.85)))
            }
            .contentShape(Rectangle())
            .onTapGesture { q in
                guard let near = CourtModel.landmarks.min(by: { hypot(place($0.place).x - q.x, place($0.place).y - q.y) < hypot(place($1.place).x - q.x, place($1.place).y - q.y) }) else { return }
                pick(near)
            }
        }
        .accessibilityLabel("Map of the court with the points that can be marked; your side is at the bottom")
    }
}
