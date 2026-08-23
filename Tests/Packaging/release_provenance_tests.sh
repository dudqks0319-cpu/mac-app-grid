#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CHECK_SOURCE="$ROOT_DIR/script/check_release_source.sh"
VERIFY_RELEASE="$ROOT_DIR/script/verify_release_provenance.sh"
TEST_ROOT="$(mktemp -d /tmp/macappgrid-provenance-tests.XXXXXX)"
trap 'rm -rf "$TEST_ROOT"' EXIT

fail() {
  echo "release provenance test failed: $*" >&2
  exit 1
}

assert_fails() {
  NAME="$1"
  EXPECTED_TEXT="$2"
  shift 2
  set +e
  OUTPUT="$("$@" 2>&1)"
  STATUS=$?
  set -e
  if [[ "$STATUS" == "0" ]]; then
    fail "$NAME unexpectedly passed"
  fi
  if [[ "$OUTPUT" != *"$EXPECTED_TEXT"* ]]; then
    echo "$OUTPUT" >&2
    fail "$NAME did not report '$EXPECTED_TEXT'"
  fi
}

SOURCE_REPO="$TEST_ROOT/source-repo"
mkdir -p "$SOURCE_REPO"
git -C "$SOURCE_REPO" init -q
printf '// fixture\n' > "$SOURCE_REPO/Package.swift"
git -C "$SOURCE_REPO" add Package.swift
git -C "$SOURCE_REPO" -c user.name='MacAppGrid Tests' -c user.email='tests@invalid.local' commit -qm fixture
SOURCE_SHA="$(git -C "$SOURCE_REPO" rev-parse HEAD)"

assert_fails "invalid signed-release mode" "must be 0 or 1" env REQUIRE_SIGNED_RELEASE=2 bash "$ROOT_DIR/script/release_build.sh"
assert_fails "invalid version" "invalid VERSION" bash "$CHECK_SOURCE" "$SOURCE_REPO" "bad/version"
assert_fails "stale SHA" "stale source SHA" bash "$CHECK_SOURCE" "$SOURCE_REPO" "0.1.0-beta.1" "0000000000000000000000000000000000000000"

mkdir -p "$SOURCE_REPO/.omx/plans"
printf 'evidence\n' > "$SOURCE_REPO/.omx/plans/local.md"
printf 'project: fixture\n' > "$SOURCE_REPO/release-ledger.yaml"
printf '# fixture\n' > "$SOURCE_REPO/RELEASE_STATUS.md"
EVIDENCE_SHA="$(bash "$CHECK_SOURCE" "$SOURCE_REPO" "0.1.0-beta.1" "$SOURCE_SHA")"
[[ "$EVIDENCE_SHA" == "$SOURCE_SHA" ]] || fail "evidence-only dirt changed source identity"

printf '// source change\n' >> "$SOURCE_REPO/Package.swift"
assert_fails "product source dirt" "product source tree is dirty" bash "$CHECK_SOURCE" "$SOURCE_REPO" "0.1.0-beta.1" "$SOURCE_SHA"

make_fixture() {
  FIXTURE="$1"
  APP="$FIXTURE/MacAppGrid.app"
  INFO="$APP/Contents/Info.plist"
  MANIFEST="$APP/Contents/Resources/BuildProvenance.plist"
  BINARY="$APP/Contents/MacOS/MacAppGrid"
  DMG="$FIXTURE/MacAppGrid-0.1.0-beta.1.dmg"
  CHECKSUM="$DMG.sha256"
  RECEIPT="$FIXTURE/MacAppGrid-0.1.0-beta.1.receipt.plist"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  printf 'fixture binary\n' > "$BINARY"
  printf 'fixture dmg\n' > "$DMG"

  plutil -create xml1 "$INFO"
  plutil -insert CFBundleIdentifier -string com.dudqks0319.MacAppGrid "$INFO"
  plutil -insert CFBundleShortVersionString -string 0.1.0-beta.1 "$INFO"
  plutil -insert CFBundleExecutable -string MacAppGrid "$INFO"

  BINARY_SHA="$(shasum -a 256 "$BINARY" | awk '{print $1}')"
  INFO_SHA="$(shasum -a 256 "$INFO" | awk '{print $1}')"
  DMG_SHA="$(shasum -a 256 "$DMG" | awk '{print $1}')"
  POLICY="fail-closed product source; evidence-only exclusions: .omx/**, release-ledger.yaml, RELEASE_STATUS.md"

  plutil -create xml1 "$MANIFEST"
  plutil -insert SchemaVersion -integer 1 "$MANIFEST"
  plutil -insert SourceGitSHA -string 1111111111111111111111111111111111111111 "$MANIFEST"
  plutil -insert Version -string 0.1.0-beta.1 "$MANIFEST"
  plutil -insert BundleIdentifier -string com.dudqks0319.MacAppGrid "$MANIFEST"
  plutil -insert BuildTimestampUTC -string 2026-08-11T00:00:00Z "$MANIFEST"
  plutil -insert SourceDirtyPolicy -string "$POLICY" "$MANIFEST"
  plutil -insert EvidenceOnlyExclusions -string '.omx/**,release-ledger.yaml,RELEASE_STATUS.md' "$MANIFEST"
  plutil -insert SourceRelevantDirty -bool false "$MANIFEST"
  plutil -insert PackagingMode -string unsigned "$MANIFEST"
  plutil -insert PayloadBinarySHA256 -string "$BINARY_SHA" "$MANIFEST"
  plutil -insert InfoPlistSHA256 -string "$INFO_SHA" "$MANIFEST"
  MANIFEST_SHA="$(shasum -a 256 "$MANIFEST" | awk '{print $1}')"

  plutil -create xml1 "$RECEIPT"
  plutil -insert SchemaVersion -integer 1 "$RECEIPT"
  plutil -insert SourceGitSHA -string 1111111111111111111111111111111111111111 "$RECEIPT"
  plutil -insert Version -string 0.1.0-beta.1 "$RECEIPT"
  plutil -insert BundleIdentifier -string com.dudqks0319.MacAppGrid "$RECEIPT"
  plutil -insert BuildTimestampUTC -string 2026-08-11T00:00:00Z "$RECEIPT"
  plutil -insert SourceDirtyPolicy -string "$POLICY" "$RECEIPT"
  plutil -insert EvidenceOnlyExclusions -string '.omx/**,release-ledger.yaml,RELEASE_STATUS.md' "$RECEIPT"
  plutil -insert PackagingMode -string unsigned "$RECEIPT"
  plutil -insert PackagedBinarySHA256 -string "$BINARY_SHA" "$RECEIPT"
  plutil -insert InfoPlistSHA256 -string "$INFO_SHA" "$RECEIPT"
  plutil -insert ManifestSHA256 -string "$MANIFEST_SHA" "$RECEIPT"
  plutil -insert DMGSHA256 -string "$DMG_SHA" "$RECEIPT"
  printf '%s  %s\n' "$DMG_SHA" "$(basename "$DMG")" > "$CHECKSUM"
}

BASE_FIXTURE="$TEST_ROOT/base"
make_fixture "$BASE_FIXTURE"
bash "$VERIFY_RELEASE" "$BASE_FIXTURE/MacAppGrid.app" "$BASE_FIXTURE/MacAppGrid-0.1.0-beta.1.dmg" "$BASE_FIXTURE/MacAppGrid-0.1.0-beta.1.dmg.sha256" "$BASE_FIXTURE/MacAppGrid-0.1.0-beta.1.receipt.plist" >/dev/null

cp -R "$BASE_FIXTURE" "$TEST_ROOT/binary-mismatch"
printf 'tamper\n' >> "$TEST_ROOT/binary-mismatch/MacAppGrid.app/Contents/MacOS/MacAppGrid"
assert_fails "binary mismatch" "packaged binary digest mismatch" bash "$VERIFY_RELEASE" "$TEST_ROOT/binary-mismatch/MacAppGrid.app" "$TEST_ROOT/binary-mismatch/MacAppGrid-0.1.0-beta.1.dmg" "$TEST_ROOT/binary-mismatch/MacAppGrid-0.1.0-beta.1.dmg.sha256" "$TEST_ROOT/binary-mismatch/MacAppGrid-0.1.0-beta.1.receipt.plist"

cp -R "$BASE_FIXTURE" "$TEST_ROOT/plist-mismatch"
plutil -replace CFBundleIdentifier -string com.example.tampered "$TEST_ROOT/plist-mismatch/MacAppGrid.app/Contents/Info.plist"
assert_fails "plist mismatch" "bundle identifier mismatch" bash "$VERIFY_RELEASE" "$TEST_ROOT/plist-mismatch/MacAppGrid.app" "$TEST_ROOT/plist-mismatch/MacAppGrid-0.1.0-beta.1.dmg" "$TEST_ROOT/plist-mismatch/MacAppGrid-0.1.0-beta.1.dmg.sha256" "$TEST_ROOT/plist-mismatch/MacAppGrid-0.1.0-beta.1.receipt.plist"

cp -R "$BASE_FIXTURE" "$TEST_ROOT/manifest-mismatch"
plutil -replace SourceGitSHA -string 2222222222222222222222222222222222222222 "$TEST_ROOT/manifest-mismatch/MacAppGrid.app/Contents/Resources/BuildProvenance.plist"
assert_fails "manifest mismatch" "SourceGitSHA mismatch" bash "$VERIFY_RELEASE" "$TEST_ROOT/manifest-mismatch/MacAppGrid.app" "$TEST_ROOT/manifest-mismatch/MacAppGrid-0.1.0-beta.1.dmg" "$TEST_ROOT/manifest-mismatch/MacAppGrid-0.1.0-beta.1.dmg.sha256" "$TEST_ROOT/manifest-mismatch/MacAppGrid-0.1.0-beta.1.receipt.plist"

cp -R "$BASE_FIXTURE" "$TEST_ROOT/dmg-mismatch"
printf 'tamper\n' >> "$TEST_ROOT/dmg-mismatch/MacAppGrid-0.1.0-beta.1.dmg"
assert_fails "DMG mismatch" "DMG digest mismatch" bash "$VERIFY_RELEASE" "$TEST_ROOT/dmg-mismatch/MacAppGrid.app" "$TEST_ROOT/dmg-mismatch/MacAppGrid-0.1.0-beta.1.dmg" "$TEST_ROOT/dmg-mismatch/MacAppGrid-0.1.0-beta.1.dmg.sha256" "$TEST_ROOT/dmg-mismatch/MacAppGrid-0.1.0-beta.1.receipt.plist"

cp -R "$BASE_FIXTURE" "$TEST_ROOT/checksum-mismatch"
printf '%064d  MacAppGrid-0.1.0-beta.1.dmg\n' 0 > "$TEST_ROOT/checksum-mismatch/MacAppGrid-0.1.0-beta.1.dmg.sha256"
assert_fails "checksum mismatch" "DMG checksum digest mismatch" bash "$VERIFY_RELEASE" "$TEST_ROOT/checksum-mismatch/MacAppGrid.app" "$TEST_ROOT/checksum-mismatch/MacAppGrid-0.1.0-beta.1.dmg" "$TEST_ROOT/checksum-mismatch/MacAppGrid-0.1.0-beta.1.dmg.sha256" "$TEST_ROOT/checksum-mismatch/MacAppGrid-0.1.0-beta.1.receipt.plist"

echo "release provenance tests: PASS"
