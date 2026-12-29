#!/usr/bin/env bash
# Compiles the native app and its unit tests with DevEco's real ArkTS compiler
# (task UnitTestBuild), then executes the tests under Node
# (tools/run-native-tests.js). Requires DEVECO_CLI_STUDIO_PATH and a first
# build through scripts/build.sh.
#
#   scripts/build.sh && scripts/test.sh
set -euo pipefail
cd "$(dirname "$0")/.."

studio="${DEVECO_CLI_STUDIO_PATH:-}"
if [ -z "$studio" ]; then
  echo "set DEVECO_CLI_STUDIO_PATH to the DevEco Studio install folder" >&2
  exit 2
fi
to_windows_path() { cygpath -w "$1" 2>/dev/null || echo "$1"; }

# The same environment DevEco CLI sets up for its own builds.
export DEVECO_SDK_HOME="$(to_windows_path "$studio/sdk")"
export JAVA_HOME="$(to_windows_path "$studio/jbr")"
node="$studio/tools/node/node.exe"
[ -x "$node" ] || node="$studio/tools/node/node"
hvigor="$studio/tools/hvigor/bin/hvigorw.js"

echo "==> string resources"
node scripts/check-strings.js

echo "==> compiling the app and its tests with the ArkTS compiler"
# Keep the build's exit status: a failed compile must stop here, before the
# looser TypeScript transpile in the runner reports the tests as passing.
build_log="$(mktemp)"
if ! "$node" "$hvigor" --mode module -p module=entry@default -p isLocalTest=true \
    -p coverage=false --no-daemon UnitTestBuild >"$build_log" 2>&1; then
  grep -E "ERROR|Error Message|COMPILE RESULT" "$build_log" || cat "$build_log"
  rm -f "$build_log"
  echo "ArkTS build failed" >&2
  exit 1
fi
grep -E "BUILD|ERROR|Error Message" "$build_log" || true
rm -f "$build_log"

echo "==> running the unit tests"
node tools/run-native-tests.js
