#!/usr/bin/env bash
# Builds and tests SwiftShockKit with `swift test` on the Mac. Usage: scripts/test.sh [swift test args...]
set -uo pipefail
cd "$(dirname "$0")/.."
log=/tmp/swiftshockkit-build.log
swift build --build-tests >"$log" 2>&1
status=$?
grep -E "error:|warning:" "$log" | grep -v "/.build/checkouts/" | sort -u | head -60
if [ $status -ne 0 ]; then
  echo "BUILD FAILED ($status), see $log"
  exit $status
fi
swift test --skip-build "$@" 2>&1 | grep -vE "^\s*$" | tail -60
exit "${PIPESTATUS[0]}"
