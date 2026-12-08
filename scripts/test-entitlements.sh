#!/bin/bash
# scripts/check-entitlements.sh on stand-in apps: a release whose app and embedded profile both carry Touch ID
# passkeys, iCloud Keychain passkeys and the iCloud container passes; one without the profile, with an old profile
# (no web-browser.public-key-credential), claiming only the .webauthn keychain group, claiming less than the profile grants, for another bundle id, or with a
# profile about to expire, stops.
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
PB=/usr/libexec/PlistBuddy
fail() { echo "check-entitlements: $*" >&2; exit 1; }

APP_ID=673A7J2J54.dk.kildahl.cra
# profile <file> <expires> [pkc]: a stand-in profile (plain plist) for dk.kildahl.cra.
profile() {
  cat > "$1" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>ExpirationDate</key><date>$2</date>
  <key>Entitlements</key><dict>
    <key>com.apple.application-identifier</key><string>$APP_ID</string>
    <key>keychain-access-groups</key><array><string>673A7J2J54.*</string></array>
    <key>com.apple.developer.ubiquity-container-identifiers</key><array><string>iCloud.dk.kildahl.cra</string></array>
    ${3:+<key>com.apple.developer.web-browser.public-key-credential</key><true/>}
  </dict>
</dict></plist>
EOF
}
# app <dir> <bundle id> <pkc>: a stand-in app, ad-hoc signed with the entitlements build.sh adds.
app() {
  rm -rf "$1" && mkdir -p "$1/Contents/MacOS"
  cp /usr/bin/true "$1/Contents/MacOS/Cra"
  $PB -c "Add :CFBundleIdentifier string $2" -c "Add :CFBundleExecutable string Cra" "$1/Contents/Info.plist" > /dev/null
  E="$T/app.entitlements"
  rm -f "$E"
  $PB -c "Add :com.apple.application-identifier string $APP_ID" \
      -c "Add :keychain-access-groups array" -c "Add :keychain-access-groups:0 string $APP_ID.webauthn" \
      -c "Add :keychain-access-groups:1 string $APP_ID.webauthn-uvk" \
      -c "Add :keychain-access-groups:2 string $APP_ID.unexportable-keys" \
      -c "Add :keychain-access-groups:3 string $APP_ID.secure-payment-confirmation" \
      -c "Add :com.apple.developer.ubiquity-container-identifiers array" \
      -c "Add :com.apple.developer.ubiquity-container-identifiers:0 string iCloud.dk.kildahl.cra" "$E" > /dev/null
  [ -z "$3" ] || $PB -c "Add :com.apple.developer.web-browser.public-key-credential bool true" "$E"
  codesign --force --sign - --entitlements "$E" "$1" 2> /dev/null
}
passes() { scripts/check-entitlements.sh "$1" > /dev/null 2>&1; }

LATER="$(date -u -v+5y +%Y-%m-%dT%H:%M:%SZ)"
SOON="$(date -u -v+10d +%Y-%m-%dT%H:%M:%SZ)"
profile "$T/new.plist" "$LATER" pkc
profile "$T/old.plist" "$LATER"
profile "$T/soon.plist" "$SOON" pkc

app "$T/Cra.app" dk.kildahl.cra pkc
cp "$T/new.plist" "$T/Cra.app/Contents/embedded.provisionprofile"
passes "$T/Cra.app" || { scripts/check-entitlements.sh "$T/Cra.app" || true; fail "a complete release build stopped"; }

app "$T/Cra.app" dk.kildahl.cra pkc
passes "$T/Cra.app" && fail "a build without embedded.provisionprofile passed"

app "$T/Cra.app" dk.kildahl.cra ""
cp "$T/old.plist" "$T/Cra.app/Contents/embedded.provisionprofile"
passes "$T/Cra.app" && fail "a build with a profile that lacks web-browser.public-key-credential passed"

app "$T/Cra.app" dk.kildahl.cra ""
cp "$T/new.plist" "$T/Cra.app/Contents/embedded.provisionprofile"
passes "$T/Cra.app" && fail "a build that doesn't claim web-browser.public-key-credential passed"

app "$T/Cra.app" dk.kildahl.cra.engine pkc
cp "$T/new.plist" "$T/Cra.app/Contents/embedded.provisionprofile"
passes "$T/Cra.app" && fail "a build whose profile is for another bundle id passed"

# 0.1.68's groups: .webauthn alone.
app "$T/Cra.app" dk.kildahl.cra pkc
$PB -c "Delete :keychain-access-groups" -c "Add :keychain-access-groups array" \
    -c "Add :keychain-access-groups:0 string $APP_ID.webauthn" "$T/app.entitlements"
codesign --force --sign - --entitlements "$T/app.entitlements" "$T/Cra.app" 2> /dev/null
cp "$T/new.plist" "$T/Cra.app/Contents/embedded.provisionprofile"
passes "$T/Cra.app" && fail "a build that claims only the .webauthn keychain group passed"

app "$T/Cra.app" dk.kildahl.cra pkc
cp "$T/soon.plist" "$T/Cra.app/Contents/embedded.provisionprofile"
passes "$T/Cra.app" && fail "a build whose profile expires in 10 days passed"

echo "Entitlements: a release claims Touch ID and iCloud Keychain passkeys and sync as its profile grants, or stops"
