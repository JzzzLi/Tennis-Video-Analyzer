import Foundation
import TennisKit

// tennis-cli — analyze tennis videos from the Mac terminal.

let usage = """
USAGE
  tennis-cli analyze <video> [options]     Analyze a video and print a report
  tennis-cli demo [--serves] [--view V] [--out DIR]
                                           Draw and analyze a demo: a rally, or serve practice (no video needed)
  tennis-cli reference [DIR] [NAME …]      Work out the results of the videos that come with the app
                                           (folders with a clip.json in DIR, default: Reference)
  tennis-cli help

ANALYZE OPTIONS
  --view auto|back|side-back|side|side-front|front   Camera position (default: auto)
  --hand auto|right|left                             Hitting hand (default: auto)
  --content serves|rally                             What the video shows: only serves, or no serves (default: work it out)
  --height CM                                        Your height, e.g. 178 or 5'10 (for speeds; default 175 cm)
  --lens MM                                          Lens as 35 mm focal length: 13 (0.5×), 24–26 (1×), 77 (3×)
                                                     (default: read from the file, else a phone's main camera)
  --slowmo N                                         Video was exported N× slowed down (default 1)
  --max-fps N                                        Analyze at most N frames per second (default 120)
  --no-ball                                          Do not look for the ball
  --json FILE                                        Save the full report as JSON
  --csv FILE                                         Save per-stroke metrics as CSV
  --overlay FILE.mov                                 Save a copy of the video with the analysis drawn on it
  --clips DIR                                        Save every stroke as a slow-motion clip, close up

EXAMPLES
  tennis-cli analyze ~/Movies/forehands.mov --view back --hand right --height 182 --overlay out.mov
  tennis-cli analyze ~/Movies/serves.mov --content serves --height 182 --clips ~/Desktop/serves
  tennis-cli demo --serves --view side --out /tmp/tennis-demo
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(1)
}

func parseView(_ s: String) -> CameraView {
    switch s.lowercased() {
    case "auto": return .auto
    case "back", "behind", "rear": return .back
    case "side-back", "sideback", "back-side", "diagonal": return .sideBack
    case "side": return .side
    case "side-front", "sidefront": return .sideFront
    case "front": return .front
    default: fail("Unknown view '\(s)'. Use auto, back, side-back, side, side-front or front.")
    }
}

struct Options {
    var positional: [String] = []
    var flags: [String: String] = [:]
    var switches: Set<String> = []
}

func parse(_ args: ArraySlice<String>) -> Options {
    var o = Options()
    var it = args.makeIterator()
    let valued: Set<String> = ["--view", "--hand", "--content", "--height", "--lens", "--slowmo", "--max-fps", "--json", "--csv", "--overlay", "--clips", "--out"]
    while let a = it.next() {
        if valued.contains(a) {
            guard let v = it.next() else { fail("Missing value for \(a)") }
            o.flags[a] = v
        } else if a.hasPrefix("--") {
            o.switches.insert(a)
        } else {
            o.positional.append(a)
        }
    }
    return o
}

final class ProgressPrinter: @unchecked Sendable {
    private var lastLine = ""
    private let lock = NSLock()
    func update(_ p: AnalysisProgress) {
        lock.lock(); defer { lock.unlock() }
        let pct = Int((p.fraction * 100).rounded())
        let line = "\r\(p.stage) … \(pct)%   "
        guard line != lastLine else { return }
        lastLine = line
        FileHandle.standardError.write(line.data(using: .utf8)!)
    }
    func finish() { FileHandle.standardError.write("\n".data(using: .utf8)!) }
}

func save(_ report: AnalysisReport, options o: Options, videoURL: URL) async throws {
    if let path = o.flags["--json"] {
        try ReportFormatter.jsonData(report).write(to: URL(fileURLWithPath: path))
        print("Saved JSON report to \(path)")
    }
    if let path = o.flags["--csv"] {
        try ReportFormatter.csv(report).write(to: URL(fileURLWithPath: path), atomically: true, encoding: .utf8)
        print("Saved CSV to \(path)")
    }
    if let path = o.flags["--overlay"] {
        let printer = ProgressPrinter()
        try await OverlayVideoExporter.export(videoURL: videoURL, report: report, to: URL(fileURLWithPath: path)) { f in
            printer.update(AnalysisProgress(stage: "Writing overlay video", fraction: f))
        }
        printer.finish()
        print("Saved overlay video to \(path)")
    }
    if let path = o.flags["--clips"] {
        let dir = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for s in report.strokes {
            let file = dir.appendingPathComponent(String(format: "%02d-%@.mov", s.id, s.type.rawValue))
            try await OverlayVideoExporter.export(videoURL: videoURL, report: report, to: file, options: .clip(of: s, in: report))
        }
        print("Saved \(report.strokes.count) clips to \(dir.path)")
    }
}

let args = CommandLine.arguments
guard args.count >= 2 else { print(usage); exit(0) }

switch args[1] {
case "analyze", "analyse":
    let o = parse(args.dropFirst(2))
    guard let path = o.positional.first else { fail("Please give a video file.\n\n" + usage) }
    let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    guard FileManager.default.fileExists(atPath: url.path) else { fail("File not found: \(url.path)") }
    var settings = AnalysisSettings()
    if let v = o.flags["--view"] { settings.cameraView = parseView(v) }
    if let h = o.flags["--hand"] {
        guard let hand = Handedness(rawValue: h.lowercased()) else { fail("--hand must be auto, right or left") }
        settings.handedness = hand
    }
    if let c = o.flags["--content"] {
        guard let content = VideoContent(rawValue: c.lowercased()) else { fail("--content must be serves or rally") }
        settings.content = content
    }
    if let h = o.flags["--height"] {
        guard let cm = BodyHeight.centimeters(from: h) else { fail("--height must look like 178, 1.78 or 5'10") }
        settings.playerHeightCm = cm
    }
    if let l = o.flags["--lens"] {
        guard let mm = Double(l), let angle = LensAngle.fieldOfView(focalLength35mm: mm) else { fail("--lens must be a focal length in mm, e.g. 26") }
        settings.lensFieldOfViewDegrees = angle
    } else if let angle = (try? await VideoFrameReader.info(for: url))?.fieldOfViewDegrees {
        settings.lensFieldOfViewDegrees = angle
    }
    if let s = o.flags["--slowmo"] {
        guard let f = Double(s), f >= 1 else { fail("--slowmo must be ≥ 1") }
        settings.slowMotionFactor = f
    }
    if let m = o.flags["--max-fps"] { settings.maxAnalysisFPS = Double(m) ?? 120 }
    if o.switches.contains("--no-ball") { settings.trackBall = false }

    let printer = ProgressPrinter()
    do {
        let start = Date()
        let (_, report) = try await AnalysisPipeline.run(url: url, settings: settings) { printer.update($0) }
        printer.finish()
        print(ReportFormatter.text(report))
        print(String(format: "(analyzed in %.1f s)", Date().timeIntervalSince(start)))
        try await save(report, options: o, videoURL: url)
    } catch {
        printer.finish()
        fail("Error: \(error.localizedDescription)")
    }

case "demo":
    let o = parse(args.dropFirst(2))
    let view = parseView(o.flags["--view"] ?? "back")
    let outDir = URL(fileURLWithPath: ((o.flags["--out"] ?? FileManager.default.temporaryDirectory.appendingPathComponent("tennis-demo").path) as NSString).expandingTildeInPath)
    try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    let kind: DemoSession.Kind = o.switches.contains("--serves") ? .serves : .rally
    let videoURL = outDir.appendingPathComponent("demo-\(kind.rawValue)-\(view.rawValue).mov")
    let printer = ProgressPrinter()
    do {
        let (_, report) = try await DemoSession.generate(kind, view: view, to: videoURL) { printer.update($0) }
        printer.finish()
        print(ReportFormatter.text(report))
        print("Demo video: \(videoURL.path)")
        var opts = o
        let name = videoURL.deletingPathExtension().path
        if opts.flags["--json"] == nil { opts.flags["--json"] = name + ".json" }
        if opts.flags["--overlay"] == nil { opts.flags["--overlay"] = name + "-overlay.mov" }
        try await save(report, options: opts, videoURL: videoURL)
    } catch {
        printer.finish()
        fail("Error: \(error.localizedDescription)")
    }

case "reference":
    // Works out the results of the videos that come with the app.
    let o = parse(args.dropFirst(2))
    let root = URL(fileURLWithPath: ((o.positional.first ?? "Reference") as NSString).expandingTildeInPath, isDirectory: true)
    let all = ReferenceClip.all(in: root).filter { found in o.positional.count < 2 || o.positional.dropFirst().contains(found.folder.lastPathComponent) }
    guard !all.isEmpty else { fail("No folder with a \(ReferenceClip.fileName) in \(root.path)") }
    for (folder, clip) in all {
        let printer = ProgressPrinter()
        do {
            let video = folder.appendingPathComponent(clip.video)
            var settings = clip.settings
            if let angle = (try? await VideoFrameReader.info(for: video))?.fieldOfViewDegrees { settings.lensFieldOfViewDegrees = angle }
            let (_, report) = try await AnalysisPipeline.run(url: video, settings: settings) { printer.update($0) }
            printer.finish()
            try ReportFormatter.jsonData(report, pretty: false).write(to: folder.appendingPathComponent(ReferenceClip.reportName))
            print("\(folder.lastPathComponent): \(clip.title)")
            print(ReportFormatter.text(report))
            if let known = clip.strokes, known.count != report.strokes.count { fail("Found \(report.strokes.count) of the \(known.count) strokes named in \(ReferenceClip.fileName).") }
        } catch {
            printer.finish()
            fail("Error: \(error.localizedDescription)")
        }
    }

case "help", "--help", "-h":
    print(usage)

default:
    fail("Unknown command '\(args[1])'.\n\n" + usage)
}
