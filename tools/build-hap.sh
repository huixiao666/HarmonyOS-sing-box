#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
deveco_root="${DEVECO_HOME:-/Applications/DevEco-Studio.app/Contents}"
export PATH="$deveco_root/tools/node/bin:$PATH"
export JAVA_HOME="$deveco_root/jbr/Contents/Home"
export DEVECO_SDK_HOME="$deveco_root/sdk"
cd "$project_root/harmony/Demo"
exec "$deveco_root/tools/hvigor/bin/hvigorw" assembleHap --mode module -p product=default --no-daemon "$@"
