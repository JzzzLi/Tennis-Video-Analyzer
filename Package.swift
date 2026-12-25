// swift-tools-version: 6.0
//
// TennisAnalyzer — a local, on-device tennis video analyzer for macOS and iOS.
//
//  • TennisKit          – the analysis engine (pose tracking, stroke detection, metrics,
//                         quality scoring, ball tracking, court calibration). Platform-agnostic.
//  • tennis-cli         – command-line front end for the Mac (analyze, demo, export overlay).
//  • TennisAnalyzer     – the SwiftUI app. Built for the Mac by SwiftPM (scripts/build_mac_app.sh)
//                         and for iPhone/iPad/Mac by the Xcode project in Xcode/.
//
import PackageDescription

let swift5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "TennisAnalyzer",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "TennisKit", targets: ["TennisKit"]),
        .executable(name: "tennis-cli", targets: ["TennisCLI"]),
        .executable(name: "TennisAnalyzer", targets: ["TennisAnalyzerApp"]),
    ],
    targets: [
        .target(name: "TennisKit", swiftSettings: swift5),
        .executableTarget(name: "TennisCLI", dependencies: ["TennisKit"], swiftSettings: swift5),
        .executableTarget(name: "TennisAnalyzerApp", dependencies: ["TennisKit"], swiftSettings: swift5),
        .testTarget(name: "TennisKitTests", dependencies: ["TennisKit"], swiftSettings: swift5),
    ]
)
