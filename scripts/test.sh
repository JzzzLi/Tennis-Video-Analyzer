#!/bin/bash
# Runs the test suite. Extra arguments go to `swift test` (e.g. --filter courtCalibrated).
# Tests are built optimised (the image-processing tests are ~50x slower otherwise) and in their own
# folder, so they never clash with an app build running at the same time.
set -euo pipefail
cd "$(dirname "$0")/.."
FLAGS=(-c release --scratch-path .build/tests -Xswiftc -enable-testing)
# Without Xcode, the Testing framework ships with the Command Line Tools but is not on the default search path.
CLT=/Library/Developer/CommandLineTools
if [[ "$(xcode-select -p)" == "$CLT"* ]]; then
  FW="$CLT/Library/Developer/Frameworks"; LIB="$CLT/Library/Developer/usr/lib"
  FLAGS+=(-Xswiftc -F -Xswiftc "$FW" -Xlinker -F -Xlinker "$FW" -Xlinker -rpath -Xlinker "$FW" -Xlinker -rpath -Xlinker "$LIB")
fi
exec swift test "${FLAGS[@]}" "$@"
