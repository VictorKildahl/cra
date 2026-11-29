#!/bin/bash
# Archives the iPhone app (Release, signed for team 673A7J2J54) and uploads it to App Store
# Connect, where it shows up in TestFlight after Apple's processing (10–30 minutes).
#
#   scripts/ios-testflight.sh            # archive and upload
#   scripts/ios-testflight.sh --no-upload  # archive and export an .ipa into build/ios-export only
#
# Signing and the upload use either the Apple ID signed in to Xcode (Settings ▸ Accounts) or,
# when these are set, an App Store Connect API key (Users and Access ▸ Integrations ▸ Keys,
# role App Manager or Admin):
#   ASC_KEY_PATH=~/.appstoreconnect/private_keys/AuthKey_XXXX.p8 ASC_KEY_ID=XXXX ASC_ISSUER_ID=…
# The app record (bundle id dk.kildahl.cra) has to exist in App Store Connect first.
# The build number is the commit count, so every upload from a newer commit is accepted.
set -euo pipefail
cd "$(dirname "$0")/.."

TEAM="673A7J2J54"
ARCHIVE="build/ios-archive/Cra.xcarchive"
EXPORT="build/ios-export"
BUILD_NUMBER="$(git rev-list --count HEAD)"
destination="upload"
[ "${1:-}" = "--no-upload" ] && destination="export"

auth=(-allowProvisioningUpdates)
if [ -n "${ASC_KEY_PATH:-}" ]; then
  auth+=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "${ASC_KEY_ID:?}" -authenticationKeyIssuerID "${ASC_ISSUER_ID:?}")
fi

rm -rf "$ARCHIVE" "$EXPORT"
echo "archiving build ${BUILD_NUMBER}…"
xcodebuild -project iOS/Cra.xcodeproj -scheme Cra -configuration Release \
  -destination "generic/platform=iOS" -archivePath "$ARCHIVE" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" "${auth[@]}" archive 2>&1 |
  grep -E "error|ARCHIVE (SUCCEEDED|FAILED)" || true
[ -d "$ARCHIVE" ] || { echo "archive failed" >&2; exit 1; }
# An SDK older than the newest iPhones' puts the app in compatibility mode on them (0.1.2 on the Duo).
scripts/ios-sdk-check.sh "$ARCHIVE/Products/Applications/Cra.app"
# No call to a symbol a beta of the newest iOS can lack: Xcode 27.2 back-deploys Date <= / >= through weak symbols.
weak_check=("$ARCHIVE/Products/Applications/Cra.app/Cra")
for extension in "$ARCHIVE"/Products/Applications/Cra.app/PlugIns/*.appex; do
  [ -d "$extension" ] && weak_check+=("$extension/$(plutil -extract CFBundleExecutable raw "$extension/Info.plist")")
done
scripts/check-weak-imports.sh "${weak_check[@]}"

options="$(mktemp -t cra-export).plist"
log="$(mktemp -t cra-export-log)"
trap 'rm -f "$options" "$log"' EXIT
cat > "$options" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$destination</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
  <key>testFlightInternalTestingOnly</key><false/>
</dict>
</plist>
PLIST

echo "exporting (${destination})…"
status=0
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT" \
  -exportOptionsPlist "$options" "${auth[@]}" > "$log" 2>&1 || status=$?
grep -E "error|Upload|EXPORT (SUCCEEDED|FAILED)|Progress" "$log" || true
# A refused upload ("Failed to Use Accounts", a closed version train) is no upload: stop here rather
# than report one and wait half an hour for a build Apple never got (29 Nov 2026).
if [ "$status" -ne 0 ] || ! grep -q "EXPORT SUCCEEDED" "$log"; then
  echo "export failed (${destination}): build $BUILD_NUMBER was not uploaded" >&2
  exit 1
fi
if [ "$destination" = "upload" ]; then
  echo "uploaded build $BUILD_NUMBER; waiting for App Store Connect to process it…"
  # An upload that went through can still be rejected in processing (ITMS errors by email):
  # wait for the verdict, which needs the API key.
  if [ -n "${ASC_KEY_PATH:-}" ]; then
    swift scripts/ios-build-status.swift "${CRA_ASC_APP_ID:-6834101298}" "$BUILD_NUMBER"
  else
    echo "(no API key given: check the build's state in App Store Connect before calling it done)"
  fi
else
  ls "$EXPORT"/*.ipa
fi
