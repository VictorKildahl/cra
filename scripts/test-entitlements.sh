#!/bin/bash
# scripts/check-entitlements.sh on stand-in apps: a release whose app and embedded profile both carry Touch ID
# passkeys, iCloud Keychain passkeys, the iCloud container, and CloudKit and push (Sync through CloudKit, #1670) passes;
# one without the profile, with an old profile (no web-browser.public-key-credential), claiming only the .webauthn keychain
# group, claiming less than the profile grants, for another bundle id, with a profile about to expire, or without
# CloudKit or push in the profile or the app, stops.
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
PB=/usr/libexec/PlistBuddy
fail() { echo "check-entitlements: $*" >&2; exit 1; }

APP_ID=673A7J2J54.dk.kildahl.cra
# profile <file> <expires> [pkc] [services] [aps]: a stand-in profile (plain plist) for dk.kildahl.cra; `services`: the
# icloud-services value as plist XML, `aps`: grants aps-environment.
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
    ${4:+<key>com.apple.developer.icloud-services</key>$4}
    ${5:+<key>com.apple.developer.aps-environment</key><string>production</string>}
  </dict>
</dict></plist>
EOF
}
# app <dir> <bundle id> <pkc> [cloudkit]: a stand-in app, ad-hoc signed with the entitlements build.sh adds. `cloudkit`:
# empty claims CloudKit and push as build.sh does for a profile that grants them, `no-aps` CloudKit alone, `none` neither.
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
  if [ "${4:-}" != none ]; then
    $PB -c "Add :com.apple.developer.icloud-container-identifiers array" \
        -c "Add :com.apple.developer.icloud-container-identifiers:0 string iCloud.dk.kildahl.cra" \
        -c "Add :com.apple.developer.icloud-services array" -c "Add :com.apple.developer.icloud-services:0 string CloudDocuments" \
        -c "Add :com.apple.developer.icloud-services:1 string CloudKit" "$E"
    [ "${4:-}" = no-aps ] || $PB -c "Add :com.apple.developer.aps-environment string production" "$E"
  fi
  codesign --force --sign - --entitlements "$E" "$1" 2> /dev/null
}
passes() { scripts/check-entitlements.sh "$1" > /dev/null 2>&1; }
LATER="$(date -u -v+5y +%Y-%m-%dT%H:%M:%SZ)"
SOON="$(date -u -v+10d +%Y-%m-%dT%H:%M:%SZ)"
ANY='<string>*</string>'
# Today's profile: passkeys, the container, CloudKit ("*", as the Developer ID profile grants it) and push.
profile "$T/new.plist" "$LATER" pkc "$ANY" aps
profile "$T/old.plist" "$LATER" "" "$ANY" aps
profile "$T/soon.plist" "$SOON" pkc "$ANY" aps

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

# CloudKit sync (#1670): every release, since any Mac can turn Settings ▸ Sync ▸ Sync through CloudKit on.
LISTED='<array><string>CloudDocuments</string><string>CloudKit</string></array>'
DOCUMENTS='<array><string>CloudDocuments</string></array>'
profile "$T/ck.plist" "$LATER" pkc "$ANY" aps
profile "$T/ck-listed.plist" "$LATER" pkc "$LISTED" aps
profile "$T/ck-nopush.plist" "$LATER" pkc "$ANY"
profile "$T/ck-documents.plist" "$LATER" pkc "$DOCUMENTS" aps
profile "$T/ck-none.plist" "$LATER" pkc
for p in ck ck-listed; do
  scripts/check-cloudkit-profile.sh "$T/$p.plist" || fail "a profile granting CloudKit ($p) and push was refused"
done
scripts/check-cloudkit-profile.sh "$T/ck-none.plist" 2> /dev/null && fail "a profile without CloudKit passed the CloudKit check"
scripts/check-cloudkit-profile.sh "$T/ck-documents.plist" 2> /dev/null && fail "a profile with iCloud Documents alone passed the CloudKit check"
scripts/check-cloudkit-profile.sh "$T/ck-nopush.plist" 2> /dev/null && fail "a profile without aps-environment passed the CloudKit check"
{ scripts/check-cloudkit-profile.sh "$T/ck-nopush.plist" 2>&1 || true; } | grep -q "aps-environment" || fail "the refusal doesn't say what's missing"

# A profile without CloudKit (a release before 16 Dec 2026's profile) stops every release, CRA_SYNC_CLOUDKIT or not.
app "$T/Cra.app" dk.kildahl.cra pkc none
cp "$T/ck-none.plist" "$T/Cra.app/Contents/embedded.provisionprofile"
passes "$T/Cra.app" && fail "a release whose profile grants no CloudKit passed"
CRA_SYNC_CLOUDKIT=0 passes "$T/Cra.app" && fail "a release without CRA_SYNC_CLOUDKIT and a profile without CloudKit passed"

for p in ck ck-listed; do
  app "$T/Cra.app" dk.kildahl.cra pkc
  cp "$T/$p.plist" "$T/Cra.app/Contents/embedded.provisionprofile"
  passes "$T/Cra.app" || { scripts/check-entitlements.sh "$T/Cra.app" || true; fail "a release that claims CloudKit and push as its profile ($p) grants stopped"; }
done
scripts/check-entitlements.sh "$T/Cra.app" | grep -q "CloudKit and push" || fail "the check doesn't say it checked CloudKit"

app "$T/Cra.app" dk.kildahl.cra pkc no-aps
cp "$T/ck.plist" "$T/Cra.app/Contents/embedded.provisionprofile"
passes "$T/Cra.app" && fail "a release that doesn't claim aps-environment passed"

app "$T/Cra.app" dk.kildahl.cra pkc none
cp "$T/ck.plist" "$T/Cra.app/Contents/embedded.provisionprofile"
passes "$T/Cra.app" && fail "a release that doesn't claim CloudKit passed"

app "$T/Cra.app" dk.kildahl.cra pkc
cp "$T/ck-nopush.plist" "$T/Cra.app/Contents/embedded.provisionprofile"
passes "$T/Cra.app" && fail "a release whose profile has no push passed"

echo "Entitlements: a release claims Touch ID and iCloud Keychain passkeys, sync, and CloudKit and push as its profile grants, or stops"
