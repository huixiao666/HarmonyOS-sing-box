#!/usr/bin/env bash
# Standalone UT + host integration regression; no phone, account, signing or network login.
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"
node_bin="${NODE_BIN:-node}"
official_source=""
ref1nd_source=""
reports="${TAILSCALE_TEST_REPORTS:-$repo_root/harmony/Demo/entry/build/tailscale-tests}"
frontend_only=0
usage() {
 cat <<'HELP'
Usage: bash tools/test-tailscale.sh --official-source DIR --ref1nd-source DIR [--reports DIR]
       bash tools/test-tailscale.sh --frontend-only [--reports DIR]

Requires Node >=24, DevEco TypeScript (or ARKTS_TYPESCRIPT), Python 3 and Go matching
both prepared dependency trees (same sources as tools/build-kernels.py).
NODE_BIN selects Node. Generated coverage/logs default to ignored entry/build/.
The full suite fails if either source tree is missing; --frontend-only is explicit.
HELP
}
while [[ $# -gt 0 ]]; do
 case "$1" in
  --official-source) official_source="${2:?Missing official source}"; shift 2 ;;
  --ref1nd-source) ref1nd_source="${2:?Missing reF1nd source}"; shift 2 ;;
  --reports) reports="${2:?Missing report directory}"; shift 2 ;;
  --frontend-only) frontend_only=1; shift ;;
  --help|-h) usage; exit 0 ;;
  *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
 esac
done
if [[ "$frontend_only" == 0 ]]; then
 for source in "$official_source" "$ref1nd_source"; do
  if [[ ! -f "$source/go.mod" || ! -f "$source/go.sum" ]]; then
   echo "Full suite requires both prepared sing-box source directories" >&2; exit 2
  fi
 done
fi
"$node_bin" -e 'if (Number(process.versions.node.split(".")[0]) < 24) throw Error("Use Node >=24 for built-in test coverage")'
mkdir -p "$reports"
reports="$(cd "$reports" && pwd)"
arkts_run="$(mktemp -d "$reports/arkts.XXXXXX")"
export TAILSCALE_COVERAGE_DIR="$arkts_run/generated"
export NODE_V8_COVERAGE="$arkts_run/v8"
"$node_bin" --test --experimental-test-coverage \
 '--test-coverage-include=**/generated/{ConfigFiles,TailscaleNotificationPreferences,TailscaleTerminal}.generated.cjs' \
 --test-coverage-lines=100 --test-coverage-branches=100 --test-coverage-functions=100 \
 --test-reporter=spec --test-reporter=lcov --test-reporter-destination=stdout \
 "--test-reporter-destination=$arkts_run/lcov.info" \
 tools/test-tailscale-frontend.cjs tools/test-tailscale-review.cjs tools/test-tailscale-boundaries.cjs | tee "$arkts_run/tests.log"
"$node_bin" tools/check-tailscale-coverage.cjs --arkts "$arkts_run/lcov.info"
unset NODE_V8_COVERAGE TAILSCALE_COVERAGE_DIR
"$node_bin" tools/test-ohos-tls.cjs | tee "$reports/tls.log"
if [[ "$frontend_only" == 0 ]]; then
 bash tools/test-tailscale-go.sh "$official_source" --coverage "$reports/official" | tee "$reports/official.log"
 "$node_bin" tools/check-tailscale-coverage.cjs --go "$reports/official"
 bash tools/test-tailscale-go.sh "$ref1nd_source" --coverage "$reports/ref1nd" | tee "$reports/ref1nd.log"
 "$node_bin" tools/check-tailscale-coverage.cjs --go "$reports/ref1nd"
 python3 tools/test-gvisor-patch.py 2>&1 | tee "$reports/gvisor.log"
fi
printf '\nPASS: Tailscale regression suite. Reports: %s\n' "$reports"
