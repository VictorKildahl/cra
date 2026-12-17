#!/bin/bash
# A Cra on CEF's data folder opens on the engine (docs/chromium-engine.md, step 4): a site's cookie and a tab's
# back and forward list carry over. CEF_APP is a Cra release on CEF (0.1.43 or older), ENGINE_APP a release build of this checkout:
#   CEF_APP=<Cra on CEF>.app ENGINE_APP=<Cra on the engine>.app scripts/engine-migration.sh
set -uo pipefail
cd "$(dirname "$0")/.."
: "${CEF_APP:?CEF_APP=<a Cra.app on CEF>}" "${ENGINE_APP:=$PWD/build/Cra.app}"
DATA="$(mktemp -d /tmp/cra-migration.XXXXXX)"
trap 'rm -rf "$DATA"' EXIT
CRA_APP="$CEF_APP" CRA_SCENARIO_DATA="$DATA" scripts/scenario.sh Migration/cef-write || exit 1
CRA_APP="$ENGINE_APP" CRA_SCENARIO_DATA="$DATA" scripts/scenario.sh Migration/engine-read || exit 1
echo "Engine migration: passed"
