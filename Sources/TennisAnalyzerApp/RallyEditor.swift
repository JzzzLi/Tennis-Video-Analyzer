import SwiftUI
import AVFoundation
import TennisKit

/// The same review is a session page after import and a sheet when re-cutting a saved session.
struct PlaySetupView: View {
    let record: SessionRecord
    @Environment(SessionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var source: AnalysisReport?
    @State private var review = PlayReview(options: PlayOptions())
    @State private var history: [PlayReview] = []
    @State private var error: String?
    @State private var editor: EditorRequest?
    @State private var discarding = false
    @State private var restoring = false
    private var isImport: Bool { record.status == .review }

    private struct EditorRequest: Identifiable {
        let id = UUID()
        let index: Int?
        let range: ClosedRange<Double>
        var preview = false
    }

    private func load() async {
        guard source == nil else { return }
        do {
            let full = try await store.fullReportForPlay(record)
            guard !Task.isCancelled else { return }
            var saved = record.pendingReview ?? record.play?.review ??
                PlayReview(options: PlayOptions(mode: record.play?.mode ?? .training))
            if saved.timeline?.duration != full.video.duration {
                saved.timeline = RallyTimeline(detected: saved.options.cut(full), duration: full.video.duration)
            }
            source = full
            review = saved
            if isImport { store.saveReview(record.id, saved) }
        } catch { self.error = error.localizedDescription }
    }

    private func change(to next: PlayReview, undo: Bool = false) {
        guard next != review else { return }
        if !undo { history.append(review) }
        review = next
        if isImport { store.saveReview(record.id, next) }
    }

    private func update(_ timeline: RallyTimeline) {
        change(to: PlayReview(options: review.options, timeline: timeline))
    }

    private var options: Binding<PlayOptions> {
        Binding(get: { review.options }, set: { value in
            guard let source else { return }
            var next = review
            if next.options.mode != value.mode || next.options.pacing != value.pacing {
                next.timeline = RallyTimeline(detected: value.cut(source), duration: source.video.duration)
            }
            next.options = value
            change(to: next)
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let error { Text(error) }
                    else if let timeline = review.timeline {
                        Card("Play only") {
                            PlayOptionsView(options: options)
                            Text("Changing mode or timing finds rallies again. Undo restores the previous list.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        rallyList(timeline)
                    } else { ProgressView("Checking the full recording…") }
                }
                .padding(16).sheetColumn()
            }
            if record.play != nil {
                Text("Replacing the cut also replaces its analysis edits. The original recording stays available.")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 8)
                if record.play?.match != nil {
                    Text(review.options.mode == .game
                         ? "Scores carry over for matching rallies. Check new, merged or split rallies again. Restoring the full video removes the scorecard."
                         : "Switching to Training removes the match scorecard.")
                        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 8)
                }
            }
            Divider()
            actions
        }
        .background(Theme.canvas)
        .navigationTitle("Review Rallies")
        .task { await load() }
        .interactiveDismissDisabled(!history.isEmpty)
        .confirmationDialog("Discard rally edits?", isPresented: $discarding, titleVisibility: .visible) {
            Button(isImport ? "Use Full Video" : "Discard Changes", role: .destructive) { leave() }
            Button("Keep Editing", role: .cancel) {}
        }
        .confirmationDialog("Restore the full recording and remove the current cut and its edits?",
                            isPresented: $restoring, titleVisibility: .visible) {
            Button("Restore Full Video", role: .destructive) {
                dismiss()
                store.restoreFullSession(record.id)
            }
        }
        .sheet(item: $editor) { request in
            if let source, let timeline = review.timeline {
                let url = store.folder(for: record.id).appendingPathComponent(record.videoFileName)
                RallyEditor(url: url, info: source.video, timeline: timeline, index: request.index,
                            initial: request.range, preview: request.preview, save: update)
            }
        }
    }

    private func leave() {
        if isImport { store.useFullVideo(record.id) } else { dismiss() }
    }

    private var actions: some View {
        let cut = review.timeline?.cut(smooth: review.options.smooth)
        let full = (cut?.duration ?? 0) >= (source?.video.duration ?? .infinity)
        return HStack {
            Button(isImport ? "Use Full Video" : "Cancel") {
                if history.isEmpty && !isImport { leave() } else { discarding = true }
            }
            Spacer()
            Button(full && record.play != nil ? "Restore Full Video" : record.play == nil ? "Analyze Play" : "Replace Cut") {
                if full { restoring = true; return }
                guard let source else { return }
                if !isImport { dismiss() }
                store.analyzePlay(record.id, source: source, review: review)
            }
            .buttonStyle(AccentButtonStyle())
            .disabled(cut?.parts.isEmpty != false || (full && record.play == nil) || store.isBusy(record.id) || !store.hasVideo(record.id))
        }
        .padding(14).sheetColumn()
    }

    private func rallyList(_ timeline: RallyTimeline) -> some View {
        let cut = timeline.cut(smooth: review.options.smooth)
        return Card {
            HStack {
                Text(Format.count(cut.parts.count, "clip") + " kept").font(.headline)
                Spacer()
                Text("\(Format.length(timeline.duration)) → \(Format.length(cut.duration))")
                    .font(.headline).monospacedDigit()
            }
            HStack {
                Button { if let gap = timeline.firstGap { add(in: gap) } } label: { Label("Add Rally", systemImage: "plus") }
                    .buttonStyle(QuietButtonStyle()).disabled(timeline.firstGap == nil)
                Spacer()
                Button {
                    if let prior = history.popLast() { change(to: prior, undo: true) }
                } label: { Label("Undo", systemImage: "arrow.uturn.backward") }.disabled(history.isEmpty)
                Button("Reset") {
                    if let source {
                        update(RallyTimeline(detected: review.options.cut(source), duration: source.video.duration))
                    }
                }
            }
            if timeline.clips.isEmpty {
                Text(review.options.noPlay + " You can also add a rally manually.")
            } else {
                Text("Times refer to the original video. Merge keeps the gap between clips.")
                    .font(.callout).foregroundStyle(.secondary)
                if cut.duration >= timeline.duration {
                    Text("The whole recording is selected. Trim a clip to make a shorter video.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(timeline.clips.indices, id: \.self) { i in
                    Divider()
                    row(i, in: timeline)
                }
            }
        }
    }

    private func row(_ i: Int, in timeline: RallyTimeline) -> some View {
        let clip = timeline.clips[i], part = clip.range
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    var edited = timeline
                    edited.toggle(i)
                    update(edited)
                } label: {
                    Image(systemName: clip.included ? "checkmark.circle.fill" : "circle")
                        .font(.title2).foregroundStyle(clip.included ? Theme.accent : Color.secondary)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(clip.included ? "Exclude clip \(i+1)" : "Keep clip \(i+1)")
                Text("\(RallyTimeline.timestamp(part.lowerBound)) – \(RallyTimeline.timestamp(part.upperBound))")
                    .monospacedDigit().font(.callout.weight(.medium)).foregroundStyle(clip.included ? .primary : .secondary)
                Spacer(minLength: 0)
                Text(String(format: "%.1f s", part.upperBound - part.lowerBound)).font(.caption).foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { clipActions(i, in: timeline) }.fixedSize()
                VStack(alignment: .leading, spacing: 10) { clipActions(i, in: timeline) }
            }.buttonStyle(.borderless).font(.callout).tint(Theme.accent)
        }
    }

    @ViewBuilder private func clipActions(_ i: Int, in timeline: RallyTimeline) -> some View {
        let clip = timeline.clips[i], part = clip.range, next = i + 1
        HStack(spacing: 14) {
            Button("Preview") { editor = EditorRequest(index: i, range: part, preview: true) }
            Button("Edit") { editor = EditorRequest(index: i, range: part) }
        }
        HStack(spacing: 14) {
            if next < timeline.clips.count {
                Button("Merge with next") {
                    var edited = timeline
                    edited.mergeWithNext(i)
                    update(edited)
                }.disabled(!clip.included || !timeline.clips[next].included)
            }
            let limit = next < timeline.clips.count ? timeline.clips[next].range.lowerBound : timeline.duration
            let gap = limit - part.upperBound
            if gap >= 1 {
                Button("Add in \(Format.length(gap)) gap") { add(in: part.upperBound...limit) }
            }
        }
    }

    private func add(in gap: ClosedRange<Double>) {
        let inset = min(0.5, max(0, (gap.upperBound - gap.lowerBound - 0.25) / 2))
        let start = gap.lowerBound == 0 ? 0 : gap.lowerBound + inset
        let end = min(gap.upperBound - inset, start + 6)
        editor = EditorRequest(index: nil, range: start...end)
    }
}

/// Trim on the original video. A preview stops at the out point. Normal playback and
/// the scrubber always have access to the frames outside the chosen range.
struct RallyEditor: View {
    let url: URL
    let info: VideoInfo
    let timeline: RallyTimeline
    let index: Int?
    let initial: ClosedRange<Double>
    let preview: Bool
    let save: (RallyTimeline) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var playback = PlaybackModel()
    @State private var startText = ""
    @State private var endText = ""
    @State private var loaded = false

    private var start: Double? { time(startText, original: initial.lowerBound) }
    private var end: Double? { time(endText, original: initial.upperBound) }

    // Leave untouched endpoints at their original precision, including the last video frame.
    private func time(_ text: String, original: Double) -> Double? {
        if text == RallyTimeline.timestamp(original) { return original }
        if text == RallyTimeline.timestamp(info.duration) { return info.duration }
        return RallyTimeline.seconds(text)
    }

    private var selection: ClosedRange<Double>? {
        guard let start, let end, start >= 0, end <= info.duration, end - start >= 0.25 else { return nil }
        return start...end
    }

    private var result: RallyTimeline? {
        guard let selection else { return nil }
        return timeline.editing(index, start: selection.lowerBound, end: selection.upperBound)
    }

    private func go(_ seconds: Double) {
        playback.pause()
        playback.parts = nil
        playback.seek(to: seconds)
    }

    private func playSelection() {
        guard let selection else { return }
        go(selection.lowerBound)
        playback.parts = [selection]
        playback.togglePlay()
    }

    var body: some View {
        let edited = result
        let joins = (edited?.clips.count ?? Int.max) < timeline.clips.count + (index == nil ? 1 : 0)
        VStack(spacing: 0) {
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Text(index == nil ? "Add Rally" : "Edit Rally").font(.headline)
                Spacer()
                Button(joins ? "Save & Merge" : index == nil ? "Add" : "Save") {
                    if let edited { save(edited); dismiss() }
                }.buttonStyle(AccentButtonStyle()).disabled(edited == nil || edited == timeline)
            }.padding(.horizontal, 14).padding(.vertical, 10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    player
                    Card {
                        if let selection {
                            TrimHandles(range: selection, duration: info.duration) { beginning, time in
                                go(time)
                                if beginning { startText = RallyTimeline.timestamp(time) }
                                else { endText = RallyTimeline.timestamp(time) }
                            }
                        }
                        boundary("Start", text: $startText, value: start)
                        boundary("End", text: $endText, value: end)
                        Text("Drag the handles, set a boundary at the playhead, or type m:ss or total seconds.")
                            .font(.caption).foregroundStyle(.secondary)
                        if selection == nil {
                            Text("Keep at least 0.25 seconds within 0:00 and \(RallyTimeline.timestamp(info.duration)).")
                                .foregroundStyle(Theme.poor).font(.callout)
                        } else if edited == timeline && index == nil {
                            Text("This range is already included. Choose a time outside the existing rallies.")
                                .foregroundStyle(.secondary).font(.callout)
                        } else if joins {
                            Text("This range overlaps another clip. Saving combines the selected footage and removes overlapping unchecked entries.")
                                .foregroundStyle(Theme.accent).font(.callout)
                        }
                        HStack {
                            Button("Preview Rally", action: playSelection).disabled(selection == nil)
                            Spacer()
                            if let selection {
                                Text(String(format: "%.2f s", selection.upperBound - selection.lowerBound))
                                    .monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }.padding(14).sheetColumn()
            }
            .background(Theme.canvas)
        }
        .sheetSize("rallyEditor", width: 470...640, height: 520...790)
        .onAppear {
            playback.load(AVPlayerItem(url: url), duration: info.duration, frameRate: info.frameRate)
            if !loaded {
                loaded = true
                startText = RallyTimeline.timestamp(initial.lowerBound)
                endText = RallyTimeline.timestamp(initial.upperBound)
                if preview { playSelection() } else { go(initial.lowerBound) }
            }
        }
        .onDisappear { playback.unload() }
    }

    private var player: some View {
        VStack(spacing: 8) {
            PlayerSurface(player: playback.player)
                .allowsHitTesting(false)
                .aspectRatio(16 / 9, contentMode: .fit)
                .background(Theme.stage).clipShape(RoundedRectangle(cornerRadius: 12))
                .onTapGesture { toggle() }
            timelineBar
            Slider(value: Binding(get: { playback.time }, set: { go($0) }), in: 0...info.duration)
                .tint(Theme.accent).accessibilityLabel("Original video")
            HStack(spacing: 12) {
                Button { playback.step(-1) } label: { Image(systemName: "backward.frame.fill") }
                    .accessibilityLabel("Previous frame")
                Button(action: toggle) { Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill") }
                    .accessibilityLabel(playback.isPlaying ? "Pause" : "Play original")
                Button { playback.step(1) } label: { Image(systemName: "forward.frame.fill") }
                    .accessibilityLabel("Next frame")
                Spacer(minLength: 0)
                Text("\(RallyTimeline.timestamp(playback.time)) / \(RallyTimeline.timestamp(info.duration))")
                    .font(.caption).monospacedDigit()
            }.buttonStyle(.borderless).font(.title3)
        }
    }

    private func toggle() {
        playback.parts = nil
        playback.togglePlay()
    }

    private var timelineBar: some View {
        GeometryReader { geo in
            let scale = geo.size.width / info.duration
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.hairline)
                ForEach(timeline.clips.indices, id: \.self) { i in
                    let clip = timeline.clips[i]
                    if clip.included && i != index {
                        band(clip.range, scale: scale, color: Theme.quiet.opacity(0.55))
                    }
                }
                if let selection { band(selection, scale: scale, color: Theme.accent) }
                Rectangle().fill(.primary).frame(width: 2).offset(x: playback.time * scale)
            }.clipShape(Capsule())
        }.frame(height: 8).accessibilityHidden(true)
    }

    private func band(_ part: ClosedRange<Double>, scale: CGFloat, color: Color) -> some View {
        Rectangle().fill(color).frame(width: max(2, (part.upperBound - part.lowerBound) * scale))
            .offset(x: part.lowerBound * scale)
    }

    private func boundary(_ title: String, text: Binding<String>, value: Double?) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.callout.weight(.medium)).frame(width: 42, alignment: .leading)
            TextField("0:00.000", text: text)
                .accessibilityLabel("\(title) time").monospacedDigit().textFieldStyle(.roundedBorder)
                .onSubmit { if let value, value <= info.duration { go(value) } }
            Button("Go") { if let value { go(value) } }.disabled((value ?? .infinity) > info.duration)
                .accessibilityLabel("Go to \(title.lowercased())")
            Button("Set \(title)") {
                playback.pause()
                text.wrappedValue = RallyTimeline.timestamp(min(info.duration, max(0, playback.time)))
            }.buttonStyle(QuietButtonStyle()).frame(width: 86)
        }
    }
}

/// Zoom in around the current rally. Freeze the scale while dragging so the edge
/// follows the pointer, then recenter to allow another extension.
private struct TrimHandles: View {
    let range: ClosedRange<Double>
    let duration: Double
    let adjust: (Bool, Double) -> Void
    @State private var original: ClosedRange<Double>?
    private let grip: CGFloat = 28

    var body: some View {
        GeometryReader { geo in
            let base = original ?? range
            let padding = max(2, min(8, (base.upperBound - base.lowerBound) / 3))
            let from = max(0, base.lowerBound - padding), to = min(duration, base.upperBound + padding)
            let scale = max(1, geo.size.width - grip * 2) / (to - from)
            let left = (range.lowerBound - from) * scale + grip
            let right = (range.upperBound - from) * scale + grip
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.hairline).frame(height: 6)
                Rectangle().fill(Theme.accent.opacity(0.28)).frame(width: right - left, height: 26).offset(x: left)
                handle(true, base, scale, from).offset(x: left - grip)
                handle(false, base, scale, to).offset(x: right)
            }
        }
        .frame(height: 36)
        .accessibilityHidden(true) // The time fields offer the same controls to VoiceOver.
    }

    private func handle(_ start: Bool, _ base: ClosedRange<Double>, _ scale: CGFloat, _ edge: Double) -> some View {
        Image(systemName: start ? "chevron.left" : "chevron.right")
            .font(.body.bold()).foregroundStyle(.white)
            .frame(width: grip, height: 36)
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    if original == nil { original = base }
                    let delta = drag.translation.width / scale
                    // Leave room for rounding to milliseconds in the editable fields.
                    let t = start ? max(edge, min(base.upperBound - 0.251, base.lowerBound + delta))
                                  : min(edge, max(base.lowerBound + 0.251, base.upperBound + delta))
                    adjust(start, t)
                }
                .onEnded { _ in original = nil })
    }
}
