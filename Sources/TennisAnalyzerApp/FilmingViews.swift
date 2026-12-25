import SwiftUI
import TennisKit

// Where to put the camera: the drawing of the court, the guide, and what to do better after a video.

/// The player's half of a court seen from above, true to scale, with the places a camera can stand at.
struct FilmingPlan: View {
    enum Use {
        /// Shows the best places and those that are good too.
        case guide
        /// Lets the player say where the camera stood.
        case choosing(Binding<CameraView>)
        /// Where the camera of a video really stood, next to the best places.
        case result(FilmingCheck.Place)
    }
    var use = Use.guide
    @Environment(\.speedUnit) private var unit

    // What is drawn, in meters: x across the court, z along it from the player's baseline towards the net.
    private static let left = -9.6, right = 9.6, back = -9.0, front = 15.4
    static let aspect = (right - left) / (front - back)

    private struct Spot { var view: CameraView, x: Double, z: Double }
    private static let choices = [Spot(view: .back, x: 0, z: -7.4), Spot(view: .sideBack, x: 6.2, z: -6), Spot(view: .side, x: 7.9, z: 0.2), Spot(view: .sideFront, x: 7.6, z: 7.2), Spot(view: .front, x: 0, z: 13.7)]

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / (Self.right - Self.left), geo.size.height / (Self.front - Self.back))
            let origin = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2 + (Self.front + Self.back) / 2 * scale)
            let at = { (x: Double, z: Double) in CGPoint(x: origin.x + x * scale, y: origin.y - z * scale) }
            ZStack {
                Canvas { ctx, size in draw(&ctx, size, scale, at) }
                switch use {
                case .guide:
                    ForEach([-1.0, 1], id: \.self) { side in
                        CameraMarker(look: .best).position(at(side * FilmingCheck.best.aside, -FilmingCheck.best.behind))
                    }
                    CameraMarker(look: .good).position(at(0, -FilmingCheck.best.behind))
                    ForEach([-1.0, 1], id: \.self) { side in CameraMarker(look: .good).position(at(side * 8.3, -1.6)) }
                case .choosing(let selection):
                    ForEach(Self.choices, id: \.view) { spot in
                        let on = selection.wrappedValue == spot.view
                        Button { selection.wrappedValue = on ? .auto : spot.view } label: {
                            CameraMarker(look: on ? .best : .plain).contentShape(Circle().inset(by: -6))
                        }
                        .buttonStyle(.plain)
                        .help(spot.view.displayName)
                        .accessibilityLabel(spot.view.displayName)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .position(at(spot.x, spot.z))
                    }
                case .result(let place):
                    let real = shown(place)
                    ForEach([-1.0, 1], id: \.self) { side in
                        let best = (x: side * FilmingCheck.best.aside, z: -FilmingCheck.best.behind)
                        if hypot(real.x - best.x, real.z - best.z) > 2.6 { CameraMarker(look: .best).scaleEffect(0.8).position(at(best.x, best.z)) }
                    }
                    CameraMarker(look: .real).position(at(real.x, real.z))
                }
            }
        }
        .aspectRatio(Self.aspect, contentMode: .fit)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Camera positions around the court")
    }

    /// One further away is drawn at the edge.
    private func shown(_ place: FilmingCheck.Place) -> (x: Double, z: Double) {
        (place.aside.clamped(to: (Self.left + 1.5)...(Self.right - 1.5)), (-place.behind).clamped(to: (Self.back + 1.5)...(Self.front - 1.5)))
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ scale: CGFloat, _ at: (Double, Double) -> CGPoint) {
        func box(_ x0: Double, _ z0: Double, _ x1: Double, _ z1: Double) -> CGRect {
            let a = at(x0, z1), b = at(x1, z0)
            return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        }
        ctx.clip(to: Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 12))
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(light: 0xDCE8E1, dark: 0x1C2C26)))
        let wide = CourtModel.doublesHalfWidth, single = CourtModel.singlesHalfWidth, net = CourtModel.netY, service = net - 6.4
        ctx.fill(Path(box(-wide, 0, wide, Self.front + 1)), with: .color(Theme.court))
        var lines = Path()
        func line(_ x0: Double, _ z0: Double, _ x1: Double, _ z1: Double) { lines.move(to: at(x0, z0)); lines.addLine(to: at(x1, z1)) }
        line(-wide, 0, wide, 0)
        for s in [-1.0, 1] { line(s * wide, 0, s * wide, Self.front + 1); line(s * single, 0, s * single, Self.front + 1) }
        line(-single, service, single, service); line(0, service, 0, Self.front + 1); line(0, 0, 0, 0.35)
        ctx.stroke(lines, with: .color(.white.opacity(0.9)), lineWidth: 1.2)
        var tape = Path()
        tape.move(to: at(-wide - 0.9, net)); tape.addLine(to: at(wide + 0.9, net))
        ctx.stroke(tape, with: .color(.primary.opacity(0.7)), lineWidth: 2.5)

        switch use {
        case .guide:
            // Everywhere here is as good as in the marked places.
            for s in [-1.0, 1] {
                let area = Path(roundedRect: s < 0 ? box(-8.9, -8.6, -4, -3.6) : box(4, -8.6, 8.9, -3.6), cornerRadius: 1.2 * scale)
                ctx.fill(area, with: .color(Theme.good.opacity(0.22)))
                ctx.stroke(area, with: .color(Theme.good.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            cone(&ctx, from: at(FilmingCheck.best.aside, -FilmingCheck.best.behind), to: at(0, 0.6), 0.30)
            measure(&ctx, scale, at)
        case .choosing(let selection):
            if let spot = Self.choices.first(where: { $0.view == selection.wrappedValue }) { cone(&ctx, from: at(spot.x, spot.z), to: at(0, 0.3), 0.34) }
        case .result(let place): cone(&ctx, from: at(shown(place).x, shown(place).z), to: at(0, 0.3), 0.34)
        }

        let you = at(0, 0), r = max(9, 0.8 * scale)
        ctx.fill(Path(ellipseIn: CGRect(x: you.x - r, y: you.y - r, width: 2 * r, height: 2 * r)), with: .color(Theme.ball))
        ctx.draw(Text("You").font(.system(size: 9, weight: .bold)).foregroundStyle(.black), at: you)
    }

    /// What a camera sees.
    private func cone(_ ctx: inout GraphicsContext, from: CGPoint, to: CGPoint, _ opacity: Double) {
        let angle = atan2(to.y - from.y, to.x - from.x), reach = hypot(to.x - from.x, to.y - from.y) * 1.4
        var cone = Path()
        cone.move(to: from)
        cone.addArc(center: from, radius: reach, startAngle: .radians(angle - 0.42), endAngle: .radians(angle + 0.42), clockwise: false)
        cone.closeSubpath()
        ctx.fill(cone, with: .color(Theme.ball.opacity(opacity)))
    }

    /// How far back and how far to the side the best place is.
    private func measure(_ ctx: inout GraphicsContext, _ scale: CGFloat, _ at: (Double, Double) -> CGPoint) {
        let (aside, behind) = FilmingCheck.best, ink = Color.primary.opacity(0.75)
        func arrow(_ a: CGPoint, _ b: CGPoint) {
            let angle = atan2(b.y - a.y, b.x - a.x)
            var p = Path()
            p.move(to: a); p.addLine(to: b)
            for (end, way) in [(a, 0.0), (b, Double.pi)] { for turn in [-0.5, 0.5] { p.move(to: end); p.addLine(to: CGPoint(x: end.x + 5 * cos(angle + way + turn), y: end.y + 5 * sin(angle + way + turn))) } }
            ctx.stroke(p, with: .color(ink), lineWidth: 1.2)
        }
        func label(_ text: String, at p: CGPoint) {
            let shown = ctx.resolve(Text(text).font(.caption2.weight(.bold)).foregroundStyle(ink)), size = shown.measure(in: CGSize(width: 80, height: 40))
            ctx.fill(Path(roundedRect: CGRect(x: p.x - size.width / 2 - 4, y: p.y - size.height / 2 - 1, width: size.width + 8, height: size.height + 2), cornerRadius: 4), with: .color(Theme.surface))
            ctx.draw(shown, at: p)
        }
        let x = aside / 2 + 0.2, z = -behind - 1.9
        arrow(at(x, -0.15), at(x, -behind)); label(FilmingCheck.length(behind, unit), at: at(x, -behind / 2))
        arrow(at(0, z), at(aside, z)); label(FilmingCheck.length(aside, unit), at: at(aside / 2, z))
    }
}

private struct CameraMarker: View {
    enum Look { case best, good, plain, real }
    var look: Look
    var body: some View {
        let size: CGFloat = look == .good ? 24 : 30
        Image(systemName: "video.fill")
            .font(.system(size: size * 0.4, weight: .semibold))
            .foregroundStyle(look == .best ? AnyShapeStyle(.white) : look == .real ? AnyShapeStyle(.black) : AnyShapeStyle(.primary))
            .frame(width: size, height: size)
            .background(Circle().fill(look == .best ? Theme.accent : look == .real ? Theme.ball : Theme.surface))
            .overlay(Circle().strokeBorder(look == .best ? Color.white.opacity(0.7) : look == .real ? Color.black.opacity(0.6) : look == .good ? Theme.good.opacity(0.8) : Theme.hairline, lineWidth: 1.5))
            .overlay(alignment: .topTrailing) {
                if look == .best { Image(systemName: "star.fill").font(.system(size: 11)).foregroundStyle(Theme.ball).shadow(color: .black.opacity(0.7), radius: 1).offset(x: 4, y: -4) }
            }
    }
}

// MARK: - The guide

/// Everything about filming on one page.
struct FilmingGuideView: View {
    @State private var width: CGFloat = 800

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                BestPlaceCard(isNarrow: width < 640)
                Card("Set up the camera") {
                    VStack(alignment: .leading, spacing: 14) { ForEach(Self.steps.indices, id: \.self) { step($0 + 1, Self.steps[$0]) } }
                }
                Card("What each place shows", subtitle: "More dots mean more exact") { PlaceTable(isNarrow: width < 640) }
                Card("If you can’t stand there") {
                    VStack(alignment: .leading, spacing: 10) {
                        IconLine("Anywhere from 4 to 9 m to the side and 4 to 9 m behind the baseline is as good.", symbol: "checkmark.circle.fill", color: Theme.good)
                        IconLine("Behind the middle works too, as long as you don’t stand right in front of the camera: your body then hides the ball as it leaves the racket.", symbol: "checkmark.circle.fill", color: Theme.good)
                        IconLine("On the ground or on a bag is the worst place for speeds: the lines of the court then lie almost on top of each other.", symbol: "xmark.circle.fill", color: Theme.poor)
                        IconLine("Closer than 5 m, your feet or the ball leave the picture.", symbol: "xmark.circle.fill", color: Theme.poor)
                    }
                }
                Text("How exact each place is was measured with the app’s own simulated player and ball, filmed from 181 places around the baseline.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(width < 640 ? 16 : 28)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas)
        .background { GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, new in width = new } } }
        .navigationTitle("How to Film")
    }

    static let steps: [(title: String, text: String)] = [
        ("Head height or higher", "1.6 to 3 m. Best clipped to the fence or on a tripod. Filmed by hand works too, a little less exactly."),
        ("Phone sideways, normal lens (1×)", "The wide 0.5× lens makes the ball too small."),
        ("1080p or 4K, 60 pictures a second or more", "On an iPhone: Settings, Camera, Record Video. For serves, slow motion at 120 or 240 is even more exact."),
        ("Aim at yourself on the baseline", "Your feet, the net and the near half of the court belong in the picture, with room above you for the toss."),
        ("Enter your height in the app", "Body measures and running speeds are worked out from it."),
    ]

    private func step(_ n: Int, _ s: (title: String, text: String)) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)").font(.figure(17)).foregroundStyle(Theme.accent).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(s.title).font(.callout.weight(.semibold))
                Text(s.text).font(.callout).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The recommendation, with the drawing.
struct BestPlaceCard: View {
    var isNarrow: Bool
    /// Leads to the whole guide where this card stands alone.
    var more: (() -> Void)?
    @Environment(\.speedUnit) private var unit

    var body: some View {
        Card {
            if isNarrow {
                VStack(alignment: .leading, spacing: 16) { text; FilmingPlan().frame(maxWidth: 320).frame(maxWidth: .infinity) }
            } else {
                HStack(alignment: .top, spacing: 26) { FilmingPlan().frame(width: 290); text }
            }
        }
    }

    private var text: some View {
        let (aside, behind) = FilmingCheck.best
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("The best place").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                Text("A back corner of the court").font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
            }
            Text("Stand the camera about \(FilmingCheck.length(behind, unit)) behind the baseline and \(FilmingCheck.length(aside, unit)) to one side of the middle, which is just outside the doubles line. Both corners work. The one on the side where you hit your forehand shows a little more of how your shoulders turn.")
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                IconLine("Your body never hides the ball, so its speed comes out most exactly.", symbol: "gauge.with.dots.needle.67percent", color: Theme.accent)
                IconLine("Swing path, contact point, shoulder turn and knees can all be seen.", symbol: "figure.tennis", color: Theme.accent)
                IconLine("The lines of the court are easy to find.", symbol: "sportscourt", color: Theme.accent)
            }
            HStack(spacing: 16) {
                legend(.best, "Best")
                legend(.good, "Good too")
            }
            .padding(.top, 2)
            if let more { Button("The Whole Guide", action: more).buttonStyle(QuietButtonStyle()) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func legend(_ look: CameraMarker.Look, _ name: String) -> some View {
        HStack(spacing: 6) { CameraMarker(look: look).scaleEffect(0.7).frame(width: 22, height: 22); Text(name).font(.caption).foregroundStyle(.secondary) }
            .accessibilityHidden(true)
    }
}

/// How well the ball and the body are seen from each place.
private struct PlaceTable: View {
    var isNarrow: Bool

    private struct Row: Identifiable { var id: String { name }; var name: String, ball: Int, serve: Int, strokes: Int, note: String }
    private static let rows = [
        Row(name: "Back corner", ball: 5, serve: 5, strokes: 5, note: "Everything at once"),
        Row(name: "Behind the middle", ball: 4, serve: 4, strokes: 4, note: "Best for footwork and for how far to the side the toss goes. Doesn’t show the contact point in front of you."),
        Row(name: "From the side", ball: 4, serve: 5, strokes: 4, note: "Best for contact point, knees and toss. Where the ball lands is less exact, and how far your shoulders turn often can’t be told."),
        Row(name: "From the net", ball: 2, serve: 3, strokes: 3, note: "The ball flies at the camera: its speed is only rough, and now and then a stroke is missed."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Self.rows) { r in
                VStack(alignment: .leading, spacing: 6) {
                    if isNarrow {
                        Text(r.name).font(.callout.weight(.semibold))
                        HStack(spacing: 14) { ratings(r) }
                    } else {
                        HStack(spacing: 18) { Text(r.name).font(.callout.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading); ratings(r) }
                    }
                    Text(r.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                if r.id != Self.rows.last?.id { Divider() }
            }
        }
    }

    @ViewBuilder private func ratings(_ r: Row) -> some View {
        rating("Ball speed", r.ball)
        rating("Serve", r.serve)
        rating("Strokes", r.strokes)
    }

    private func rating(_ name: String, _ n: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.caption2).foregroundStyle(.secondary)
            HStack(spacing: 3) { ForEach(0..<5, id: \.self) { Circle().fill($0 < n ? Theme.accent : Theme.quiet.opacity(0.25)).frame(width: 9, height: 9) } }
        }
        .frame(width: 74, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(n) of 5")
    }
}

extension View {
    /// The guide on top of what one is doing.
    func filmingGuide(isPresented: Binding<Bool>) -> some View {
        sheet(isPresented: isPresented) {
            NavigationStack {
                FilmingGuideView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { isPresented.wrappedValue = false } } }
            }
            .sheetSize(width: 700...820, height: 640...860)
        }
    }
}

// MARK: - After a video

/// What would make the next video easier to measure, judging by this one.
struct FilmingAdviceCard: View {
    let check: FilmingCheck
    @Environment(\.speedUnit) private var unit
    @State private var showsGuide = false

    var body: some View {
        if !check.hints.isEmpty {
            Card("For your next video", subtitle: check.place.map { "This camera stood \($0.text(unit))." }) {
                ForEach(check.hints.prefix(3)) { hint in FilmingHint(check: check, hint: hint) }
                Button("How to Film") { showsGuide = true }.buttonStyle(QuietButtonStyle())
            }
            .filmingGuide(isPresented: $showsGuide)
        }
    }
}

struct FilmingHint: View {
    let check: FilmingCheck
    let hint: FilmingCheck.Hint
    @Environment(\.speedUnit) private var unit

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).frame(width: 22).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(check.title(hint, unit)).font(.callout.weight(.semibold))
                Text(check.reason(hint)).font(.callout).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch hint {
        case .showCourt: "sportscourt"
        case .turnSideways: "iphone.gen3.landscape"
        case .holdStill: "hand.raised"
        case .stepBack, .fromBehind, .behindBaseline: "arrow.down"
        case .faster: "speedometer"
        case .toTheSide: "arrow.left.and.right"
        case .higher: "arrow.up"
        case .normalLens: "camera.aperture"
        case .comeCloser: "plus.magnifyingglass"
        case .sharper: "sparkles.tv"
        }
    }
}
