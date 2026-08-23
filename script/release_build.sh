#!/usr/bin/env bash
set -euo pipefail

APP_NAME="MacAppGrid"
BUNDLE_ID="com.dudqks0319.MacAppGrid"
MIN_SYSTEM_VERSION="14.0"
VERSION="${VERSION:-0.1.0}"
VERSION="${VERSION#v}"
REQUIRE_SIGNED_RELEASE="${REQUIRE_SIGNED_RELEASE:-0}"
EXPECTED_SOURCE_SHA="${EXPECTED_SOURCE_SHA:-}"

if [[ "$REQUIRE_SIGNED_RELEASE" != "0" && "$REQUIRE_SIGNED_RELEASE" != "1" ]]; then
  echo "REQUIRE_SIGNED_RELEASE must be 0 or 1." >&2
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_SHA="$(bash "$ROOT_DIR/script/check_release_source.sh" "$ROOT_DIR" "$VERSION" "$EXPECTED_SOURCE_SHA")"
BUILD_TIMESTAMP_UTC="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
OUTPUT_DIR="${OUTPUT_DIR:-$ROOT_DIR/release}"
if [[ "$OUTPUT_DIR" != /* ]]; then
  OUTPUT_DIR="$ROOT_DIR/$OUTPUT_DIR"
fi
OUTPUT_NAME="$(basename "$OUTPUT_DIR")"
if [[ "$OUTPUT_NAME" == "." || "$OUTPUT_NAME" == ".." ]]; then
  echo "Unsafe OUTPUT_DIR name: $OUTPUT_NAME" >&2
  exit 1
fi
OUTPUT_PARENT="$(cd "$(dirname "$OUTPUT_DIR")" && pwd -P)"
RELEASE_DIR="$OUTPUT_PARENT/$OUTPUT_NAME"
case "$RELEASE_DIR" in
  "$ROOT_DIR/release"|/private/tmp/*)
    ;;
  *)
    echo "Unsafe OUTPUT_DIR: use $ROOT_DIR/release or a task-specific /tmp directory." >&2
    exit 1
    ;;
esac
mkdir -p "$RELEASE_DIR"
APP_BUNDLE="$RELEASE_DIR/$APP_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"
MANIFEST_PATH="$APP_RESOURCES/BuildProvenance.plist"
DMG_PATH="$RELEASE_DIR/$APP_NAME-$VERSION.dmg"
SHA256_PATH="$DMG_PATH.sha256"
RECEIPT_PATH="$RELEASE_DIR/$APP_NAME-$VERSION.receipt.plist"
DIRTY_POLICY="fail-closed product source; evidence-only exclusions: .omx/**, release-ledger.yaml, RELEASE_STATUS.md"
EVIDENCE_EXCLUSIONS=".omx/**,release-ledger.yaml,RELEASE_STATUS.md"

if [[ "$REQUIRE_SIGNED_RELEASE" == "1" ]]; then
  if [[ -z "${DEVELOPER_ID_APPLICATION:-}" ]]; then
    echo "REQUIRE_SIGNED_RELEASE=1 but DEVELOPER_ID_APPLICATION is not set." >&2
    exit 1
  fi
  if [[ -z "${NOTARYTOOL_PROFILE:-}" ]]; then
    echo "REQUIRE_SIGNED_RELEASE=1 but NOTARYTOOL_PROFILE is not set." >&2
    exit 1
  fi
fi

rm -rf "$APP_BUNDLE"
rm -f "$DMG_PATH" "$SHA256_PATH" "$RECEIPT_PATH"
mkdir -p "$APP_MACOS" "$APP_RESOURCES"

swift build -c release
BUILD_BINARY="$(swift build -c release --show-bin-path)/$APP_NAME"
cp "$BUILD_BINARY" "$APP_BINARY"
chmod +x "$APP_BINARY"

cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDisplayName</key>
  <string>$APP_NAME</string>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$VERSION</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

SIGNED=0
NOTARIZED=0
PACKAGING_MODE="unsigned"
if [[ -n "${DEVELOPER_ID_APPLICATION:-}" ]]; then
  PACKAGING_MODE="developer-id"
fi

PAYLOAD_BINARY_SHA="$(shasum -a 256 "$APP_BINARY" | awk '{print $1}')"
INFO_PLIST_SHA="$(shasum -a 256 "$INFO_PLIST" | awk '{print $1}')"

plutil -create xml1 "$MANIFEST_PATH"
plutil -insert SchemaVersion -integer 1 "$MANIFEST_PATH"
plutil -insert SourceGitSHA -string "$SOURCE_SHA" "$MANIFEST_PATH"
plutil -insert Version -string "$VERSION" "$MANIFEST_PATH"
plutil -insert BundleIdentifier -string "$BUNDLE_ID" "$MANIFEST_PATH"
plutil -insert BuildTimestampUTC -string "$BUILD_TIMESTAMP_UTC" "$MANIFEST_PATH"
plutil -insert SourceDirtyPolicy -string "$DIRTY_POLICY" "$MANIFEST_PATH"
plutil -insert EvidenceOnlyExclusions -string "$EVIDENCE_EXCLUSIONS" "$MANIFEST_PATH"
plutil -insert SourceRelevantDirty -bool false "$MANIFEST_PATH"
plutil -insert PackagingMode -string "$PACKAGING_MODE" "$MANIFEST_PATH"
plutil -insert PayloadBinarySHA256 -string "$PAYLOAD_BINARY_SHA" "$MANIFEST_PATH"
plutil -insert InfoPlistSHA256 -string "$INFO_PLIST_SHA" "$MANIFEST_PATH"

bash "$ROOT_DIR/script/check_release_source.sh" "$ROOT_DIR" "$VERSION" "$SOURCE_SHA" >/dev/null

if [[ -n "${DEVELOPER_ID_APPLICATION:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$APP_BUNDLE"
  codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
  if [[ "${STRICT_APP_ASSESSMENT:-0}" == "1" ]]; then
    spctl --assess --type execute --verbose "$APP_BUNDLE"
  else
    spctl --assess --type execute --verbose "$APP_BUNDLE" || echo "App spctl assessment warning before notarization." >&2
  fi
  SIGNED=1
else
  echo "Unsigned local test build: set DEVELOPER_ID_APPLICATION to sign the app." >&2
fi

hdiutil create -volname "$APP_NAME" -srcfolder "$APP_BUNDLE" -ov -format UDZO "$DMG_PATH"

if [[ -n "${NOTARYTOOL_PROFILE:-}" ]]; then
  if [[ "$SIGNED" != "1" ]]; then
    echo "NOTARYTOOL_PROFILE is set, but the app was not signed. Set DEVELOPER_ID_APPLICATION first." >&2
    exit 1
  fi
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARYTOOL_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
  spctl --assess --type open --context context:primary-signature --verbose "$DMG_PATH"
  NOTARIZED=1
else
  echo "Unsigned/not-notarized local DMG: set NOTARYTOOL_PROFILE to submit with notarytool." >&2
fi

bash "$ROOT_DIR/script/check_release_source.sh" "$ROOT_DIR" "$VERSION" "$SOURCE_SHA" >/dev/null

PACKAGED_BINARY_SHA="$(shasum -a 256 "$APP_BINARY" | awk '{print $1}')"
FINAL_INFO_PLIST_SHA="$(shasum -a 256 "$INFO_PLIST" | awk '{print $1}')"
MANIFEST_SHA="$(shasum -a 256 "$MANIFEST_PATH" | awk '{print $1}')"
DMG_SHA="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"

plutil -create xml1 "$RECEIPT_PATH"
plutil -insert SchemaVersion -integer 1 "$RECEIPT_PATH"
plutil -insert SourceGitSHA -string "$SOURCE_SHA" "$RECEIPT_PATH"
plutil -insert Version -string "$VERSION" "$RECEIPT_PATH"
plutil -insert BundleIdentifier -string "$BUNDLE_ID" "$RECEIPT_PATH"
plutil -insert BuildTimestampUTC -string "$BUILD_TIMESTAMP_UTC" "$RECEIPT_PATH"
plutil -insert SourceDirtyPolicy -string "$DIRTY_POLICY" "$RECEIPT_PATH"
plutil -insert EvidenceOnlyExclusions -string "$EVIDENCE_EXCLUSIONS" "$RECEIPT_PATH"
plutil -insert PackagingMode -string "$PACKAGING_MODE" "$RECEIPT_PATH"
plutil -insert PackagedBinarySHA256 -string "$PACKAGED_BINARY_SHA" "$RECEIPT_PATH"
plutil -insert InfoPlistSHA256 -string "$FINAL_INFO_PLIST_SHA" "$RECEIPT_PATH"
plutil -insert ManifestSHA256 -string "$MANIFEST_SHA" "$RECEIPT_PATH"
plutil -insert DMGSHA256 -string "$DMG_SHA" "$RECEIPT_PATH"

printf '%s  %s\n' "$DMG_SHA" "$(basename "$DMG_PATH")" > "$SHA256_PATH"
hdiutil verify "$DMG_PATH"
bash "$ROOT_DIR/script/verify_release_provenance.sh" "$APP_BUNDLE" "$DMG_PATH" "$SHA256_PATH" "$RECEIPT_PATH" "$ROOT_DIR"

echo "App signed: $SIGNED"
echo "DMG notarized: $NOTARIZED"
echo "Source SHA: $SOURCE_SHA"
echo "$DMG_PATH"
echo "$SHA256_PATH"
echo "$RECEIPT_PATH"
