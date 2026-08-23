#!/usr/bin/env bash
set -euo pipefail

if [[ "$#" -lt 2 || "$#" -gt 3 ]]; then
  echo "usage: $0 <repo-root> <version> [expected-source-sha]" >&2
  exit 2
fi

ROOT_DIR="$1"
VERSION="$2"
EXPECTED_SOURCE_SHA="${3:-}"

fail() {
  echo "release source preflight failed: $*" >&2
  exit 1
}

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z]+([.-][0-9A-Za-z]+)*)?$ ]]; then
  fail "invalid VERSION '$VERSION'"
fi

git -C "$ROOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 || fail "not a git working tree"

SOURCE_SHA="$(git -C "$ROOT_DIR" rev-parse HEAD)"
if [[ ! "$SOURCE_SHA" =~ ^[0-9a-f]{40}$ ]]; then
  fail "HEAD is not a full lowercase git SHA"
fi

if [[ -n "$EXPECTED_SOURCE_SHA" ]]; then
  if [[ ! "$EXPECTED_SOURCE_SHA" =~ ^[0-9a-f]{40}$ ]]; then
    fail "EXPECTED_SOURCE_SHA must be a full lowercase git SHA"
  fi
  if [[ "$EXPECTED_SOURCE_SHA" != "$SOURCE_SHA" ]]; then
    fail "stale source SHA: expected $EXPECTED_SOURCE_SHA but HEAD is $SOURCE_SHA"
  fi
fi

is_evidence_only_path() {
  case "$1" in
    .omx/*|release-ledger.yaml|RELEASE_STATUS.md)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

SOURCE_DIRTY=0
while IFS= read -r -d '' ENTRY; do
  STATUS="${ENTRY:0:2}"
  PATH_VALUE="${ENTRY:3}"
  PATHS=("$PATH_VALUE")

  if [[ "$STATUS" == *R* || "$STATUS" == *C* ]]; then
    if IFS= read -r -d '' ORIGINAL_PATH; then
      PATHS+=("$ORIGINAL_PATH")
    fi
  fi

  for CHANGED_PATH in "${PATHS[@]}"; do
    if ! is_evidence_only_path "$CHANGED_PATH"; then
      echo "source-relevant dirty path: $CHANGED_PATH" >&2
      SOURCE_DIRTY=1
    fi
  done
done < <(git -C "$ROOT_DIR" status --porcelain=v1 -z --untracked-files=all)

if [[ "$SOURCE_DIRTY" != "0" ]]; then
  fail "product source tree is dirty"
fi

printf '%s\n' "$SOURCE_SHA"
