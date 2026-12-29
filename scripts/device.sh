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
#   scripts/device.sh find <text>  # where a widget is (uitest dumpLayout; last line "x y")
#   scripts/device.sh find --id <id> | --type <type> [--all] [--clickable]
#   scripts/device.sh tap <x> <y>  # tap physical pixels (as find prints them)
#   scripts/device.sh swipe <x1> <y1> <x2> <y2> [ms]
#   scripts/device.sh key <code>   # 1 Home, 2 Back, 3 recent apps… (uitest keyEvent)
#
# Requires DEVECO_CLI_STUDIO_PATH and a signed build (scripts/build.sh).
set -euo pipefail
cd "$(dirname "$0")/.."

bundle="com.mckenzie.cmuxharmony"
ability="EntryAbility"
module="entry"
out="${CMUX_DEVICE_OUT:-build/device}"
studio="${DEVECO_CLI_STUDIO_PATH:-}"
hdc="$studio/sdk/default/openharmony/toolchains/hdc"
[ -x "$hdc" ] || hdc="$hdc.exe"
# MSYS (Git Bash) rewrites /data/... paths unless told not to.
hdc() { MSYS_NO_PATHCONV=1 "$hdc" ${CMUX_DEVICE:+-t "$CMUX_DEVICE"} "$@"; }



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
  find)
    # A layout dump is in physical pixels, so what it prints is what tap wants.
    require_device
    mkdir -p "$out"
    hdc shell "uitest dumpLayout -p /data/local/tmp/cmux-layout.json" >/dev/null
    hdc file recv /data/local/tmp/cmux-layout.json "$out/layout.json" >/dev/null
    shift
    node tools/ui-find.js "$out/layout.json" "$@"
    ;;
  tap)
    require_device
    hdc shell "uitest uiInput click $2 $3"
    ;;
  swipe)
    require_device
    hdc shell "uitest uiInput swipe $2 $3 $4 $5 ${6:-600}"
    ;;
  key)
    require_device
    hdc shell "uitest uiInput keyEvent $2"
    ;;
  *)
    echo "usage: $0 [run|screenshot|log|logs-follow|find …|tap x y|swipe x1 y1 x2 y2 [ms]|key code]" >&2
    exit 2
    ;;
esac
