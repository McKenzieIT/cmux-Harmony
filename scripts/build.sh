#!/usr/bin/env bash
# Builds the native app with this machine's debug signature, without putting
# the signing block (machine-local paths, DevEco-encrypted passwords) into git.
#
# The block is generated once and kept in .sign/ (git-ignored), then injected
# into build-profile.json5 for the build and removed again afterwards, so the
# working tree stays clean. It is not regenerated on every build on purpose:
# `signature generate` makes a new certificate each time, and the app's
# identity (and so its saved pairing) follows the certificate. Always build
# through this script: the plain committed profile produces an unsigned package.
#
#   ./scripts/build.sh            # debug build, signed
#   ./scripts/build.sh release    # release build, signed
set -euo pipefail
cd "$(dirname "$0")/.."

mode="${1:-debug}"
profile="build-profile.json5"
block=".sign/signing-block.json5"
committed="$(git show "HEAD:$profile")"

cleanup() {
  # Restore the committed profile whatever happens.
  printf '%s\n' "$committed" > "$profile"
}
trap cleanup EXIT

if [ ! -s "$block" ]; then
  echo "==> generating the debug signature (needs a logged-in Huawei account)"
  devecocli signature generate >/dev/null
  mkdir -p .sign
  node tools/signing-block.js extract "$profile" "$block"
fi

node tools/signing-block.js inject "$profile" "$block"
grep -q "storeFile" "$profile" || { echo "signing material was not written" >&2; exit 1; }

echo "==> building ($mode)"
devecocli build --build-mode "$mode"
