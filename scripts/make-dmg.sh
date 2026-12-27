#!/bin/bash
# Crea dist/CmdGlide-<versione>.dmg, per Mac Apple Silicon e Intel.
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
DIST="$stage" ./scripts/build-app.sh --arch arm64 --arch x86_64
ln -s /Applications "$stage/Applications"
mkdir -p dist
dmg="dist/CmdGlide-$version.dmg"
hdiutil create -quiet -volname CmdGlide -srcfolder "$stage" -format UDZO -ov "$dmg"
echo "Creato $dmg"
