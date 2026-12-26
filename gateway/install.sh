#!/usr/bin/env bash
# Installs the latest released gateway into ~/.local/bin on a Mac.
#   curl -fsSL https://raw.githubusercontent.com/McKenzieIT/cmux-Harmony/main/gateway/install.sh | sh
# Override the destination with INSTALL_DIR=/some/dir.
set -euo pipefail

repo="McKenzieIT/cmux-Harmony"
dest="${INSTALL_DIR:-$HOME/.local/bin}"

case "$(uname -s)-$(uname -m)" in
  Darwin-arm64|Darwin-aarch64) asset="cmux-harmony-gateway-darwin-arm64" ;;
  Darwin-x86_64) asset="cmux-harmony-gateway-darwin-amd64" ;;
  *)
    echo "the gateway only runs on macOS (this is $(uname -s) $(uname -m))" >&2
    exit 1
    ;;
esac

base="https://github.com/$repo/releases/latest/download"
mkdir -p "$dest"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "downloading $asset ..."
curl -fsSL "$base/$asset" -o "$tmp/$asset"
if curl -fsSL "$base/SHA256SUMS" -o "$tmp/SHA256SUMS" 2>/dev/null; then
  expected="$(grep " $asset\$" "$tmp/SHA256SUMS" | cut -d' ' -f1)"
  if [ -n "$expected" ]; then
    actual="$(shasum -a 256 "$tmp/$asset" | cut -d' ' -f1)"
    if [ "$actual" != "$expected" ]; then
      echo "checksum mismatch for $asset" >&2
      exit 1
    fi
    echo "checksum ok"
  fi
else
  echo "warning: no SHA256SUMS published for this release; skipping verification" >&2
fi

install -m 755 "$tmp/$asset" "$dest/cmux-harmony-gateway"
echo
echo "installed $dest/cmux-harmony-gateway ($("$dest/cmux-harmony-gateway" version))"
echo "make sure $dest is on your PATH, then run:"
echo "  cmux-harmony-gateway run"
