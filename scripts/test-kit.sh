#!/usr/bin/env bash
# Runs SwiftShockKit's unit tests with the host Swift toolchain.
# Extra arguments are passed to `swift test`, e.g.:  scripts/test-kit.sh --filter TolerantEnumTests
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KIT="$ROOT/Packages/SwiftShockKit"
cd "$KIT"
swift test "$@"
