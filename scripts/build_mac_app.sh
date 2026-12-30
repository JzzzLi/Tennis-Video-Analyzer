#!/bin/bash
# Builds build/TennisAnalyzer.app for the Mac with SwiftPM (works without Xcode).
#   scripts/build_mac_app.sh                  # rebuild app and versioned release ZIP
#   scripts/build_mac_app.sh --version 1.7    # also advance the shared version and build
#   CONFIG=debug scripts/build_mac_app.sh
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${CONFIG:-release}

fail() { echo "$*" >&2; exit 1; }
VERSIONS=Xcode/Version.xcconfig
VERSION=$(awk '$1 == "MARKETING_VERSION" {print $3}' "$VERSIONS")
BUILD=$(awk '$1 == "CURRENT_PROJECT_VERSION" {print $3}' "$VERSIONS")
version_pattern='^[0-9]+\.[0-9]+(\.[0-9]+)?$'
[[ $VERSION =~ $version_pattern && $BUILD =~ ^[1-9][0-9]*$ ]] || fail "Invalid $VERSIONS"
if (( $# )); then
  [[ $# == 2 && $1 == --version && $2 =~ $version_pattern ]] || fail "Usage: $0 [--version X.Y[.Z]]"
  [[ $CONFIG == release ]] || fail "Changing the version requires a release build."
  if [[ $2 != "$VERSION" ]]; then
    VERSION=$2
    BUILD=$((BUILD + 1))
  fi
fi

swift build -c "$CONFIG" --product TennisAnalyzer
BIN=$(swift build -c "$CONFIG" --show-bin-path)

# Stage both products on the destination volume. Keep the previous release if a check fails.
DONE=build/TennisAnalyzer.app
ARCHIVE="build/TennisAnalyzer-$VERSION.zip"
mkdir -p build
STAGE=$(mktemp -d build/.package.XXXXXX)
APP="$STAGE/TennisAnalyzer.app"
cleanup() {
  if [[ -d "$STAGE/previous.app" && ! -e "$DONE" ]]; then
    mv "$STAGE/previous.app" "$DONE"
  fi
  rm -rf "$STAGE"
}
trap cleanup EXIT
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
EXE="$APP/Contents/MacOS/TennisAnalyzer"
cp "$BIN/TennisAnalyzer" "$EXE"
if [[ $CONFIG == release ]]; then
  # SwiftPM leaves local source paths in debug symbols. Strip the copy before signing it.
  if codesign -d "$EXE" 2>/dev/null; then codesign --remove-signature "$EXE"; fi
  strip -S "$EXE"
  if LC_ALL=C grep -aFq '/Users/' "$EXE"; then fail "Local home paths remain in the executable."; fi
fi

if [ ! -f build/AppIcon.icns ]; then
  swift scripts/make_icon.swift build >/dev/null
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# The videos of somebody to learn from, with their finished analysis (see Reference/README.md).
if [[ -d Reference ]]; then
  # Copy the credited clips and analysis only, excluding local and hidden files.
  for file in Reference/README.md Reference/*/{clip.json,report.json,video.mp4}; do
    [[ -f "$file" ]] || continue
    mkdir -p "$APP/Contents/Resources/$(dirname "$file")"
    cp "$file" "$APP/Contents/Resources/$file"
  done
fi

cat > "$APP/Contents/Info.plist" <<PLIST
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
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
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

codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
if [[ $CONFIG == release ]]; then
  ditto -c -k --norsrc --noextattr --noacl --keepParent "$APP" "$STAGE/release.zip"
  ditto -x -k "$STAGE/release.zip" "$STAGE/check"
  CHECK="$STAGE/check/TennisAnalyzer.app"
  codesign --verify --deep --strict "$CHECK"
  [[ -x "$CHECK/Contents/MacOS/TennisAnalyzer" ]] || fail "Missing executable in ZIP."
  cmp "$EXE" "$CHECK/Contents/MacOS/TennisAnalyzer"
  [[ $(plutil -extract CFBundleShortVersionString raw "$CHECK/Contents/Info.plist") == "$VERSION" ]] || fail "ZIP version mismatch."
  [[ $(plutil -extract CFBundleVersion raw "$CHECK/Contents/Info.plist") == "$BUILD" ]] || fail "ZIP build mismatch."
fi

if [[ -d "$DONE" ]]; then mv "$DONE" "$STAGE/previous.app"; fi
mv "$APP" "$DONE"
if [[ $CONFIG == release ]]; then
  mv -f "$STAGE/release.zip" "$ARCHIVE"
  if (( $# )); then
    printf 'MARKETING_VERSION = %s\nCURRENT_PROJECT_VERSION = %s\n' "$VERSION" "$BUILD" > "$STAGE/Version.xcconfig"
    mv "$STAGE/Version.xcconfig" "$VERSIONS"
  fi
  echo "Packaged $ARCHIVE"
fi
echo "Built $DONE version $VERSION (build $BUILD)"
if pgrep -f "$PWD/$DONE/Contents/MacOS/" >/dev/null; then echo "The app is still running in the version before. Quit it (⌘Q) and open it again."; fi
