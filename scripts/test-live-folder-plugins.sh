#!/bin/bash
# Live folder plugins: the real CraPluginHost (JavaScriptCore, sandboxed) and the bundled GitHub,
# GitLab, Jira and Azure DevOps providers, driven through LiveFolderPluginProcess with made-up session responses.
set -euo pipefail
cd "$(dirname "$0")/.."
node Tests/github-checks.test.cjs
node Tests/rss-feed.test.cjs
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-live-folder-plugins.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 Sources/CraPluginHost/main.swift -framework JavaScriptCore -o "$TEST_DIR/CraPluginHost"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
  "${CRACORE[@]}" \
  Tests/LiveFolderPluginProcessTests.swift Tests/LiveFolderProviderTests.swift Tests/QuickActionScriptProcessTests.swift -o "$TEST_DIR/plugin-tests"
"$TEST_DIR/plugin-tests" "$TEST_DIR/CraPluginHost"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/plugin-tests" "$CRA_TEST_KEEP/"
