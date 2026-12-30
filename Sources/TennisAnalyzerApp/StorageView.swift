import SwiftUI
import TennisKit

/// How much space the app's files take, measured on the disk.
struct StorageUsage: Sendable, Equatable {
    struct Item: Sendable, Equatable {
        var video: Int64 = 0
        /// How much of the video is in no other file. A copy on the same disk shares its space with the original until
        /// one of the two is changed or deleted.
        var videoAlone: Int64 = 0
        /// What was measured, and the picture on the session's card.
        var results: Int64 = 0
        var total: Int64 { video + results }
        /// What the disk gets back at once if all of it is deleted.
        var freed: Int64 { videoAlone + results }
    }

    var sessions: [UUID: Item] = [:]
    /// In the app's folder, but not part of a session it can read.
    var strays: Int64 = 0
    /// Left over from imports and exports.
    var temporary: Int64 = 0
    /// The app itself, with the videos that come with it.
    var app: Int64 = 0
    /// Free space on the disk.
    var available: Int64?

    var videos: Int64 { sessions.values.reduce(0) { $0 + $1.video } }
    var results: Int64 { sessions.values.reduce(0) { $0 + $1.results } }
    var total: Int64 { videos + results + strays + temporary }

    init() {}

    init(root: URL, sessions known: [(id: UUID, folder: URL, video: String)], temporary folders: [URL], app: [URL]) {
        for s in known {
            var item = Item()
            for (file, size) in Self.files(in: s.folder) {
                if file.lastPathComponent == s.video || file.lastPathComponent == "play.mov" {
                    item.video += size
                    item.videoAlone += min(size, Self.bytesAlone(file) ?? size)
                } else { item.results += size }
            }
            sessions[s.id] = item
        }
        let names = Set(known.map(\.folder.lastPathComponent))
        for item in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where !names.contains(item.lastPathComponent) {
            strays += Self.size(of: item)
        }
        temporary = folders.reduce(0) { $0 + Self.size(of: $1) }
        self.app = app.reduce(0) { $0 + Self.size(of: $1) }
        available = (try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    private static func files(in folder: URL) -> [(URL, Int64)] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { return [] }
        return all.compactMap { item in
            guard let file = item as? URL, let v = try? file.resourceValues(forKeys: keys), v.isRegularFile == true else { return nil }
            return (file, Int64(v.fileSize ?? 0))
        }
    }

    private static func size(of item: URL) -> Int64 {
        if let v = try? item.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), v.isRegularFile == true { return Int64(v.fileSize ?? 0) }
        return files(in: item).reduce(0) { $0 + $1.1 }
    }

    /// The bytes of a file that would be free if it were deleted; nil where the disk can't tell.
    static func bytesAlone(_ file: URL) -> Int64? {
        var wanted = attrlist()
        wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        wanted.forkattr = attrgroup_t(bitPattern: Int32(ATTR_CMNEXT_PRIVATESIZE))
        var answer = [UInt8](repeating: 0, count: 64)
        guard getattrlist(file.path, &wanted, &answer, answer.count, UInt32(FSOPT_ATTR_CMN_EXTENDED)) == 0 else { return nil }
        // The length of the answer (4 bytes), then the number.
        return answer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self) >= 12 ? $0.loadUnaligned(fromByteOffset: 4, as: Int64.self) : nil }
    }
}

/// What the app keeps, where it keeps it, and how to make room.
struct StorageView: View {
    @Environment(SessionStore.self) private var store
    @State private var usage = StorageUsage()
    @State private var isMeasured = false
    @State private var width: CGFloat = 800
    @State private var order = Order.size
    @State private var marked: Set<UUID>
    @State private var removal: Removal?
    /// Goes up when something changed that the store doesn't know about.
    @State private var round = 0

    enum Order: Hashable { case size, newest, oldest }

    init(marked: Set<UUID> = []) { _marked = State(initialValue: marked) }

    private var isNarrow: Bool { width < 640 }

    /// What the measuring depends on.
    private struct Files: Equatable { var sessions: [UUID]; var ready: Int; var withoutVideo: Set<UUID>; var made: [UUID: Int]; var exports: Int; var round: Int }
    private var files: Files {
        Files(sessions: store.sessions.map(\.id), ready: store.sessions.filter { $0.status == .ready }.count, withoutVideo: store.withoutVideo,
              made: store.reportRevision, exports: store.exportProgress.count + (store.readyExport == nil ? 0 : 1), round: round)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                summary
                if !store.sessions.isEmpty { videos }
                place
                others
                privacy
            }
            .padding(isNarrow ? 16 : 24)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if !chosen.isEmpty { actions } }
        .background(Theme.canvas)
        .background { GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, new in width = new } } }
        .navigationTitle("Storage")
        .removalDialog($removal)
        .task(id: files) {
            let measured = await store.measureStorage()
            guard !Task.isCancelled else { return }
            usage = measured
            isMeasured = true
        }
        #if os(macOS)
        // Something may have been deleted in the Finder meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in round += 1 }
        #endif
    }

    // MARK: How much

    private var summary: some View {
        let used = Format.bytes(usage.total), copies = store.sessions.filter { store.hasVideo($0.id) }.count
        return Card {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(isMeasured ? used.number : "–").font(.figure(44))
                Text(isMeasured ? used.unit : "").font(.title3.weight(.semibold)).foregroundStyle(.secondary)
                Text("for your videos and their results").font(.callout).foregroundStyle(.secondary).padding(.leading, 4)
            }
            .accessibilityElement(children: .combine)
            TileGrid(minimum: isNarrow ? 104 : 150) {
                tile("Videos", usage.videos, Format.count(copies, "video"))
                tile("Results", usage.results, "Scores, strokes, pictures")
                if let free = usage.available { tile("Free on this \(Self.device)", free) }
            }
            if saved > 1_000_000 {
                IconLine("\(Format.size(saved)) of this takes no extra room at the moment: the videos share it with another copy on the same disk, usually the file you imported. That room is only free once both copies are deleted.",
                         symbol: "square.on.square", color: Theme.accent)
            }
        }
    }

    private func tile(_ title: String, _ bytes: Int64, _ note: String? = nil) -> StatTile {
        let size = Format.bytes(bytes)
        return StatTile(title: title, value: isMeasured ? size.number : "–", unit: isMeasured ? size.unit : "", note: note)
    }

    /// Space that is shared with other files.
    private var saved: Int64 { usage.sessions.values.reduce(0) { $0 + $1.video - $1.videoAlone } }

    static var device: String {
        #if os(macOS)
        "Mac"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }

    // MARK: The videos

    private var sorted: [SessionRecord] {
        switch order {
        case .size: return store.sessions.sorted { (usage.sessions[$0.id]?.total ?? 0, $0.date) > (usage.sessions[$1.id]?.total ?? 0, $1.date) }
        case .newest: return store.sessions.sorted { $0.date > $1.date }
        case .oldest: return store.sessions.sorted { $0.date < $1.date }
        }
    }

    private var chosen: [SessionRecord] { store.sessions.filter { marked.contains($0.id) } }

    private var videos: some View {
        let all = sorted, largest = usage.sessions.values.map(\.total).max() ?? 1, isAll = chosen.count == all.count
        return Card("Your videos", subtitle: "\(tapVerb) the ones you want to remove. The menu at the right has more.") {
            HStack(spacing: 10) {
                Button(isAll ? "Choose None" : "Choose All") { marked = isAll ? [] : Set(all.map(\.id)) }.buttonStyle(QuietButtonStyle())
                Spacer(minLength: 0)
                ChoiceBar(choices: [(.size, "Largest"), (.newest, "Newest"), (.oldest, "Oldest")], selection: $order).frame(maxWidth: 270)
            }
            VStack(spacing: 0) {
                ForEach(all) { record in
                    Divider()
                    StorageRow(record: record, item: usage.sessions[record.id], largest: largest, isMarked: marked.contains(record.id), isNarrow: isNarrow, removal: $removal) {
                        if marked.remove(record.id) == nil { marked.insert(record.id) }
                    }
                }
            }
        }
    }

    /// What to do with the chosen ones. Stays in view, however long the list is.
    private var actions: some View {
        let chosen = chosen, items = chosen.compactMap { usage.sessions[$0.id] }, removable = chosen.filter(store.canRemoveVideo)
        let size = items.reduce(0) { $0 + $1.total }, freed = items.reduce(0) { $0 + $1.freed }
        let text = VStack(alignment: .leading, spacing: 0) {
            Text("\(Format.count(chosen.count, "video")) chosen").font(.callout.weight(.semibold))
            Text(Format.size(size) + (isNarrow || size - freed < 1_000_000 ? "" : ", frees \(Format.size(freed)) right away")).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        let buttons = HStack(spacing: 8) {
            Button(isNarrow ? "Remove Video…" : "Remove Video, Keep Results…") { removal = .videos(removable) }
                .disabled(removable.isEmpty)
                .help("Scores, numbers and progress stay")
            Button("Delete…", role: .destructive) { removal = .sessions(chosen) }.foregroundStyle(Theme.poor)
        }
        .buttonStyle(QuietButtonStyle())
        return HStack(spacing: 12) {
            text.fixedSize()
            Spacer(minLength: 0)
            buttons.fixedSize()
            Button { marked = [] } label: { Image(systemName: "xmark").font(.callout.weight(.semibold)).padding(6).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Choose none").accessibilityLabel("Choose none")
        }
        .padding(.horizontal, isNarrow ? 16 : 24).padding(.vertical, 12)
        .frame(maxWidth: 900)
        .frame(maxWidth: .infinity)
        .background(Theme.surface)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: Where

    private var place: some View {
        #if os(macOS)
        Card("Where they are", subtitle: "Importing a video copies it into this folder. Each video has a folder of its own there, with everything that was measured in it. The file you imported stays where it was.") {
            Text((store.sessionsFolder.path as NSString).abbreviatingWithTildeInPath).font(.callout.monospaced()).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading).innerBackground()
            Button { store.showInFinder() } label: { Label("Show in Finder", systemImage: "folder") }.buttonStyle(QuietButtonStyle())
            Text("The Finder hides the Library folder, so the button is the easiest way there. If you delete something in the Finder, the app notices and carries on without it.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        #else
        Card("Where they are") {
            Text("Importing a video copies it into the app’s own storage on this \(Self.device). Other apps can’t see it there. The video in Photos or Files stays where it was, so if you don’t need both, you can delete it there.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        #endif
    }

    // MARK: Everything else

    private var others: some View {
        Card("Other files") {
            line("Temporary files", "Left over from imports and clips. The app clears them by itself after a day.", usage.temporary) {
                if usage.temporary > 0 {
                    Button("Clear") { store.clearTemporaryFiles(); round += 1 }.buttonStyle(QuietButtonStyle()).disabled(!store.canClearTemporaryFiles)
                }
            }
            if usage.strays > 0 {
                Divider()
                line("Not recognized", "In the folder of your videos, but not readable as a session. The app leaves it alone.", usage.strays) {
                    #if os(macOS)
                    Button("Show in Finder") { store.showInFinder() }.buttonStyle(QuietButtonStyle())
                    #endif
                }
            }
            if usage.app > 0 {
                Divider()
                line("The app itself", store.library.isEmpty ? "Goes when you delete the app." : "With the videos of \(store.library.first?.roleModel?.shortName ?? "the professional"). They belong to the app and can’t be removed one by one.", usage.app) { EmptyView() }
            }
        }
    }

    private func line<Action: View>(_ name: String, _ note: String, _ bytes: Int64, @ViewBuilder _ action: () -> Action) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.callout.weight(.semibold))
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            action()
            Text(isMeasured ? Format.size(bytes) : "–").font(.callout.weight(.semibold)).monospacedDigit().fixedSize()
        }
    }

    // MARK: The internet

    private var privacy: some View {
        Card("Nothing leaves this \(Self.device)") {
            Text("Your videos are read and measured here, by this app and by the body detection that is part of \(Self.system). The app has no account and no server, and it works without the internet.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Text("Only you can change that: a clip you share goes where you send it, and the links under the film to learn from open in your browser. If a video you choose is still in iCloud, \(Self.system) downloads it first.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private static var system: String {
        #if os(macOS)
        "macOS"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "iPadOS" : "iOS"
        #endif
    }
}

/// A video with its size.
private struct StorageRow: View {
    let record: SessionRecord
    let item: StorageUsage.Item?
    let largest: Int64
    let isMarked: Bool
    let isNarrow: Bool
    @Binding var removal: Removal?
    let mark: () -> Void
    @Environment(SessionStore.self) private var store

    var body: some View {
        HStack(spacing: isNarrow ? 8 : 12) {
            Button(action: mark) {
                HStack(spacing: isNarrow ? 8 : 12) {
                    Image(systemName: isMarked ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(isMarked ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
                    SessionThumbnail(record: record).frame(width: isNarrow ? 60 : 78, height: isNarrow ? 40 : 50).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.title).font(.callout.weight(.semibold)).lineLimit(1)
                        Text(record.details).font(.caption).foregroundStyle(.secondary).lineLimit(isNarrow ? 2 : 1)
                        if let note { Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !isNarrow { bar.frame(width: 120, height: 6) }
                    Text(item.map { Format.size($0.total) } ?? "–").font(.callout.weight(.semibold)).monospacedDigit().lineLimit(1).fixedSize().frame(minWidth: 62, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isMarked ? .isSelected : [])
            Menu { SessionFileItems(record: record, removal: $removal) } label: {
                Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(.secondary).padding(4).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("More about \(record.title)")
        }
        .padding(.vertical, 9)
    }

    private var bar: some View {
        GeometryReader { g in
            Capsule().fill(Color.primary.opacity(0.08))
            Capsule().fill(Theme.accent).frame(width: max(6, g.size.width * CGFloat(item?.total ?? 0) / CGFloat(max(1, largest))))
        }
        .accessibilityHidden(true)
    }

    private var note: String? {
        if record.status == .analyzing { return "Being analyzed" }
        if !store.hasVideo(record.id) { return "Video removed, results kept" }
        return record.roleModel.map { "To learn from: \($0.name)" }
    }
}

/// What can be done with a session's files, for menus.
struct SessionFileItems: View {
    let record: SessionRecord
    @Binding var removal: Removal?
    /// The session is on the screen already.
    var isOpen = false
    @Environment(SessionStore.self) private var store

    var body: some View {
        if !isOpen { Button("Open") { store.open(record.id) } }
        #if os(macOS)
        Button("Show in Finder") { store.showInFinder(record.id) }
        #endif
        if !store.hasVideo(record.id), !record.isDemo, record.play == nil {
            #if os(macOS)
            ImportButtons(restores: record.id)
            #else
            // The Photos picker can't be opened from a menu. The session's own page has the button.
            if !isOpen { Button("Add the Video Again…") { store.open(record.id, tab: .overview) } }
            #endif
        } else if store.canRemoveVideo(record) {
            Button("Remove Video, Keep Results…") { removal = .videos([record]) }
        }
        Divider()
        Button("Delete…", role: .destructive) { removal = .sessions([record]) }
    }
}

extension SessionRecord {
    /// "Dec 20, 2026 · 24 s · 6 strokes"
    var details: String {
        [isDemo ? "Example" : date.formatted(date: .abbreviated, time: .omitted), duration.map(Format.length), status == .ready ? content : nil].compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: - Deleting

/// Something that is about to be deleted.
enum Removal: Equatable {
    case sessions([SessionRecord])
    /// Only the videos; the results stay.
    case videos([SessionRecord])

    var records: [SessionRecord] {
        switch self { case .sessions(let r), .videos(let r): return r }
    }
}

extension View {
    /// Asks before anything is deleted, and deletes it.
    func removalDialog(_ removal: Binding<Removal?>) -> some View { modifier(RemovalDialog(removal: removal)) }
}

private struct RemovalDialog: ViewModifier {
    @Binding var removal: Removal?
    @Environment(SessionStore.self) private var store

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal) { r in
            Button(button(r), role: .destructive) { perform(r) }
        } message: { r in
            Text(message(r))
        }
    }

    private var title: String {
        guard let removal else { return "" }
        let n = removal.records.count
        switch removal {
        case .sessions: return n == 1 ? "Delete this session?" : "Delete these \(n) sessions?"
        case .videos: return n == 1 ? "Remove this video and keep its results?" : "Remove these \(n) videos and keep their results?"
        }
    }

    private func button(_ r: Removal) -> String {
        let one = r.records.count == 1
        switch r {
        case .sessions: return one ? "Delete “\(r.records[0].title)”" : "Delete All \(r.records.count)"
        case .videos: return one ? "Remove the Video" : "Remove \(r.records.count) Videos"
        }
    }

    private func message(_ r: Removal) -> String {
        let one = r.records.count == 1, only = r.records.filter(isOnlyCopy).count
        // Better one question too many than the only copy gone.
        let warning = (one ? "This may be the only copy" : only == r.records.count ? "These may be the only copies" : "\(only) of them may be the only copy") + " on this \(StorageView.device), so make sure that you still have the original\(one ? "" : "s")."
        switch r {
        case .sessions(let all):
            if all.allSatisfy(\.isDemo) { return "You can open an example again at any time." }
            return (one ? "The app’s copy of the video and its analysis will be deleted. " : "The app’s copies of the videos and their analysis will be deleted. ")
                + (only > 0 ? warning : one ? "Your original video is not touched." : "Your original videos are not touched.")
        case .videos:
            return "Scores, numbers and progress stay. \(one ? "Its" : "Their") strokes are then only drawn, and can’t be compared, shared as clips or read again. "
                + (only > 0 ? warning + " With the original\(one ? "" : "s") you can put the video\(one ? "" : "s") back at any time."
                    : "Your original \(one ? "video is" : "videos are") not touched: with \(one ? "it" : "them") you can put the video\(one ? "" : "s") back at any time.")
        }
    }

    /// The video shares its space with no other file, so the original isn't on this disk, or it is a separate copy.
    private func isOnlyCopy(_ r: SessionRecord) -> Bool {
        guard !r.isDemo, store.hasVideo(r.id) else { return false }
        let file = store.videoURL(for: r)
        guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, let alone = StorageUsage.bytesAlone(file) else { return true }
        return alone > Int64(size) / 2
    }

    private func perform(_ r: Removal) {
        switch r {
        case .sessions(let all): for record in all { store.delete(record.id) }
        case .videos(let all): Task { for record in all { await store.removeVideo(record.id) } }
        }
    }
}

extension Format {
    /// A size in the steps the Finder uses: "53.0" and "MB".
    static func bytes(_ n: Int64) -> (number: String, unit: String) {
        var value = Double(max(0, n)), step = 0
        let units = ["bytes", "KB", "MB", "GB", "TB"]
        while value >= 999.5, step < units.count - 1 { value /= 1000; step += 1 }
        return (String(format: step >= 2 && value < 99.95 ? "%.1f" : "%.0f", value), units[step])
    }

    static func size(_ n: Int64) -> String { let b = bytes(n); return "\(b.number) \(b.unit)" }
}
