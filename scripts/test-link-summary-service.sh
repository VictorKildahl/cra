#!/bin/bash
# Production preview lifecycle against controlled fetch/model boundaries, no Chromium/model inference.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/cra-link-summary-service.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT
source scripts/harness-cracore.sh
xcrun swiftc -swift-version 5 -emit-module -emit-object -parse-as-library -module-name CraEngine \
  Tests/LinkSummarySupport/CraEngine.swift -emit-module-path "$TEST_DIR/CraEngine.swiftmodule" -o "$TEST_DIR/CraEngine.o"
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} "${CRACORE[@]}" -I "$TEST_DIR" \
  "$TEST_DIR/CraEngine.o" Sources/Cra/Services/Scheduler.swift Tests/Support/ManualScheduler.swift \
  Sources/Cra/Services/LinkSummaryFetch.swift Sources/Cra/Services/LinkSummaryImageFetch.swift Sources/Cra/Services/LinkSummaryService.swift Sources/Cra/Services/LanguageModelFailure.swift Sources/Cra/UI/LinkSummaryPreview.swift Sources/Cra/UI/ReduceMotion.swift Sources/Cra/UI/LinkSummaryShareImage.swift \
  Tests/LinkSummarySupport/ModelAvailability.swift Tests/LinkSummaryFetchTests.swift Tests/LinkSummaryServiceTests.swift -o "$TEST_DIR/link-summary-service-tests"
"$TEST_DIR/link-summary-service-tests"
[ -z "${CRA_TEST_KEEP:-}" ] || cp "$TEST_DIR/link-summary-service-tests" "$CRA_TEST_KEEP/"
