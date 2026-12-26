#!/usr/bin/env bash
# Writes dist/SHA256SUMS for the binaries produced by build.sh.
set -euo pipefail
cd "$(dirname "$0")/dist"
rm -f SHA256SUMS
if command -v shasum >/dev/null 2>&1; then
  shasum -a 256 cmux-harmony-gateway-darwin-* > SHA256SUMS
elif command -v sha256sum >/dev/null 2>&1; then
  sha256sum cmux-harmony-gateway-darwin-* > SHA256SUMS
else
  echo "need shasum or sha256sum" >&2
  exit 1
fi
cat SHA256SUMS
