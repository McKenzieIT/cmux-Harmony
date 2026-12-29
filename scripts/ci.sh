#!/usr/bin/env bash
# The whole native-app workflow in one command, so it can run unattended:
#
#   scripts/ci.sh            compile + unit tests + signed package
#   scripts/ci.sh device     the above, then install and launch on a connected
#                            phone or running emulator, screenshot, app log
#   scripts/ci.sh emulator   the above on an emulator, starting one if needed
#
# Needs DEVECO_CLI_STUDIO_PATH. Signing needs a logged-in Huawei developer
# account (devecocli auth login, once). The emulator needs its license
# accepted (devecocli emulator license, once, by the user).
set -euo pipefail
cd "$(dirname "$0")/.."

if [ -z "${DEVECO_CLI_STUDIO_PATH:-}" ]; then
  echo "set DEVECO_CLI_STUDIO_PATH to the DevEco Studio install folder" >&2
  exit 2
fi

echo "==> gateway: tests"
(cd gateway && go test ./... 2>&1 | tail -9)

echo "==> app: string resources"
node scripts/check-strings.js

echo "==> app: compile, unit tests"
scripts/test.sh

echo "==> app: signed package"
scripts/build.sh

case "${1:-build}" in
  build)
    ;;
  device)
    scripts/device.sh run
    ;;
  emulator)
    scripts/emulator.sh start
    scripts/device.sh run
    ;;
  *)
    echo "usage: $0 [build|device|emulator]" >&2
    exit 2
    ;;
esac
