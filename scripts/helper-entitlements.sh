#!/bin/bash
# scripts/helper-entitlements.sh <helper .app>: the entitlements file a helper is signed with, or nothing for none.
# Chrome's set (chrome/installer/mac/signing/parts.py), not CEF's cefclient set every helper and the app carried until
# 1.0.0 (#1793): JIT for the Renderer and GPU helpers only, library validation off for the plain helper, which loads
# the Google-signed Widevine CDM, and no exceptions for the rest. scripts/check-hardened-runtime.sh holds a signed build
# to it. Used by build.sh, dev.sh and test-update.sh, for Chrome's helpers and CEF's alike.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
case "$(basename "${1:?usage: helper-entitlements.sh <helper .app>}")" in
  *" Helper (Renderer).app" | *" Helper (GPU).app" | *" Helper (Aperitif Renderer).app" | *" Helper (Aperitif GPU).app")
    echo "$ROOT/resources/CraHelperJIT.entitlements" ;;
  *" Helper.app" | *" Helper (Aperitif).app" | *" Helper (Plugin).app")
    echo "$ROOT/resources/CraHelperPlugin.entitlements" ;;
esac
