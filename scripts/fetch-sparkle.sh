#!/bin/bash
# Downloads the pinned Sparkle release (the updater framework Arc ships) into
# vendor/sparkle: Sparkle.framework for the app, bin/ (generate_keys,
# sign_update) for releases. Safe to re-run; skips what is already there.
# CRA_SPARKLE_DIR, CRA_SPARKLE_URL and CRA_SPARKLE_SHA256 point it elsewhere (scripts/test-fetch-sparkle.sh).
set -euo pipefail
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
cd "$(dirname "$0")/.."

SPARKLE_VERSION="2.10.0"
SPARKLE_SHA256="${CRA_SPARKLE_SHA256:-c2bf58aa8387266ac179357b1415d6f2635f044da8be41042af32425dae6da0c}"
SPARKLE_URL="${CRA_SPARKLE_URL:-https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_VERSION}/Sparkle-${SPARKLE_VERSION}.tar.xz}"
DEST="${CRA_SPARKLE_DIR:-vendor/sparkle}"
LOCK_TIMEOUT="${CRA_SPARKLE_LOCK_TIMEOUT:-120}"

ready() { [ "$(cat "$DEST/VERSION" 2>/dev/null)" = "$SPARKLE_VERSION" ]; }

# One download at a time: scripts/test.sh runs suites in parallel and several of them fetch Sparkle, and each
# fetch replaces the whole folder. lockf holds a kernel lock (flock), which ends with the processes holding it,
# so a killed download never leaves a lock behind that later builds wait on.
if ! ready && [ -z "${CRA_SPARKLE_LOCKED:-}" ]; then
  mkdir -p "$(dirname "$DEST")"
  LOCK="$(dirname "$DEST")/.sparkle.lock"
  status=0
  CRA_SPARKLE_LOCKED=1 lockf -k -s -t "$LOCK_TIMEOUT" "$LOCK" "$SELF" "$@" || status=$?
  # 75 is EX_TEMPFAIL: the lock was still held when the timeout ran out.
  [ "$status" = 75 ] && echo "Timed out after ${LOCK_TIMEOUT}s waiting for another Sparkle download ($LOCK)" >&2
  exit "$status"
fi

if ! ready; then
  echo "Downloading Sparkle ${SPARKLE_VERSION}..."
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  curl -fL --progress-bar -o "$TMP/Sparkle.tar.xz" "$SPARKLE_URL"
  echo "${SPARKLE_SHA256}  $TMP/Sparkle.tar.xz" | shasum -a 256 -c - >/dev/null
  mkdir "$TMP/x"
  tar -xJf "$TMP/Sparkle.tar.xz" -C "$TMP/x"
  rm -rf "$DEST"
  mkdir -p "$DEST"
  mv "$TMP/x/Sparkle.framework" "$TMP/x/bin" "$TMP/x/LICENSE" "$DEST/"
  echo "$SPARKLE_VERSION" > "$DEST/VERSION"
fi
echo "Sparkle ready: $DEST"
