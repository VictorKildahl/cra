#!/bin/bash
# scripts/check-hardened-runtime.sh <Cra.app>: no executable in a signed build claims a hardened-runtime exception
# Chrome's own doesn't (#1793). Until 1.0.0 the app and every helper carried CEF's cefclient set: JIT, unsigned
# executable memory, library validation off and DYLD environment variables, so DYLD_INSERT_LIBRARIES could load any
# library into Cra. Chrome (chrome/installer/mac/signing/parts.py) allows:
#   - the Renderer and GPU helpers (and their Aperitif twins): com.apple.security.cs.allow-jit, which they need
#   - the plain helper (and Aperitif, and CEF's Plugin): com.apple.security.cs.disable-library-validation, for the
#     Widevine CDM, signed by Google, as Arc and Dia sign theirs
#   - everything else, the app first: none
# scripts/build.sh runs it on every build signed with an identity, so a release stops if an exception comes back.
set -euo pipefail
APP="${1:?usage: check-hardened-runtime.sh <Cra.app>}"
APP="$(cd "$(dirname "$APP")" && pwd)/$(basename "$APP")"
cd "$(dirname "$0")/.."
fail=0
checked=0
while IFS= read -r -d '' bin; do
  claimed="$(codesign -d --entitlements - --xml "$bin" 2>/dev/null | plutil -convert json -o - - 2>/dev/null || true)"
  keys="$(python3 -I -c 'import json,sys
d = json.loads(sys.argv[1] or "{}")
print(" ".join(sorted(k for k, v in d.items() if k.startswith("com.apple.security.cs.") and v is True)))' "$claimed")"
  case "$bin" in
    *" Helper (Renderer).app/Contents/MacOS/"* | *" Helper (GPU).app/Contents/MacOS/"* | \
    *" Helper (Aperitif Renderer).app/Contents/MacOS/"* | *" Helper (Aperitif GPU).app/Contents/MacOS/"*)
      allowed="com.apple.security.cs.allow-jit"; needed="com.apple.security.cs.allow-jit" ;;
    *" Helper.app/Contents/MacOS/"* | *" Helper (Aperitif).app/Contents/MacOS/"* | *" Helper (Plugin).app/Contents/MacOS/"*)
      allowed="com.apple.security.cs.disable-library-validation"; needed="" ;;
    *) allowed=""; needed="" ;;
  esac
  for key in $keys; do
    [ "$key" = "$allowed" ] && continue
    echo "Hardened runtime: ${bin#"$APP"/} claims $key, which Chrome's doesn't (resources/*.entitlements, scripts/helper-entitlements.sh)" >&2
    fail=1
  done
  if [ -n "$needed" ] && [[ " $keys " != *" $needed "* ]]; then
    echo "Hardened runtime: ${bin#"$APP"/} lacks $needed, so its pages' JavaScript can't run" >&2
    fail=1
  fi
  checked=$((checked + 1))
done < <(scripts/macho-files.sh "$APP")
[ "$checked" -gt 0 ] || { echo "Hardened runtime: no executables in $APP" >&2; exit 1; }
[ "$fail" = 0 ] || exit 1
echo "Hardened runtime: $checked executables claim only Chrome's exceptions (JIT for Renderer and GPU, library validation off for the plain helper)"
