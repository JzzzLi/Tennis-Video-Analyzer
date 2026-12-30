import SwiftUI
import UniformTypeIdentifiers
import PhotosUI
import TennisKit

struct ContentView: View {
    @Environment(SessionStore.self) private var store
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    var body: some View {
        @Bindable var store = store
        root
            .environment(\.speedUnit, store.profile.unit)
            .fileImporter(isPresented: $store.importRequested, allowedContentTypes: [.movie], allowsMultipleSelection: false) { result in
                let session = store.restores
                store.restores = nil
                switch result {
                case .success(let urls): if let url = urls.first { Task { await store.take(url, for: session) } }
                case .failure(let error): store.alertMessage = error.localizedDescription
                }
            } onCancellation: {
                store.importsRoleModel = nil
                store.restores = nil
            }
            .overlay {
                if store.showsImportProgress {
                    ProgressView("Getting the video…")
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .background {
                // Tables and data files go straight to the save dialog, wherever in the app the player is by then.
                Color.clear.fileExporter(isPresented: $store.showsExport, item: store.finishedExports.first,
                                         contentTypes: store.finishedExports.first.map { [$0.type] } ?? [],
                                         defaultFilename: store.finishedExports.first?.name) { result in
                    if case .failure(let error) = result { store.exportHandled(error: error) } else { store.exportHandled() }
                } onCancellation: {
                    store.exportHandled()
                }
            }
            .background {
                Color.clear.sheet(item: Binding(get: { store.readyExport }, set: { if $0 == nil { store.closeReadyExport() } })) { file in
                    ReadyExportView(file: file).environment(store)
                }
            }
            .sheet(item: $store.pendingImport) { pending in
                ImportSetupView(pending: pending)
                    .environment(store)
            }
            .alert("Tennis Analyzer", isPresented: Binding(get: { store.alertMessage != nil },
                                                          set: { if !$0 { store.alertMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(store.alertMessage ?? "")
            }
            .onOpenURL { url in
                // "Open With → Tennis Analyzer" in the Finder, or a video shared to the app.
                guard url.isFileURL else { return }
                Task { await store.stageImport(from: url) }
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first(where: { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .movie) ?? false })
                else { return false }
                Task { await store.stageImport(from: url) }
                return true
            }
            #if os(macOS)
            // Something may have been deleted in the Finder meanwhile.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.lookForFiles() }
            #endif
            .task {
                await store.loadLibrary()
                await store.updateOldResults()
                await store.readOldVideosAgain()
            }
    }

    @ViewBuilder private var root: some View {
        #if os(iOS)
        if sizeClass == .compact { PhoneRoot() } else { SplitRoot() }
        #else
        SplitRoot()
        #endif
    }
}

private struct IsBehindKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The page is kept as it is while another one is shown: it must be quiet, and leaves title and toolbar to that one.
    var isBehind: Bool {
        get { self[IsBehindKey.self] }
        set { self[IsBehindKey.self] = newValue }
    }
}

/// Mac and iPad: a list at the side, everything else next to it.
private struct SplitRoot: View {
    @Environment(SessionStore.self) private var store

    var body: some View {
        NavigationSplitView {
            SessionListView()
                #if os(macOS)
                .navigationSplitViewColumnWidth(min: 200, ideal: 260, max: 520)
                #endif
        } detail: {
            PageStack()
        }
    }
}

/// The chosen page. The one the comparison was opened from stays behind it, so that the way back leads to exactly the same place.
struct PageStack: View {
    @Environment(SessionStore.self) private var store

    private struct Page: Hashable { var item: SidebarItem, visit: Int }

    var body: some View {
        let front = Page(item: store.selection ?? .home, visit: store.visit), behind = store.cameFrom.map { Page(item: $0, visit: store.visit) }
        ZStack {
            ForEach([behind, front].compactMap { $0 }, id: \.self) { page in
                let isBehind = page != front
                content(page.item)
                    .environment(\.isBehind, isBehind)
                    .opacity(isBehind ? 0 : 1)
                    // Its keys, too, belong to the page in front.
                    .disabled(isBehind)
                    .allowsHitTesting(!isBehind)
                    .accessibilityHidden(isBehind)
            }
        }
    }

    @ViewBuilder private func content(_ item: SidebarItem) -> some View {
        switch item {
        case .session(let id) where store.record(id) != nil: SessionDetailView(id: id)
        case .progress: ProgressOverviewView()
        case .compare: CompareView()
        case .filming: FilmingGuideView()
        case .learn: LearnView()
        case .storage: StorageView()
        case .settings: ProfileForm().navigationTitle("Settings")
        default: HomeView()
        }
    }
}

#if os(iOS) || DEBUG
/// iPhone: the main parts at the bottom; a session slides in over the start page. On the Mac only for development checks.
struct PhoneRoot: View {
    @Environment(SessionStore.self) private var store

    private enum Part: Hashable { case home, progress, compare, settings }

    private var part: Binding<Part> {
        Binding(get: {
            switch store.selection {
            case .progress?: return .progress
            case .compare?: return .compare
            case .settings?, .storage?: return .settings
            default: return .home
            }
        }, set: {
            switch $0 {
            // What the comparison was opened from is still there.
            case .home: store.selection = store.selection == .compare ? store.cameFrom ?? .home : .home
            case .progress: store.selection = .progress
            case .compare: store.selection = .compare
            case .settings: store.selection = .settings
            }
        })
    }

    /// What lies on top of the start page.
    private var path: Binding<[SidebarItem]> {
        Binding(get: {
            switch store.cameFrom ?? store.selection {
            case .session(let id)?: return [.session(id)]
            case .filming?: return [.filming]
            case .learn?: return [.learn]
            default: return []
            }
        }, set: { store.selection = $0.last ?? .home })
    }

    /// What lies on top of the settings.
    private var settingsPath: Binding<[SidebarItem]> {
        Binding(get: { store.selection == .storage ? [.storage] : [] }, set: { store.selection = $0.last ?? .settings })
    }

    var body: some View {
        TabView(selection: part) {
            NavigationStack(path: path) {
                HomeView()
                    .phonePage()
                    .navigationDestination(for: SidebarItem.self) { item in
                        switch item {
                        case .session(let id): SessionDetailView(id: id).id(id).phonePage(hidesTabs: true)
                        case .filming: FilmingGuideView()
                        case .learn: LearnView()
                        default: EmptyView()
                        }
                    }
            }
            .tabItem { Label("Home", systemImage: "house") }
            .tag(Part.home)
            NavigationStack { ProgressOverviewView() }
                .tabItem { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }
                .tag(Part.progress)
            NavigationStack { CompareView() }
                .tabItem { Label("Compare", systemImage: "rectangle.split.2x1") }
                .tag(Part.compare)
            NavigationStack(path: settingsPath) {
                ProfileForm()
                    .navigationTitle("Settings")
                    .navigationDestination(for: SidebarItem.self) { _ in StorageView() }
            }
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(Part.settings)
        }
    }
}

private extension View {
    /// The title small in the bar at the top; without the tabs at the bottom where a page has controls of its own there.
    func phonePage(hidesTabs: Bool = false) -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline).toolbar(hidesTabs ? .hidden : .automatic, for: .tabBar)
        #else
        self
        #endif
    }
}
#endif

/// Buttons to bring a video in (file picker everywhere, Photos on iPhone and iPad).
struct ImportButtons: View {
    @Environment(SessionStore.self) private var store
    /// Nil = as usual in menus.
    var style: AccentButtonStyle?
    /// The session whose removed video is put back; nil = a new video.
    var restores: UUID?
    #if os(iOS)
    @State private var photoItem: PhotosPickerItem?
    #endif

    var body: some View {
        #if os(iOS)
        PhotosPicker(selection: $photoItem, matching: .videos, preferredItemEncoding: .current) {
            Label("From Photos", systemImage: "photo.on.rectangle")
        }
        .modifier(MainButton(style: style))
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            Task {
                await store.importing {
                    do {
                        if let movie = try await item.loadTransferable(type: PickedMovie.self) {
                            await store.take(movie.url, for: restores)
                            try? FileManager.default.removeItem(at: movie.url)
                        }
                    } catch {
                        store.alertMessage = "Couldn't load the video from Photos: \(error.localizedDescription)"
                    }
                }
            }
        }
        #endif
        Button {
            store.restores = restores
            store.importRequested = true
        } label: {
            Label(platformFilesLabel, systemImage: "folder")
        }
        .modifier(MainButton(style: style))
    }

    private var platformFilesLabel: String {
        #if os(iOS)
        return "From Files"
        #else
        return restores == nil ? "Import Video…" : "Add the Video Again…"
        #endif
    }
}

private struct MainButton: ViewModifier {
    var style: AccentButtonStyle?
    func body(content: Content) -> some View {
        if let style { content.labelStyle(.titleOnly).buttonStyle(style) } else { content }
    }
}

/// A video handed over by the Photos picker (copied to a temporary file we own).
struct PickedMovie: Transferable {
    let url: URL
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PickedMovies", isDirectory: true)
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = folder.appendingPathComponent("\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}
