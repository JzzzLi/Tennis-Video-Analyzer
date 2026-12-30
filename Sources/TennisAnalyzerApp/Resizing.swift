import SwiftUI

// Sizes the player can change: what is remembered of them, and the grips to drag.

/// A part of the app that can be made larger or smaller.
enum AdjustablePart: String, CaseIterable {
    // Shares of the window, so that they still fit when the window changes.
    /// The video next to the details.
    case videoWidth
    /// The video above the details, in narrow windows and on a phone.
    case videoHeight
    /// The pictures of the key moments below the video; 0 = none.
    case keyMoments
    /// The two pictures of a comparison.
    case comparison
    /// The film of the role model.
    case film

    // Points.
    /// A picture next to what was measured in it.
    case picture
    /// A picture of a moment on the page to learn from somebody.
    case lesson
    // Heights of drawings.
    /// The ball's way during the toss.
    case toss
    /// Where the balls came down.
    case landing
    /// The way run on the court.
    case court
    /// Speeds as bars.
    case speeds
    /// Everything drawn over the time of the video.
    case overTime
    /// Session by session.
    case progress
}

/// The sizes the player has chosen. What was never touched is as large as the app finds best.
struct LayoutSizes: Codable, Equatable {
    private var chosen: [String: Double] = [:]

    subscript(part: AdjustablePart) -> CGFloat? {
        get { chosen[part.rawValue].map { CGFloat($0) } }
        set { chosen[part.rawValue] = newValue.map { Double($0) } }
    }

    /// Of a sheet, by its name.
    subscript(sheet name: String) -> CGSize? {
        get {
            guard let w = chosen["sheet \(name) width"], let h = chosen["sheet \(name) height"] else { return nil }
            return CGSize(width: w, height: h)
        }
        set {
            chosen["sheet \(name) width"] = newValue.map { Double($0.width) }
            chosen["sheet \(name) height"] = newValue.map { Double($0.height) }
        }
    }

    var isUsual: Bool { chosen.isEmpty }
}

/// A command from the menu, for the page in front.
struct SizeCommand: Equatable {
    enum Kind { case larger, smaller }
    let id = UUID()
    let kind: Kind
    /// What it makes of a size.
    func applied(to size: CGFloat) -> CGFloat { kind == .larger ? size * 1.1 : size / 1.1 }
}

extension ClosedRange where Bound == CGFloat {
    /// From one size to another. If there is no room between them, the first is all there is.
    static func sizes(_ from: CGFloat, _ to: CGFloat) -> Self { from...Swift.max(from, to) }
    func fitting(_ v: CGFloat) -> CGFloat { Swift.min(Swift.max(v, lowerBound), upperBound) }
}

/// A grip on the border of something that can be made larger or smaller. Dragging it moves the border, two clicks bring back
/// the usual size.
struct ResizeGrip: View {
    /// Which way it moves.
    let axis: Axis
    /// What changes: "the video".
    let name: String
    /// The size now, and what is possible.
    let size: CGFloat
    let range: ClosedRange<CGFloat>
    /// How much the size grows with each point dragged to the right or down.
    var gain: CGFloat = 1
    /// Room for the finger or the mouse, across the border.
    var thickness: CGFloat = 16
    /// Told when the size begins to change and when that is over.
    var isChanging: (Bool) -> Void = { _ in }
    /// Nil = back to the usual size.
    let change: (CGFloat?) -> Void

    @State private var start: CGFloat?
    @State private var isNear = false

    var body: some View {
        let isSideways = axis == .horizontal, isOn = isNear || start != nil
        Capsule()
            .fill(isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(0.24)))
            .frame(width: isSideways ? 5 : 44, height: isSideways ? 44 : 5)
            .frame(maxWidth: isSideways ? nil : .infinity, maxHeight: isSideways ? .infinity : nil)
            .frame(width: isSideways ? thickness : nil, height: isSideways ? nil : thickness)
            .contentShape(Rectangle())
            .findable("\(name) \(axis)")
            .onHover { isNear = $0 }
            .modifier(ResizePointer(axis: axis))
            // Its place is what changes, so the way is measured in the window. On a page that scrolls it comes before scrolling.
            .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let from = start ?? size
                    if start == nil { start = from; isChanging(true) }
                    let new = range.fitting(from + (isSideways ? drag.translation.width : drag.translation.height) * gain).rounded()
                    if new != size { change(new) }
                }
                .onEnded { _ in start = nil; isChanging(false) })
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                isChanging(true)
                change(nil)
                // Not before everything has its new size.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { isChanging(false) }
            })
            .help("Drag to make \(name) larger or smaller. Double-click for the usual size.")
            .accessibilityElement()
            .accessibilityLabel("Size of \(name)")
            .accessibilityValue("\(Int(size.rounded())) points")
            .accessibilityAdjustableAction { way in
                let step = max(10, (range.upperBound - range.lowerBound) / 10)
                switch way {
                case .increment: change(range.fitting(size + step))
                case .decrement: change(range.fitting(size - step))
                @unknown default: break
                }
            }
    }
}

#if DEBUG
/// Where things are in the window that nothing is written on, for development checks with the mouse.
@MainActor enum Places { static var all: [String: CGRect] = [:] }
#endif

extension View {
    /// Lets development checks find it in the window. Does nothing in the finished app.
    func findable(_ name: String) -> some View {
        #if DEBUG
        background { GeometryReader { g in
            let place = g.frame(in: .named("window"))
            Color.clear.onAppear { Places.all[name] = place }.onChange(of: place) { _, new in Places.all[name] = new }.onDisappear { Places.all[name] = nil }
        } }
        #else
        self
        #endif
    }
}

/// The mouse shows that something can be dragged.
private struct ResizePointer: ViewModifier {
    let axis: Axis

    func body(content: Content) -> some View {
        #if os(macOS)
        if #available(macOS 15, *) {
            content.pointerStyle(axis == .horizontal ? .columnResize : .rowResize)
        } else {
            content.onContinuousHover { phase in
                switch phase {
                case .active: (axis == .horizontal ? NSCursor.resizeLeftRight : .resizeUpDown).set()
                case .ended: NSCursor.arrow.set()
                }
            }
        }
        #else
        content
        #endif
    }
}

// MARK: - A page on which things keep their place

/// Moves something smoothly; at once on development screenshots, where no animation runs.
@MainActor func glide(_ move: () -> Void) {
    #if DEBUG && os(macOS)
    if Snapshots.folder != nil { return move() }
    #endif
    withAnimation { move() }
}

/// A page that scrolls. If many things on it change their size at once, the one that is being dragged can stay where it is.
struct ScrollingPage<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView { content.environment(\.page, PageInSight(scroll: scroll, height: height)) }
                .coordinateSpace(name: PageInSight.space)
                .background { GeometryReader { g in Color.clear.onAppear { height = g.size.height }.onChange(of: g.size.height) { _, new in height = new } } }
        }
    }
}

struct PageInSight {
    static let space = "page in sight"
    let scroll: ScrollViewProxy
    /// How much of the page is seen.
    let height: CGFloat
}

private struct PageInSightKey: EnvironmentKey { static let defaultValue: PageInSight? = nil }

extension EnvironmentValues {
    /// The page something stands on, if it scrolls.
    var page: PageInSight? {
        get { self[PageInSightKey.self] }
        set { self[PageInSightKey.self] = newValue }
    }
}

/// Where something stands on its page. While its size changes, its upper edge can be kept there, although what stands above it
/// changes as well.
@MainActor final class KeptPlace {
    /// The upper edge, from the top of what is seen of the page.
    fileprivate var now: CGFloat = 0
    /// Where it was when the size began to change.
    fileprivate var start: CGFloat?

    /// To be set before anything changes, and until that is over.
    var isKept: Bool {
        get { start != nil }
        set { start = newValue ? now : nil }
    }
}

extension View {
    func keeps(_ place: KeptPlace) -> some View { modifier(KeepsPlace(place: place)) }
}

private struct KeepsPlace: ViewModifier {
    let place: KeptPlace
    @Environment(\.page) private var page
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            GeometryReader { g in
                let top = g.frame(in: .named(PageInSight.space)).minY
                Color.clear.onAppear { place.now = top }.onChange(of: top) { _, new in
                    place.now = new
                    guard let start = place.start, abs(new - start) > 0.5, let page, page.height > 1 else { return }
                    page.scroll.scrollTo(id, anchor: UnitPoint(x: 0, y: start / (page.height - 1)))
                }
            }
            .frame(height: 1).id(id).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// A drawing whose height can be changed with a grip below it.
struct AdjustableHeight<Content: View>: View {
    let part: AdjustablePart
    /// What it is: "the drawing".
    let name: String
    let usual: CGFloat
    /// Width by height of what is drawn, if that is fixed: where the width ends, more height would stay empty.
    let aspect: CGFloat?
    let content: (CGFloat) -> Content
    @Environment(SessionStore.self) private var store: SessionStore?
    @State private var width: CGFloat = 0

    init(_ part: AdjustablePart, _ name: String, usual: CGFloat, aspect: CGFloat? = nil, @ViewBuilder content: @escaping (CGFloat) -> Content) {
        self.part = part
        self.name = name
        self.usual = usual
        self.aspect = aspect
        self.content = content
    }

    var body: some View {
        let most = aspect.flatMap { width > 0 ? max(usual, (width / $0).rounded()) : nil } ?? 900
        let range: ClosedRange<CGFloat> = .sizes((usual * 0.6).rounded(), most), height = range.fitting(store?.layout[part] ?? usual)
        VStack(spacing: 0) {
            content(height)
            if let store { ResizeGrip(axis: .vertical, name: name, size: height, range: range, thickness: 14) { store.layout[part] = $0 }.findable("grip \(part.rawValue)").padding(.bottom, -6) }
        }
        .background { GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, new in width = new } } }
    }
}

// MARK: - Sheets

extension View {
    /// The size of a sheet on the Mac, where its edges can be dragged like those of a window. On a phone or tablet the system decides.
    /// - Parameter name: what the size is remembered by.
    @ViewBuilder func sheetSize(_ name: String, width: ClosedRange<CGFloat>, height: ClosedRange<CGFloat>) -> some View {
        #if os(macOS)
        if SheetSize.isFree { self } else {
            modifier(AdjustableSheet(name: name, least: CGSize(width: width.lowerBound, height: height.lowerBound), usual: CGSize(width: width.upperBound, height: height.upperBound)))
        }
        #else
        self
        #endif
    }

    /// What stands in a sheet doesn't get wider than it can be read well, however large the sheet is made.
    func sheetColumn() -> some View { frame(maxWidth: 880).frame(maxWidth: .infinity) }
}

@MainActor enum SheetSize {
    /// To see on the Mac how a sheet looks on a phone.
    static var isFree = false
}

#if os(macOS)
private struct AdjustableSheet: ViewModifier {
    let name: String
    let least: CGSize
    let usual: CGSize
    @Environment(SessionStore.self) private var store: SessionStore?
    /// As large as it opened. What is chosen from then on is for the next time: the sheet has that size already.
    @State private var opened: CGSize?

    /// As it was left, or as usual, if there is that much room on this screen.
    private var wanted: CGSize {
        let size = store?.layout[sheet: name] ?? usual, room = NSScreen.main?.visibleFrame.size ?? size
        return CGSize(width: max(least.width, min(size.width, room.width - 40)), height: max(least.height, min(size.height, room.height - 130)))
    }

    func body(content: Content) -> some View {
        let size = opened ?? wanted
        content
            .frame(minWidth: least.width, idealWidth: size.width, minHeight: least.height, idealHeight: size.height)
            .background { SheetEdges(least: least, asked: size) { store?.layout[sheet: name] = $0 } }
            .onAppear { opened = size }
            .modifier(IdealSize())
    }
}

/// Newer systems open a sheet as narrow as it can be, if they aren't told otherwise.
private struct IdealSize: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.presentationSizing(.fitted) } else { content }
    }
}

/// Lets the edges of the sheet it stands in be dragged, which SwiftUI doesn't do by itself.
private struct SheetEdges: NSViewRepresentable {
    let least: CGSize
    /// The size it was to open with.
    let asked: CGSize
    /// Called when the mouse lets go, with the size to ask for to get the same again.
    let done: (CGSize) -> Void

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) {
        view.least = least
        view.asked = asked
        view.done = done
    }

    final class Watcher: NSView {
        var least = CGSize.zero
        var asked = CGSize.zero
        var done: (CGSize) -> Void = { _ in }
        /// What the system gave on top of what it was asked for.
        private var extra: CGSize?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            window.styleMask.insert(.resizable)
            NotificationCenter.default.addObserver(self, selector: #selector(began), name: NSWindow.willStartLiveResizeNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(ended), name: NSWindow.didEndLiveResizeNotification, object: window)
        }

        /// Not smaller than what still can be used, and the title and the buttons around it.
        @objc private func began() {
            guard let window, let all = window.contentView?.bounds.size else { return }
            if extra == nil { extra = CGSize(width: max(0, bounds.width - asked.width), height: max(0, bounds.height - asked.height)) }
            window.contentMinSize = CGSize(width: least.width + max(0, all.width - bounds.width), height: least.height + max(0, all.height - bounds.height))
        }
        @objc private func ended() { done(CGSize(width: bounds.width - (extra?.width ?? 0), height: bounds.height - (extra?.height ?? 0))) }
    }
}
#endif
