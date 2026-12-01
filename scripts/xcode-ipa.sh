#!/usr/bin/env bash
# Unsigned IPA from the Xcode workspace (macOS). Used locally and by the ios-macos CI workflow.
#   scripts/xcode-ipa.sh            release build
#   scripts/xcode-ipa.sh debug      debug build
# Builds the SwiftShock scheme of SwiftShock.xcworkspace for generic iOS without code signing (the scheme's
# pre-action runs scripts/generate.sh), zips Payload/SwiftShock.app and copies it to
# $SWIFTSHOCK_DIST/SwiftShock.ipa (default: dist/ in the repo). Sideload it with SideStore/AltStore.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
case "${1:-release}" in
    release) CONFIG=Release ;;
    debug) CONFIG=Debug ;;
    *) echo "usage: $0 [release|debug]" >&2; exit 2 ;;
esac
DIST="${SWIFTSHOCK_DIST:-$ROOT/dist}"
OUT="$ROOT/.build/xcode-ipa"
LOG="$OUT/xcodebuild.log"

cd "$ROOT"
start=$SECONDS
rm -rf "$OUT/stage"
mkdir -p "$OUT/stage/Payload"
# Generate first: Xcode reads the package's file list before the scheme pre-action runs, so on a fresh
# checkout (CI, a new job worktree) Generated/BuildInfo.swift would otherwise be missing.
./scripts/generate.sh >/dev/null
if ! xcodebuild build -workspace SwiftShock.xcworkspace -scheme SwiftShock -configuration "$CONFIG" \
        -destination 'generic/platform=iOS' -derivedDataPath "$OUT/dd" \
        CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" >"$LOG" 2>&1; then
    grep -E 'error:' "$LOG" | sort -u | head -20 >&2
    echo "error: xcodebuild failed, log: $LOG" >&2
    exit 1
fi

APP="$OUT/dd/Build/Products/$CONFIG-iphoneos/SwiftShock.app"
[ -d "$APP" ] || { echo "error: $APP not found" >&2; exit 4; }
cp -R "$APP" "$OUT/stage/Payload/SwiftShock.app"
rm -f "$OUT/SwiftShock.ipa"
(cd "$OUT/stage" && zip -qry "$OUT/SwiftShock.ipa" Payload)
mkdir -p "$DIST"
cp "$OUT/SwiftShock.ipa" "$DIST/SwiftShock.ipa"
PB=/usr/libexec/PlistBuddy
echo "OK ($CONFIG, $((SECONDS - start))s): $DIST/SwiftShock.ipa" \
    "$($PB -c 'Print :CFBundleShortVersionString' "$APP/Info.plist") ($($PB -c 'Print :CFBundleVersion' "$APP/Info.plist"))" \
    "$(stat -f %z "$OUT/SwiftShock.ipa") bytes, sha256 $(shasum -a 256 "$OUT/SwiftShock.ipa" | cut -d' ' -f1)"
