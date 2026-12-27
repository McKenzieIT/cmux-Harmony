#!/usr/bin/env bash
# Builds the native app with this machine's debug signature, without putting
# the signing block (machine-local paths, DevEco-encrypted passwords) into git.
#
# DevEco's `signature generate` rewrites build-profile.json5 in place. This
# script lets it, builds with the signed file, then restores the committed
# one, so the working tree stays clean. Always build through this script:
# the plain committed profile produces an unsigned package.
#
#   ./scripts/build.sh            # debug build, signed
#   ./scripts/build.sh release    # release build, signed
set -euo pipefail
cd "$(dirname "$0")/.."

mode="${1:-debug}"
profile="build-profile.json5"
committed="$(git show "HEAD:$profile")"

cleanup() {
  # Restore the committed profile whatever happens.
  printf '%s\n' "$committed" > "$profile"
}
trap cleanup EXIT

echo "==> generating the debug signature (needs a logged-in Huawei account)"
devecocli signature generate >/dev/null
grep -q "storeFile" "$profile" || { echo "signing material was not written" >&2; exit 1; }

echo "==> building ($mode)"
devecocli build --build-mode "$mode"
