import SwiftUI
import TennisKit

/// The list at the side of the window.
struct SessionListView: View {
    @Environment(SessionStore.self) private var store
    @State private var removal: Removal?

    var body: some View {
        @Bindable var store = store
        List(selection: $store.selection) {
            Label("Home", systemImage: "house").tag(SidebarItem.home)
            Label("Progress", systemImage: "chart.line.uptrend.xyaxis").tag(SidebarItem.progress)
            Label("Compare", systemImage: "rectangle.split.2x1").tag(SidebarItem.compare)
            Label("Learn from \(store.models.first?.roleModel?.shortName ?? "a Pro")", systemImage: "star").tag(SidebarItem.learn)
            Label("How to Film", systemImage: "video.badge.checkmark").tag(SidebarItem.filming)
            Label("Storage", systemImage: "internaldrive").tag(SidebarItem.storage)
            #if os(iOS)
            Label("Settings", systemImage: "gearshape").tag(SidebarItem.settings)
            #endif
            let models = store.sessions.filter { $0.roleModel != nil }
            if !store.own.isEmpty { Section("Sessions") { rows(store.own) } }
            if !models.isEmpty { Section("To learn from") { rows(models) } }
        }
        .navigationTitle("Tennis Analyzer")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    ImportButtons()
                    Menu("Example") { ExampleMenuItems() }
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .help("Import a video or open an example")
            }
        }
        .removalDialog($removal)
    }

    private func rows(_ records: [SessionRecord]) -> some View {
        ForEach(records) { record in
            SessionRow(record: record, progress: store.progress[record.id], isUpdating: store.updating.contains(record.id))
                .tag(SidebarItem.session(record.id))
                .contextMenu { SessionFileItems(record: record, removal: $removal) }
                .swipeActions {
                    Button("Delete", role: .destructive) { removal = .sessions([record]) }
                }
        }
    }
}

struct SessionRow: View {
    var record: SessionRecord
    var progress: AnalysisProgress?
    var isUpdating = false

    var body: some View {
        HStack(spacing: 10) {
            SessionThumbnail(record: record)
                .frame(width: 58, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(record.title).lineLimit(1)
                Text(record.subtitle(progress)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            switch record.status {
            case .ready:
                if isUpdating { ProgressView().controlSize(.small) } else if let s = record.overallScore {
                    Text("\(Int(s.rounded()))").font(.figure(17)).accessibilityLabel("Score \(Int(s.rounded()))")
                }
            case .review: Image(systemName: "scissors").foregroundStyle(Theme.accent)
            case .analyzing: ProgressView().controlSize(.small)
            case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.fair)
            }
        }
        .padding(.vertical, 3)
    }
}
