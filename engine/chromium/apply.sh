#!/bin/bash
# apply.sh <chromium src>: puts Cra's engine layer into a Chromium checkout. Idempotent.
#   - copies engine/chromium/cra to <src>/cra (built into Chrome's framework as //cra:core)
#   - Chrome's hooks: chrome/browser/cra_engine_hooks.h, ChromeBrowserMainParts::Create adds Cra's startup
#     part, ChromeBrowserMainPartsMac leaves Cra's NSApp delegate and menu alone, the framework exports CraEngineMain and the bridge's classes (framework.exports and .order), chrome_dll depends on //cra:core
#   - Cra's branding (branding/BRANDING, Cra's icon and product logo; the product strings say Cra: rebrand_strings.py)
#   - Cra's changes to Chrome's own code (patches/series)
#   - a stand-in Widevine signer (Cra plays DRM through WebKit, not Widevine)
# docs/chromium-engine.md says what the layer is for.
set -euo pipefail
SRC="$1"
HERE="$(cd "$(dirname "$0")" && pwd)"
[ -f "$SRC/chrome/app/chrome_main.cc" ] || { echo "not a Chromium src: $SRC" >&2; exit 1; }

rsync -a --delete "$HERE/cra/" "$SRC/cra/"
# The bridge implements the app's header (Sources/CraEngine/include/CraEngine.h).
cp "$HERE/../../Sources/CraEngine/include/CraEngine.h" "$SRC/cra/CraEngine.h"
cp "$HERE/../../Sources/CraEngine/CraContentBlocker.h" "$SRC/cra/CraContentBlocker.h"
cp "$HERE/../../Sources/CraEngine/CraSafeBrowsingUpdate.h" "$SRC/cra/CraSafeBrowsingUpdate.h"
cp "$HERE/hooks/cra_engine_hooks.h" "$SRC/chrome/browser/cra_engine_hooks.h"
cp "$HERE/hooks/cra_permission_hook.h" "$SRC/chrome/browser/cra_permission_hook.h"
cp "$HERE/hooks/cra_extension_install_hook.h" "$SRC/chrome/browser/cra_extension_install_hook.h"
cp "$HERE/hooks/cra_password_prompt_hook.h" "$SRC/chrome/browser/cra_password_prompt_hook.h"
cp "$HERE/hooks/cra_debugging_hook.h" "$SRC/chrome/browser/cra_debugging_hook.h"
# Cra's name, bundle id and icon for Chrome's framework and helpers ("Cra Framework", "Cra Helper (Renderer)", and
# the Alerts helper macOS lists notifications under). Written only when different, so a rerun rebuilds nothing.
cmp -s "$HERE/branding/BRANDING" "$SRC/chrome/app/theme/chromium/BRANDING" ||
  cp "$HERE/branding/BRANDING" "$SRC/chrome/app/theme/chromium/BRANDING"
cmp -s "$HERE/../../resources/AppIcon.icns" "$SRC/chrome/app/theme/chromium/mac/app.icns" ||
  cp "$HERE/../../resources/AppIcon.icns" "$SRC/chrome/app/theme/chromium/mac/app.icns"
# Chromium's product logo (chrome://settings/help, chrome://theme/current-channel-logo: IDR_PRODUCT_LOGO_16/32 and the
# unscaled 16–256) is Cra's icon, rendered from resources/AppIcon.icns (#1768).
(cd "$HERE/branding/theme" && find . -name '*.png') | while read -r png; do
  cmp -s "$HERE/branding/theme/$png" "$SRC/chrome/app/theme/$png" ||
    cp "$HERE/branding/theme/$png" "$SRC/chrome/app/theme/$png"
done
# Google's Widevine signer isn't in public checkouts; an official build of Chrome's framework runs it.
if [ ! -f "$SRC/third_party/widevine/scripts/signature_generator.py" ]; then
  mkdir -p "$SRC/third_party/widevine/scripts"
  cp "$HERE/hooks/widevine_signature_generator.py" "$SRC/third_party/widevine/scripts/signature_generator.py"
fi

# Cra's changes to Chrome's own code (patches/series) and its startup hooks, each file rebuilt from Chrome's own copy
# and written only when it comes out different (apply-patches.py).
python3 -I "$HERE/apply-patches.py" "$SRC"

# Chrome code that CHECKs it found a UI element crashes Cra, whose pages belong to a hidden Browser
# (crash-clear-browsing-data-cancel): a new Chrome that adds one stops here until it gets a patch.
python3 "$HERE/check-element-checks.py" "$SRC" || exit 1
