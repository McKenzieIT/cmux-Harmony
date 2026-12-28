#!/usr/bin/env bash
# Brings up a HarmonyOS 7.0 phone emulator for testing the app, hands-free:
# downloads the system image on first use, creates the instance and starts it,
# then waits until the device is ready.
#
#   scripts/emulator.sh              # start (creating if needed) and wait
#   scripts/emulator.sh stop         # shut it down
#   scripts/emulator.sh status
#
# The first run needs Huawei's emulator license to be accepted, which is the
# user's call:  devecocli emulator license   (shows the text, then y/N)
set -euo pipefail
cd "$(dirname "$0")/.."

name="${CMUX_EMULATOR_NAME:-cmux_phone}"
os_version="HarmonyOS 7.0.0(26.0.1)"
image_label="HarmonyOS 7.0.0(26.0.1)"

clean() { sed 's/\x1b\[[0-9;]*m//g'; }

emulators() { devecocli emulator list 2>&1 | clean | sed '/^- Listing/d; /^\s*$/d'; }

has_instance() { emulators | grep -q "$name"; }

image_downloaded() {
  devecocli emulator image list 2>&1 | clean | grep -F "$image_label" | grep -q "phone"
}

wait_for_device() {
  echo "==> waiting for the emulator to boot"
  local waited=0
  # Wait until this emulator shows up as a device: "emulator list" reports it
  # as running before it has booted, and with a real phone attached as well,
  # any other check would take the phone for the emulator.
  until devecocli device list 2>&1 | clean | grep -q "^$name "; do
    sleep 5
    waited=$((waited + 5))
    if [ "$waited" -ge 600 ]; then
      echo "the emulator did not come up in 10 minutes" >&2
      emulators >&2
      exit 4
    fi
  done
  echo "device ready after ${waited}s:"
  emulators
}

case "${1:-start}" in
  start)
    # The system image must be downloaded before an instance can be created.
    # Downloading it requires Huawei's emulator license, which only the user
    # can accept; stop there with a clear message instead of failing oddly.
    if ! image_downloaded; then
      echo "==> downloading the HarmonyOS 7.0 phone image (first run only)"
      if ! download_log="$(devecocli emulator image download --device-type phone --os-version "$os_version" 2>&1 | clean)"; then
        printf '%s\n' "$download_log" | tail -12 >&2
        if printf '%s\n' "$download_log" | grep -q "license agreements are not accepted"; then
          echo >&2
          echo "Huawei's emulator license must be accepted first, by the user:" >&2
          echo "    devecocli emulator license     (shows the agreements, then y/N)" >&2
          exit 5
        fi
        exit 1
      fi
      printf '%s\n' "$download_log" | tail -4
    fi
    if ! has_instance; then
      echo "==> creating the emulator instance"
      devecocli emulator create "$name" --device-type phone --os-version "$os_version" 2>&1 | clean | tail -6
    fi
    echo "==> starting"
    devecocli emulator start "$name" 2>&1 | clean | tail -6
    wait_for_device
    ;;
  stop)
    devecocli emulator stop "$name" 2>&1 | clean | tail -4
    ;;
  status)
    emulators
    devecocli device list 2>&1 | clean | sed '/^- Querying/d'
    ;;
  *)
    echo "usage: $0 [start|stop|status]" >&2
    exit 2
    ;;
esac
