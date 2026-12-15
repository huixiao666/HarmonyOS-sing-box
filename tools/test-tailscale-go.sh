#!/usr/bin/env bash
# Isolate pure-Go bridge tests from the OHOS-only C ABI and network binding.
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
source_root="${1:?Pass a prepared sing-box source directory}"
shift
coverage_dir=""
run_filter=""
emulator=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --coverage) coverage_dir="${2:?--coverage requires an output directory}"; shift 2 ;;
    --run) run_filter="${2:?--run requires a Go test pattern}"; shift 2 ;;
    --emulator) emulator=1; shift ;;
    *) echo "Unknown test option: $1" >&2; exit 2 ;;
  esac
done
if [[ -n "$coverage_dir" ]]; then
  mkdir -p "$coverage_dir"
  coverage_dir="$(cd "$coverage_dir" && pwd)"
fi
case "$source_root" in /*) ;; *) source_root="$(cd "$source_root" && pwd)" ;; esac
test_root="$(mktemp -d "${TMPDIR:-/tmp}/sb-ts-tests.XXXXXX")"
trap 'rm -rf "$test_root"' EXIT
cp "$repo_root"/tools/ohosbridge/tailscale*.go "$test_root/"
cp "$repo_root"/tools/ohosbridge/warp_registration*.go "$test_root/"
cp "$repo_root"/tools/ohosbridge/network_model*.go "$repo_root"/tools/ohosbridge/network_monitor.go "$repo_root"/tools/ohosbridge/network_manager_test.go "$test_root/"
cat > "$test_root/platform_test.go" <<'GO'
package main
import "syscall"
func warpSocketControl(string,string,syscall.RawConn) error { return nil }
GO
# A separate module uses the supplied upstream source and its prepared dependency replaces.
cp "$source_root/go.mod" "$test_root/go.mod"
cp "$source_root/go.sum" "$test_root/go.sum"
(cd "$test_root" && GOTOOLCHAIN=local go mod edit -module=ohosbridge-tests -require=github.com/sagernet/sing-box@v0.0.0 -replace="github.com/sagernet/sing-box=$source_root")
# macOS's default TMPDIR can make t.TempDir socket paths exceed sockaddr_un.
# Use a short Unix temporary root for the socket fixtures; Go removes each one.
go_test_args=(-count=1 -timeout=120s)
if [[ "$(go env GOOS)" == "darwin" ]]; then
  # Exercise the OHOS/Linux NetworkManager branch, not Darwin's native finder.
  python3 - "$source_root" "$test_root" <<'PYTHON'
import json, pathlib, sys
source, tests = map(pathlib.Path, sys.argv[1:])
original = source / 'route/network.go'
patched = tests / 'network-ohos.go.src'
patched.write_text(original.read_text().replace('if C.IsDarwin {', 'if false {'))
(tests / 'network-overlay.json').write_text(json.dumps({'Replace': {str(original): str(patched)}}))
PYTHON
  go_test_args+=("-overlay=$test_root/network-overlay.json")
fi
if [[ -n "$coverage_dir" ]]; then
  go_test_args+=("-covermode=atomic" "-coverprofile=$coverage_dir/coverage.out")
fi
if [[ -n "$run_filter" ]]; then go_test_args+=("-run=$run_filter"); fi
if [[ "$emulator" == 1 ]]; then
  # Exposes fictional data on host loopback only; use hdc rport for the simulator.
  (cd "$test_root" && TMPDIR=/tmp GOTOOLCHAIN=local SB_TAILSCALE_EMULATOR=1 go test "${go_test_args[@]}" -mod=mod -race -v -run '^TestTailscaleEmulatorFixture$' -timeout 60m .)
else
  (cd "$test_root" && TMPDIR=/tmp GOTOOLCHAIN=local go test "${go_test_args[@]}" -mod=mod -race -v .)
fi

if [[ -n "$coverage_dir" ]]; then
  (cd "$test_root" && GOTOOLCHAIN=local go tool cover "-func=$coverage_dir/coverage.out") > "$coverage_dir/functions.txt"
  (cd "$test_root" && GOTOOLCHAIN=local go tool cover "-html=$coverage_dir/coverage.out" "-o=$coverage_dir/coverage.html")
fi
