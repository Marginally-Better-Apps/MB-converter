#!/usr/bin/env bash
# Gala Engine gate: the app must compile for the simulator before a device build.
set -euo pipefail

: "${GALA_BUILD_DIR:?Gala build directory is required}"
DERIVED_DATA="$GALA_BUILD_DIR/TestDerivedData"
xcodebuild -quiet \
  -project Converter.xcodeproj -scheme Converter \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$DERIVED_DATA" -packageCachePath "$GALA_BUILD_DIR/SwiftPM" \
  build
