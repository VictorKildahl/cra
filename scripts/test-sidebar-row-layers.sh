#!/bin/bash
# SidebarRowView lazy shadow/hairline/glowFade layers, CGPath caching, scroll short-circuit, and SidebarJumpPill arrow caching.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-sidebar-row-layers.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
# Compile SidebarColors, SidebarSymbols, TabRowSoundButton, and SidebarRowView directly from SidebarRowViews.swift.
{
  sed -n '1,/^enum SidebarText/ { /^enum SidebarText/d; p; }' Sources/Cra/UI/Sidebar/List/SidebarRowViews.swift
  sed -n '/^struct DropDecor: Equatable {/,/^private final class DropBadgeView:/ { /^private final class DropBadgeView:/d; p; }' Sources/Cra/UI/Sidebar/List/SidebarRowViews.swift
} > "$TEST_DIR/SidebarRowViewSlice.swift"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" \
  Sources/Cra/UI/ReduceMotion.swift \
  Sources/Cra/UI/PointerHover.swift \
  Sources/Cra/UI/Sidebar/IoniconSpaceGlyph.swift \
  Sources/Cra/UI/Sidebar/ArcGlassImage.swift \
  Sources/Cra/UI/Sidebar/List/SidebarJumpPill.swift \
  "$TEST_DIR/SidebarRowViewSlice.swift" \
  Tests/SidebarRowLayersTests.swift \
  -o "$TEST_DIR/sidebar-row-layers-tests"
"$TEST_DIR/sidebar-row-layers-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/sidebar-row-layers-tests" "$CRA_TEST_KEEP/"
