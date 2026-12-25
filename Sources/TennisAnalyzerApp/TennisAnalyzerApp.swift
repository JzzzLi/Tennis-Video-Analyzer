import SwiftUI
import TennisKit

@main
struct TennisAnalyzerApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate
    #endif
    @State private var store = SessionStore()

    /// Then the snapshots work with a store of their own, and nothing else may touch its files.
    private var isDrawingSnapshots: Bool {
        #if DEBUG && os(macOS)
        Snapshots.folder != nil
        #else
        false
        #endif
    }

    var body: some Scene {
        WindowGroup("Tennis Analyzer") {
            if !isDrawingSnapshots {
                ContentView()
                    .environment(store)
                    .tint(Theme.accent)
            }
        }
        #if os(macOS)
        .defaultSize(width: 1320, height: 860)
        .commands {
            CommandGroup(after: .sidebar) {
                Divider()
                Button("Home") { store.selection = .home }.keyboardShortcut("1")
                Button("Progress") { store.selection = .progress }.keyboardShortcut("2")
                Button("Compare") { store.selection = .compare }.keyboardShortcut("3")
                Button("How to Film") { store.selection = .filming }.keyboardShortcut("4")
                Button("Storage") { store.selection = .storage }.keyboardShortcut("5")
                Divider()
            }
            CommandGroup(replacing: .help) {
                Button("How to Film") { store.selection = .filming }
            }
            CommandGroup(replacing: .newItem) {
                Button("Import Video…") { store.importRequested = true }
                    .keyboardShortcut("o")
                Menu("New Example") { ExampleMenuItems().environment(store) }
            }
        }
        #endif

        #if os(macOS)
        Settings {
            ProfileForm()
                .environment(store)
                .frame(width: 420)
                .padding()
        }
        #endif
    }
}

#if os(macOS)
import AppKit

/// When launched straight from the command line (`swift run`) the process is not an app bundle;
/// make sure it still behaves like a regular, frontmost app with a Dock icon.
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let folder = Snapshots.folder {
            NSApp.setActivationPolicy(.accessory)
            NSApp.windows.forEach { $0.orderOut(nil) }
            Task {
                if let video = Snapshots.flowVideo { await Snapshots.flow(video) } else { await Snapshots.run(into: folder) }
                exit(0)
            }
            return
        }
        #endif
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        #if DEBUG
        if Snapshots.folder != nil { return false }
        #endif
        return true
    }
}
#endif
