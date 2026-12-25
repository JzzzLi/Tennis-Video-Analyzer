#!/bin/bash
# Builds build/TennisAnalyzer.app for the Mac with SwiftPM (works without Xcode).
#   scripts/build_mac_app.sh            # release build
#   CONFIG=debug scripts/build_mac_app.sh
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${CONFIG:-release}

swift build -c "$CONFIG" --product TennisAnalyzer
BIN=$(swift build -c "$CONFIG" --show-bin-path)

APP=build/TennisAnalyzer.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/TennisAnalyzer" "$APP/Contents/MacOS/TennisAnalyzer"

if [ ! -f build/AppIcon.icns ]; then
  swift scripts/make_icon.swift build >/dev/null
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# The videos of somebody to learn from, with their finished analysis (see Reference/README.md).
if [ -d Reference ]; then cp -R Reference "$APP/Contents/Resources/Reference"; fi

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>TennisAnalyzer</string>
    <key>CFBundleIdentifier</key><string>local.tennisanalyzer.app</string>
    <key>CFBundleName</key><string>Tennis Analyzer</string>
    <key>CFBundleDisplayName</key><string>Tennis Analyzer</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.3</string>
    <key>CFBundleVersion</key><string>4</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.sports</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>Video</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array><string>public.movie</string></array>
        </dict>
    </array>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null

codesign --force --sign - "$APP" 2>/dev/null
echo "Built $APP"
