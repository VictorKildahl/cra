#!/bin/bash
# scripts/check-entitlements.sh <Cra.app>: a release build claims what its Developer ID provisioning profile
# lets Cra do, or the release stops. Before this, a release built without the profile (a missing
# MACOS_PROVISIONING_PROFILE secret, an old profile) shipped with passkeys and sync quietly off, since
# scripts/build.sh only notes what the profile lacks. Checked in the signed app, as macOS reads it:
#   - Contents/embedded.provisionprofile, for this bundle id, valid for at least 30 more days
#   - the keychain groups Chrome claims: <app id>.webauthn (Touch ID passkeys), .webauthn-uvk, .unexportable-keys,
#     .secure-payment-confirmation
#   - iCloud Keychain passkeys and the iCloud Passwords extension (#188): web-browser.public-key-credential
#     (Apple approved it for dk.kildahl.cra on 8 Dec 2026)
#   - iCloud sync: the ubiquity container; with CloudKit sync on (CRA_SYNC_CLOUDKIT=1, #1670) also CloudKit in
#     icloud-services, the container in icloud-container-identifiers and aps-environment, granted and claimed
#   - every one of those granted by the embedded profile (macOS refuses to launch an app that claims more)
# A profile that isn't CMS-signed (the test's) is read as it is.
set -euo pipefail
APP="${1:?usage: check-entitlements.sh <Cra.app>}"
PB=/usr/libexec/PlistBuddy
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail() { echo "Entitlements: $*" >&2; exit 1; }

PROFILE_FILE="$APP/Contents/embedded.provisionprofile"
[ -f "$PROFILE_FILE" ] || fail "$APP has no embedded.provisionprofile (set CRA_PROVISIONING_PROFILE, docs/release.md Passkeys)"
security cms -D -i "$PROFILE_FILE" -o "$T/profile.plist" 2>/dev/null || cp "$PROFILE_FILE" "$T/profile.plist"
plutil -lint -s "$T/profile.plist" || fail "embedded.provisionprofile can't be read"
codesign -d --entitlements - --xml "$APP" > "$T/claimed.plist" 2>/dev/null || fail "can't read $APP's signature"
[ -s "$T/claimed.plist" ] || fail "$APP is signed without entitlements"

granted() { $PB -c "Print :Entitlements:$1" "$T/profile.plist" 2>/dev/null; }
claimed() { $PB -c "Print :$1" "$T/claimed.plist" 2>/dev/null; }

BUNDLE_ID="$($PB -c "Print :CFBundleIdentifier" "$APP/Contents/Info.plist")"
APP_ID="$(granted com.apple.application-identifier)" || fail "the profile grants no application identifier"
[ "${APP_ID#*.}" = "$BUNDLE_ID" ] || fail "the profile is for $APP_ID, not $BUNDLE_ID"
[ "$(claimed com.apple.application-identifier)" = "$APP_ID" ] || fail "the app doesn't claim application-identifier $APP_ID"

# The profile's end date, as seconds since 1970 (PlistBuddy prints dates in the local zone, plutil -extract raw in UTC).
EXPIRES="$(plutil -extract ExpirationDate raw -o - "$T/profile.plist")"
EXPIRES_S="$(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$EXPIRES" +%s)"
[ "$EXPIRES_S" -gt "$(( $(date +%s) + 30 * 86400 ))" ] || fail "the profile expires $EXPIRES: regenerate it (docs/release.md)"

# Touch ID passkeys.
granted keychain-access-groups > /dev/null || fail "the profile grants no keychain group (Touch ID passkeys)"
KEYCHAIN_GROUPS="$(codesign -d --entitlements - --xml "$APP" 2>/dev/null | plutil -extract keychain-access-groups json -o - - 2>/dev/null || true)"
for group in webauthn webauthn-uvk unexportable-keys secure-payment-confirmation; do
  case "$KEYCHAIN_GROUPS" in *"\"$APP_ID.$group\""*) ;; *) fail "the app doesn't claim keychain group $APP_ID.$group (Chromium's passkey and key stores)" ;; esac
done

# iCloud Keychain passkeys and the iCloud Passwords extension.
[ "$(granted com.apple.developer.web-browser.public-key-credential)" = true ] ||
  fail "the profile doesn't grant web-browser.public-key-credential: regenerate it on developer.apple.com (iCloud Keychain passkeys)"
[ "$(claimed com.apple.developer.web-browser.public-key-credential)" = true ] ||
  fail "the app doesn't claim web-browser.public-key-credential (iCloud Keychain passkeys)"

# iCloud sync.
CONTAINER="$(granted com.apple.developer.ubiquity-container-identifiers:0)" || fail "the profile grants no iCloud container (sync)"
[ "$(claimed com.apple.developer.ubiquity-container-identifiers:0)" = "$CONTAINER" ] || fail "the app doesn't claim iCloud container $CONTAINER (sync)"

# Sync with iCloud through CloudKit (#1670): only while a release turns it on, as the app does (CRA_SYNC_CLOUDKIT=1 and
# CloudSync.signedForCloudKit). Without these the app stays on the Documents container without a word.
CLOUDKIT=""
if [ "${CRA_SYNC_CLOUDKIT:-}" = 1 ]; then
  "$(dirname "$0")/check-cloudkit-profile.sh" "$T/profile.plist" || fail "the embedded profile doesn't grant CloudKit sync"
  CLAIMED_SERVICES="$(claimed com.apple.developer.icloud-services || true)"
  grep -qx '[[:space:]]*CloudKit' <<<"$CLAIMED_SERVICES" || fail "the app doesn't claim CloudKit in icloud-services (CloudKit sync)"
  grep -qx "[[:space:]]*iCloud.dk.kildahl.cra" <<<"$(claimed com.apple.developer.icloud-container-identifiers || true)" ||
    fail "the app doesn't claim iCloud.dk.kildahl.cra in icloud-container-identifiers (CloudKit sync)"
  claimed com.apple.developer.aps-environment > /dev/null || fail "the app doesn't claim aps-environment (CloudKit's pushes)"
  CLOUDKIT=", CloudKit and push"
fi

echo "Entitlements: $APP_ID claims Touch ID and iCloud Keychain passkeys and $CONTAINER$CLOUDKIT, as its profile grants (until $EXPIRES)"
