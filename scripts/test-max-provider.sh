#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
test_dir="$(mktemp -d /tmp/cra-max-provider.XXXXXX)"
trap 'rm -rf "$test_dir"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library Sources/Cra/Services/MaxProvider.swift \
    Tests/MaxProviderTests.swift -o "$test_dir/max-provider-tests"
cat > "$test_dir/fixture" <<'FIXTURE'
#!/bin/bash
set -eu
case "$1" in
    exec) provider=Codex; [[ "$*" == *"--sandbox read-only"* ]] ;;
    -p) provider="Claude Code"; [[ "$*" == *"--tools  --disable-slash-commands"* ]] ;;
    *) exit 1 ;;
esac
[[ "$*" != *"Synthetic title"* ]]
request="$(cat)"
[[ "$request" == *"Group titles"*"JSON Schema"*'"tabs"'*"Synthetic title"* ]]
printf '{"title":"%s","tabs":[1]}' "$provider"
FIXTURE
chmod +x "$test_dir/fixture"
"$test_dir/max-provider-tests" "$test_dir/fixture"
