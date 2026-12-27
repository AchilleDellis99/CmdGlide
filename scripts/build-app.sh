#!/bin/bash
# Crea dist/CmdGlide.app. Argomenti extra passano a swift build (es. --arch arm64 --arch x86_64).
# CODESIGN_IDENTITY="Apple Development: ..." firma con un certificato: così il permesso
# Accessibilità resta valido dopo ogni ricompilazione.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product CmdGlide "$@"
bin="$(swift build -c release --product CmdGlide "$@" --show-bin-path)"
app="${DIST:-dist}/CmdGlide.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/CmdGlide" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
codesign --force --sign "${CODESIGN_IDENTITY:--}" "$app"
echo "Creata $app"
