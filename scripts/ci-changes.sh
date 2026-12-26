#!/bin/bash
# Which macOS CI jobs a change needs (.github/workflows/ci.yml, job "changes"): reads the changed paths, one per line,
# on stdin and prints app=, ios= and arch= true/false lines for $GITHUB_OUTPUT. Tested by Tests/test_ci_workflow.py.
#   app   the Mac app: anything but tests, the iPhone app and text
#   ios   the iPhone app builds from iOS/, CraCore and the blocklist (iOS/Cra.xcodeproj)
#   arch  what can build on one CPU and not the other: the engine, its bridge, the build scripts, the package, and
#         a diff that adds or removes #if arch(x86_64|arm64) anywhere (the workflow passes such a file in $ARCH_CODE)
set -u
changed=$(cat)
has() { [ -n "$changed" ] && grep -qE "$1" <<< "$changed"; }
hasOther() { [ -n "$changed" ] && grep -qvE "$1" <<< "$changed"; }
# CraCore's own tests build into neither app.
hasIos() { [ -n "$changed" ] && grep -vE '^Packages/CraCore/Tests/' <<< "$changed" | grep -qE "$1"; }
yn() { "$@" && echo true || echo false; }
echo "app=$(yn hasOther '^(Tests/|Packages/CraCore/Tests/|iOS/|docs/|.*\.md$)')"
echo "ios=$(yn hasIos '^(iOS/|Packages/CraCore/|resources/blocklist/|scripts/ios-weak-imports\.sh|scripts/check-weak-imports\.sh|scripts/ci-changes\.sh|\.github/workflows/ci\.yml)')"
archAny() { [ -n "${ARCH_CODE:-}" ] || archPath; }
archPath() { has '^(engine/|Sources/CraEngine/|scripts/build\.sh|scripts/fetch-engine\.sh|scripts/fetch-sparkle\.sh|scripts/ci-changes\.sh|Package\.swift|Package\.resolved|\.github/workflows/ci\.yml)'; }
echo "arch=$(yn archAny)"
# On a pull request the build job also runs, without blocking, what a contributor often can't run on their Mac:
#   mcp        the real-app MCP suites (Tests/mcp_*.py), for the MCP server, its pages, input, header rules, peer check
#              and CLI
#   scenarios  the scenarios the change adds or edits, then those Tests/scenario-paths.tsv maps to code it changes,
#              by name, comma-separated, each once; only plain names, since the workflow puts them on a command line
echo "mcp=$(yn has '^(Sources/Cra/Services/(MCP|BrowserHeaders|ChromiumFilterLists\+HeaderBridge)|Packages/CraCore/Sources/CraCore/(MCP|BrowserHeaders)|Sources/CraCLI/|Sources/CraPluginHost/|Tests/mcp_)')"
mapped() {
  local map pattern names
  map="$(dirname "$0")/../Tests/scenario-paths.tsv"
  [ -f "$map" ] || return 0
  while IFS=$'\t' read -r pattern names; do
    case "$pattern" in ''|'#'*) continue ;; esac
    has "$pattern" && tr ',' '\n' <<< "$names"
  done < "$map"
}
echo "scenarios=$({ grep -E '^Tests/Scenarios/[A-Za-z0-9._-]+\.scenario$' <<< "$changed" | sed -E 's#^Tests/Scenarios/##; s#\.scenario$##'
  mapped; } | grep -E '^[A-Za-z0-9._-]+$' | awk '!seen[$0]++' | paste -sd, -)"
