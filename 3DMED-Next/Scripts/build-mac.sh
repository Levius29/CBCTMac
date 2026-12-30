#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then echo "Questo script richiede macOS." >&2; exit 1; fi
xcrun --find swift >/dev/null
# xcrun: un Swift installato con swiftly può non leggere l'SDK di Xcode.
xcrun swift test
xcrun swift build -c release
BIN="$(xcrun swift build -c release --show-bin-path)/3DMEDNext"
mkdir -p dist
STAGE="$(mktemp -d "$(pwd)/dist/.stage.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/3DMED Next.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/3DMEDNext"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# SwiftPM’s Bundle.module fallback can point to the build directory. The native
# app instead loads the canonical catalog directly from its signed resources.
CATALOG="Packages/Implants/Sources/Implants/Resources/catalog.json"
cp "$CATALOG" "$APP/Contents/Resources/implant-catalog.json"
cmp "$CATALOG" "$APP/Contents/Resources/implant-catalog.json"
MUA_CATALOG="Packages/Prosthetics/Sources/Prosthetics/Resources/alpha_bio_mua_2026.json"
cp "$MUA_CATALOG" "$APP/Contents/Resources/mua-catalog.json"
cmp "$MUA_CATALOG" "$APP/Contents/Resources/mua-catalog.json"
plutil -lint "$APP/Contents/Info.plist" Resources/Sandbox.entitlements
codesign --force --sign - --entitlements Resources/Sandbox.entitlements "$APP"
codesign --verify --strict "$APP"
DEST="$(pwd)/dist/3DMED Next.app"
if [[ -e "$DEST" ]]; then mv "$DEST" "$(mktemp -d "$(pwd)/dist/backup.XXXXXX")/3DMED Next.app"; fi
mv "$APP" "$DEST"
echo "App pronta: $DEST"
