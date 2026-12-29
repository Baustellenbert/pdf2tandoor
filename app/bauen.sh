#!/bin/sh
# Baut Rezept2Tandoor.app. Braucht die Xcode Command Line Tools, das Python für die App holt uv.
set -e
cd "$(dirname "$0")"
BAU=${BAU:-$(mktemp -d)}
ZIEL=${ZIEL:-../Rezept2Tandoor.app}
export UV_CACHE_DIR="$BAU/uv-cache"

# Ab SDK 27 braucht SwiftUI ein Plugin, das nur in Xcode enthalten ist
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
[ -d "$SDK" ] || SDK=$(xcrun --show-sdk-path)

echo "1/4 Engine mit eigenem Python zusammenstellen"
[ -x "$BAU/uv/bin/uv" ] || { python3 -m venv "$BAU/uv" && "$BAU/uv/bin/pip" install -q --disable-pip-version-check uv==0.14.0; }
rm -rf "$BAU/python"
"$BAU/uv/bin/uv" python install -q --no-bin --install-dir "$BAU/python" 3.12
mv "$BAU"/python/cpython-3.12.* "$BAU/python/app"
"$BAU/uv/bin/uv" pip install -q --python "$BAU/python/app/bin/python3" --break-system-packages -r ../requirements-links.txt

echo "2/4 Symbol zeichnen"
xcrun swift -sdk "$SDK" symbol.swift "$BAU/AppIcon.iconset"
iconutil -c icns -o "$BAU/AppIcon.icns" "$BAU/AppIcon.iconset"

echo "3/4 App kompilieren"
xcrun swiftc -sdk "$SDK" -parse-as-library -swift-version 5 -O -target "$(uname -m)-apple-macos14.0" \
  -o "$BAU/Rezept2Tandoor" $(ls *.swift | grep -v symbol.swift)

echo "4/4 Zusammensetzen"
rm -rf "$ZIEL"
mkdir -p "$ZIEL/Contents/MacOS" "$ZIEL/Contents/Resources"
cp Info.plist "$ZIEL/Contents/"
cp "$BAU/Rezept2Tandoor" "$ZIEL/Contents/MacOS/"
cp "$BAU/AppIcon.icns" "$ZIEL/Contents/Resources/"
cp -R "$BAU/python/app" "$ZIEL/Contents/Resources/python"
mkdir "$ZIEL/Contents/Resources/engine"
cp ../*.py "$ZIEL/Contents/Resources/engine/"
# Vorab übersetzen: Die App startet schneller, und später ändert sich in ihr nichts mehr, sonst gälte die Signatur nicht
"$ZIEL/Contents/Resources/python/bin/python3" -m compileall -q "$ZIEL/Contents/Resources" || true
codesign --force --sign - "$ZIEL"
codesign --verify "$ZIEL"
echo "Fertig: $ZIEL"
