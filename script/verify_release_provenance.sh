#!/usr/bin/env bash
set -euo pipefail

if [[ "$#" -lt 4 || "$#" -gt 5 ]]; then
  echo "usage: $0 <app-bundle> <dmg> <checksum> <receipt-plist> [repo-root]" >&2
  exit 2
fi

APP_BUNDLE="$1"
DMG_PATH="$2"
SHA256_PATH="$3"
RECEIPT_PATH="$4"
REPO_ROOT="${5:-}"
INFO_PLIST="$APP_BUNDLE/Contents/Info.plist"
MANIFEST_PATH="$APP_BUNDLE/Contents/Resources/BuildProvenance.plist"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXPECTED_DIRTY_POLICY="fail-closed product source; evidence-only exclusions: .omx/**, release-ledger.yaml, RELEASE_STATUS.md"
EXPECTED_EVIDENCE_EXCLUSIONS=".omx/**,release-ledger.yaml,RELEASE_STATUS.md"

fail() {
  echo "release provenance verification failed: $*" >&2
  exit 1
}

for REQUIRED_PATH in "$APP_BUNDLE" "$DMG_PATH" "$SHA256_PATH" "$RECEIPT_PATH" "$INFO_PLIST" "$MANIFEST_PATH"; do
  [[ -e "$REQUIRED_PATH" ]] || fail "missing $REQUIRED_PATH"
done

plutil -lint "$INFO_PLIST" >/dev/null || fail "invalid Info.plist"
plutil -lint "$MANIFEST_PATH" >/dev/null || fail "invalid embedded manifest"
plutil -lint "$RECEIPT_PATH" >/dev/null || fail "invalid detached receipt"

plist_value() {
  plutil -extract "$2" raw -o - "$1" 2>/dev/null || fail "missing $2 in $1"
}

MANIFEST_SCHEMA="$(plist_value "$MANIFEST_PATH" SchemaVersion)"
RECEIPT_SCHEMA="$(plist_value "$RECEIPT_PATH" SchemaVersion)"
[[ "$MANIFEST_SCHEMA" == "1" && "$RECEIPT_SCHEMA" == "1" ]] || fail "unsupported schema version"

SOURCE_SHA="$(plist_value "$MANIFEST_PATH" SourceGitSHA)"
VERSION="$(plist_value "$MANIFEST_PATH" Version)"
BUNDLE_ID="$(plist_value "$MANIFEST_PATH" BundleIdentifier)"
BUILD_TIMESTAMP="$(plist_value "$MANIFEST_PATH" BuildTimestampUTC)"
DIRTY_POLICY="$(plist_value "$MANIFEST_PATH" SourceDirtyPolicy)"
EVIDENCE_EXCLUSIONS="$(plist_value "$MANIFEST_PATH" EvidenceOnlyExclusions)"
PACKAGING_MODE="$(plist_value "$MANIFEST_PATH" PackagingMode)"
SOURCE_DIRTY="$(plist_value "$MANIFEST_PATH" SourceRelevantDirty)"

[[ "$SOURCE_SHA" =~ ^[0-9a-f]{40}$ ]] || fail "invalid manifest source SHA"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z]+([.-][0-9A-Za-z]+)*)?$ ]] || fail "invalid manifest version"
[[ "$BUILD_TIMESTAMP" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || fail "invalid build timestamp"
[[ "$SOURCE_DIRTY" == "false" ]] || fail "manifest does not assert a clean source-relevant tree"
[[ "$PACKAGING_MODE" == "unsigned" || "$PACKAGING_MODE" == "developer-id" ]] || fail "invalid packaging mode"
[[ "$DIRTY_POLICY" == "$EXPECTED_DIRTY_POLICY" ]] || fail "unexpected source dirty policy"
[[ "$EVIDENCE_EXCLUSIONS" == "$EXPECTED_EVIDENCE_EXCLUSIONS" ]] || fail "unexpected evidence-only exclusions"

for FIELD in SourceGitSHA Version BundleIdentifier BuildTimestampUTC SourceDirtyPolicy EvidenceOnlyExclusions PackagingMode; do
  MANIFEST_VALUE="$(plist_value "$MANIFEST_PATH" "$FIELD")"
  RECEIPT_VALUE="$(plist_value "$RECEIPT_PATH" "$FIELD")"
  [[ "$MANIFEST_VALUE" == "$RECEIPT_VALUE" ]] || fail "$FIELD mismatch between manifest and receipt"
done

PLIST_BUNDLE_ID="$(plist_value "$INFO_PLIST" CFBundleIdentifier)"
PLIST_VERSION="$(plist_value "$INFO_PLIST" CFBundleShortVersionString)"
EXECUTABLE_NAME="$(plist_value "$INFO_PLIST" CFBundleExecutable)"
APP_BINARY="$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"
[[ -f "$APP_BINARY" ]] || fail "missing packaged binary"
[[ "$PLIST_BUNDLE_ID" == "$BUNDLE_ID" ]] || fail "bundle identifier mismatch"
[[ "$PLIST_VERSION" == "$VERSION" ]] || fail "bundle version mismatch"

ACTUAL_BINARY_SHA="$(shasum -a 256 "$APP_BINARY" | awk '{print $1}')"
ACTUAL_PLIST_SHA="$(shasum -a 256 "$INFO_PLIST" | awk '{print $1}')"
ACTUAL_MANIFEST_SHA="$(shasum -a 256 "$MANIFEST_PATH" | awk '{print $1}')"
ACTUAL_DMG_SHA="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"

[[ "$(plist_value "$RECEIPT_PATH" PackagedBinarySHA256)" == "$ACTUAL_BINARY_SHA" ]] || fail "packaged binary digest mismatch"
[[ "$(plist_value "$MANIFEST_PATH" InfoPlistSHA256)" == "$ACTUAL_PLIST_SHA" ]] || fail "Info.plist digest mismatch in manifest"
[[ "$(plist_value "$RECEIPT_PATH" InfoPlistSHA256)" == "$ACTUAL_PLIST_SHA" ]] || fail "Info.plist digest mismatch in receipt"
[[ "$(plist_value "$RECEIPT_PATH" ManifestSHA256)" == "$ACTUAL_MANIFEST_SHA" ]] || fail "embedded manifest digest mismatch"
[[ "$(plist_value "$RECEIPT_PATH" DMGSHA256)" == "$ACTUAL_DMG_SHA" ]] || fail "DMG digest mismatch in receipt"

if [[ "$PACKAGING_MODE" == "unsigned" ]]; then
  [[ "$(plist_value "$MANIFEST_PATH" PayloadBinarySHA256)" == "$ACTUAL_BINARY_SHA" ]] || fail "unsigned payload binary digest mismatch"
fi

CHECKSUM_LINE_COUNT="$(awk 'NF {count += 1} END {print count + 0}' "$SHA256_PATH")"
[[ "$CHECKSUM_LINE_COUNT" == "1" ]] || fail "checksum file must contain exactly one non-empty record"
CHECKSUM_SHA="$(awk 'NF {print $1; exit}' "$SHA256_PATH")"
CHECKSUM_NAME="$(awk 'NF {print $2; exit}' "$SHA256_PATH")"
CHECKSUM_NAME="${CHECKSUM_NAME#\*}"
[[ "$CHECKSUM_SHA" == "$ACTUAL_DMG_SHA" ]] || fail "DMG checksum digest mismatch"
[[ "$CHECKSUM_NAME" == "$(basename "$DMG_PATH")" ]] || fail "DMG checksum filename mismatch"

if [[ -n "$REPO_ROOT" ]]; then
  VERIFIED_SHA="$(bash "$SCRIPT_DIR/check_release_source.sh" "$REPO_ROOT" "$VERSION" "$SOURCE_SHA")"
  [[ "$VERIFIED_SHA" == "$SOURCE_SHA" ]] || fail "repository SHA mismatch"
fi

echo "Provenance verification passed: $(basename "$DMG_PATH") @ $SOURCE_SHA"
