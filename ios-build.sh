#!/usr/bin/env bash
# Gala Engine recipe: builds an unsigned Release IPA; Gala signs and publishes it.
set -euo pipefail

: "${GALA_BUILD_DIR:?Gala Engine sets this}"
: "${GALA_ARTIFACT_DIR:?Gala Engine sets this}"

DERIVED_DATA="$GALA_BUILD_DIR/DerivedData"
xcodebuild -quiet \
  -project Converter.xcodeproj -scheme Converter \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED_DATA" -packageCachePath "$GALA_BUILD_DIR/SwiftPM" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build

APP="$DERIVED_DATA/Build/Products/Release-iphoneos/Converter.app"
test -d "$APP"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/mbconverter-gala.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/Payload" "$GALA_ARTIFACT_DIR"
ditto "$APP" "$STAGE/Payload/Converter.app"
IPA="$GALA_ARTIFACT_DIR/Converter.ipa"
(cd "$STAGE" && zip -qry "$IPA" Payload)
shasum -a 256 "$IPA"
