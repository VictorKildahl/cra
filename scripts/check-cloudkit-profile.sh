#!/bin/bash
# scripts/check-cloudkit-profile.sh <profile.plist>: a Developer ID profile (decoded, or a plain plist) grants what Sync
# with iCloud through CloudKit needs (#1670, docs/sync-cloudkit.md): CloudKit among its iCloud services ("*" or CloudKit
# listed) and aps-environment (CloudKit's silent pushes). scripts/build.sh claims each only when the profile grants it,
# silently: a release with CloudKit sync on (CRA_SYNC_CLOUDKIT=1, the condition CloudKitSyncTransport.isEnabled reads)
# stops here instead of shipping an app that quietly stays on the Documents container (build.sh before signing,
# scripts/check-entitlements.sh on the embedded profile after).
set -euo pipefail
PROFILE="${1:?usage: check-cloudkit-profile.sh <profile.plist>}"
PB=/usr/libexec/PlistBuddy
fail() { echo "CloudKit sync: $*" >&2; exit 1; }

services="$($PB -c "Print :Entitlements:com.apple.developer.icloud-services" "$PROFILE" 2>/dev/null || true)"
[ "$services" = "*" ] || grep -qx '[[:space:]]*CloudKit' <<<"$services" ||
  fail "the provisioning profile doesn't grant CloudKit (icloud-services): tick Include CloudKit support for the App ID and regenerate it (docs/sync-cloudkit.md, Apple portal)"
$PB -c "Print :Entitlements:com.apple.developer.aps-environment" "$PROFILE" >/dev/null 2>&1 ||
  fail "the provisioning profile has no aps-environment: add Push Notifications to the App ID and regenerate it (docs/sync-cloudkit.md, Apple portal)"
