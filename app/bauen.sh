#!/bin/sh
# Baut Rezept2Tandoor.app. Braucht die Xcode Command Line Tools und Python ab 3.10.
set -e
cd "$(dirname "$0")"
PYTHON=${PYTHON:-/opt/homebrew/bin/python3.12}
BAU=${BAU:-$(mktemp -d)}
ZIEL=${ZIEL:-../Rezept2Tandoor.app}

# Ab SDK 27 braucht SwiftUI ein Plugin, das nur in Xcode enthalten ist
SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
[ -d "$SDK" ] || SDK=$(xcrun --show-sdk-path)

echo "1/4 Werkzeug verpacken"
[ -x "$BAU/venv/bin/pip" ] || "$PYTHON" -m venv "$BAU/venv"
"$BAU/venv/bin/pip" install -q --disable-pip-version-check -r ../requirements.txt pyinstaller==6.22.3
"$BAU/venv/bin/pyinstaller" --noconfirm --log-level ERROR --onedir --name rezept2tandoor \
  --distpath "$BAU/dist" --workpath "$BAU/work" --specpath "$BAU" ../rezept2tandoor.py

echo "2/4 Symbol zeichnen"
xcrun swift -sdk "$SDK" symbol.swift "$BAU/AppIcon.iconset"
iconutil -c icns -o "$BAU/AppIcon.icns" "$BAU/AppIcon.iconset"

echo "3/4 App kompilieren"
xcrun swiftc -sdk "$SDK" -parse-as-library -swift-version 5 -O -target "$(uname -m)-apple-macos14.0" \
  -o "$BAU/Rezept2Tandoor" App.swift Ablage.swift Liste.swift Versand.swift Modelle.swift Tandoor.swift ZugangAnsicht.swift KochbuchAnsicht.swift \
  BildAnsicht.swift BildSuche.swift NachruestListe.swift NachruestAnsicht.swift TandoorBilder.swift OpenverseKonto.swift LMStudio.swift ModellAnsicht.swift

echo "4/4 Zusammensetzen"
rm -rf "$ZIEL"
mkdir -p "$ZIEL/Contents/MacOS" "$ZIEL/Contents/Resources"
cp Info.plist "$ZIEL/Contents/"
cp "$BAU/Rezept2Tandoor" "$ZIEL/Contents/MacOS/"
cp "$BAU/AppIcon.icns" "$ZIEL/Contents/Resources/"
cp -R "$BAU/dist/rezept2tandoor" "$ZIEL/Contents/Resources/werkzeug"
codesign --force --sign - "$ZIEL"
codesign --verify "$ZIEL"
echo "Fertig: $ZIEL"
