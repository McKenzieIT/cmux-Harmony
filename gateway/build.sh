#!/usr/bin/env bash
# Builds the gateway for Apple Silicon and Intel Macs into dist/.
# Cross-compiling needs nothing but Go, so this works from Windows and Linux too.
#
#   VERSION=1.2.3 ./build.sh      # override the embedded version
#   GOFLAGS=-mod=mod ./build.sh   # pass through Go flags
set -euo pipefail
cd "$(dirname "$0")"

if version_tag="$(git describe --tags --always --dirty 2>/dev/null)"; then
  version="${VERSION:-$version_tag}"
else
  version="${VERSION:-dev}"
fi

mkdir -p dist
for arch in arm64 amd64; do
  CGO_ENABLED=0 GOOS=darwin GOARCH="$arch" go build -trimpath \
    -ldflags "-s -w -X main.version=$version" \
    -o "dist/cmux-harmony-gateway-darwin-$arch" .
  echo "built dist/cmux-harmony-gateway-darwin-$arch ($version)"
done
