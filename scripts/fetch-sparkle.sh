#!/bin/bash
# Downloads the pinned Sparkle release (the updater framework Arc ships) into
# vendor/sparkle: Sparkle.framework for the app, bin/ (generate_keys,
# sign_update) for releases. Safe to re-run; skips what is already there.
set -euo pipefail
cd "$(dirname "$0")/.."

SPARKLE_VERSION="2.10.0"
SPARKLE_SHA256="${CRA_SPARKLE_SHA256:-c2bf58aa8387266ac179357b1415d6f2635f044da8be41042af32425dae6da0c}"
SPARKLE_URL="${CRA_SPARKLE_URL:-https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_VERSION}/Sparkle-${SPARKLE_VERSION}.tar.xz}"
DEST="${CRA_SPARKLE_DIR:-vendor/sparkle}"
LOCK_TIMEOUT="${CRA_SPARKLE_LOCK_TIMEOUT:-120}"

if [ "$(cat "$DEST/VERSION" 2>/dev/null)" != "$SPARKLE_VERSION" ]; then
  mkdir -p "$(dirname "$DEST")"
  LOCK="$(dirname "$DEST")/.sparkle.lock"
  TMP=""
  OWN_LOCK=0
  cleanup() {
    [ -n "$TMP" ] && rm -rf "$TMP"
    [ "$OWN_LOCK" = 1 ] && rm -rf "$LOCK"
  }
  trap cleanup EXIT
  deadline=$(( $(date +%s) + LOCK_TIMEOUT ))
  while ! mkdir "$LOCK" 2>/dev/null; do
    if [ -f "$LOCK/pid" ]; then
      owner="$(cat "$LOCK/pid" 2>/dev/null || true)"
      if [ -n "$owner" ] && ! kill -0 "$owner" 2>/dev/null; then
        rm -rf "$LOCK"
        continue
      fi
    fi
    if [ "$(date +%s)" -ge "$deadline" ]; then
      echo "Timed out after ${LOCK_TIMEOUT}s waiting for Sparkle lock ($LOCK)" >&2
      exit 1
    fi
    sleep 0.2
  done
  OWN_LOCK=1
  printf '%s\n' "$$" > "$LOCK/pid"
  if [ "$(cat "$DEST/VERSION" 2>/dev/null)" != "$SPARKLE_VERSION" ]; then
    echo "Downloading Sparkle ${SPARKLE_VERSION}..."
    TMP="$(mktemp -d)"
    curl -fL --progress-bar -o "$TMP/Sparkle.tar.xz" "$SPARKLE_URL"
    echo "${SPARKLE_SHA256}  $TMP/Sparkle.tar.xz" | shasum -a 256 -c - >/dev/null
    mkdir "$TMP/x"
    tar -xJf "$TMP/Sparkle.tar.xz" -C "$TMP/x"
    rm -rf "$DEST"
    mkdir -p "$DEST"
    mv "$TMP/x/Sparkle.framework" "$TMP/x/bin" "$TMP/x/LICENSE" "$DEST/"
    echo "$SPARKLE_VERSION" > "$DEST/VERSION"
  fi
fi
echo "Sparkle ready: $DEST"
