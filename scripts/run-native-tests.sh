#!/usr/bin/env bash
# Runs the native app's local unit tests under Node.
#
#   scripts/test.sh                 # compile with DevEco's real ArkTS compiler (UnitTestBuild)
#   scripts/run-native-tests.sh     # then execute the tests with tools/run-native-tests.js
set -euo pipefail
cd "$(dirname "$0")/.."
node tools/run-native-tests.js "$@"
