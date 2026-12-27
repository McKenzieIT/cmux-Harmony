#!/usr/bin/env bash
# Installs the signed app on a connected device or emulator, launches it,
# then captures a screenshot and the app's log, so a run can be checked
# without touching the device. Works the same for a real phone (USB) and an
# emulator.
#
#   scripts/device.sh              # install + launch + screenshot + log
#   scripts/device.sh screenshot   # just a screenshot
#   scripts/device.sh log          # just the app's log (last 2 minutes)
#   scripts/device.sh logs-follow  # follow the app's log
#
# Requires DEVECO_CLI_STUDIO_PATH and a signed build (scripts/build.sh).
set -euo pipefail
cd "$(dirname "$0")/.."

bundle="com.mckenzie.cmuxharmony"
ability="EntryAbility"
module="entry"
out="${CMUX_DEVICE_OUT:-build/device}"

count_args() { echo "$#"; }

pick_device() {
  # With several devices attached, CMUX_DEVICE selects one (name or serial).
  if [ -n "${CMUX_DEVICE:-}" ]; then
    echo "--device ${CMUX_DEVICE}"
  fi
}

devices() {
  devecocli device list 2>&1 | sed 's/\x1b\[[0-9;]*m//g' | sed '/^- Querying/d; /^\s*$/d'
}

require_device() {
  if devices | grep -q "No active devices"; then
    echo "no device: connect the phone over USB with debugging on, or start an emulator" >&2
    devices >&2
    exit 3
  fi
}

screenshot() {
  mkdir -p "$out"
  local file
  file="$out/screen-$(date +%H%M%S).png"
  # shellcheck disable=SC2046
  devecocli ui screenshot $(pick_device) --path "$file" >/dev/null
  echo "screenshot: $file"
}

app_log() {
  # shellcheck disable=SC2046
  devecocli log $(pick_device) --bundle-name "$bundle" --from "${1:-2m}" --tail 200 2>&1 | sed 's/\x1b\[[0-9;]*m//g'
}

case "${1:-run}" in
  run)
    require_device
    hap="entry/build/default/outputs/default/entry-default-signed.hap"
    if [ ! -f "$hap" ]; then
      echo "no signed package; run scripts/build.sh first" >&2
      exit 3
    fi
    echo "==> device"
    devices
    echo "==> installing and launching"
    # --uninstall clears any previous install, so stale state never masks a bug.
    # shellcheck disable=SC2046
    devecocli run $(pick_device) --module "$module" --ability "$ability" --skip-build --uninstall 2>&1 | sed 's/\x1b\[[0-9;]*m//g' | tail -12
    echo "==> waiting for the app to start"
    sleep 6
    echo "==> screenshot"
    screenshot
    echo "==> app log"
    app_log 1m
    ;;
  screenshot)
    require_device
    screenshot
    ;;
  log)
    require_device
    app_log "${2:-2m}"
    ;;
  logs-follow)
    # shellcheck disable=SC2046
    devecocli log $(pick_device) --bundle-name "$bundle" --follow 2>&1 | sed 's/\x1b\[[0-9;]*m//g'
    ;;
  *)
    echo "usage: $0 [run|screenshot|log|logs-follow]" >&2
    exit 2
    ;;
esac
