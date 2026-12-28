#!/bin/zsh
# Baut „Conv to me.app“ (Apple Silicon, ad hoc signiert, mit App-Sandbox) nach build/.
# build ist ein Verweis auf build.noindex: Spotlight indiziert ihn nicht, sonst erscheint jeder Build in der App-Übersicht.
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p build.noindex
[[ -L build ]] || ln -s build.noindex build

swift build -c release --product ConvToMeApp --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)"

APP="build/Conv to me.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
# Platz für Programme optionaler Backends (ffmpeg, MarkItDown); bleibt in Version 1 leer.
mkdir -p "$APP/Contents/Helpers"
# Leere Sprachordner: macOS zeigt Menüs und Dialoge dann in der Sprache des Systems.
mkdir -p "$APP/Contents/Resources/de.lproj" "$APP/Contents/Resources/en.lproj"
cp "$BIN/ConvToMeApp" "$APP/Contents/MacOS/ConvToMeApp"
# Debug-Informationen entfernen: Sie enthalten die Pfade dieses Rechners und damit den Benutzernamen.
strip -S "$APP/Contents/MacOS/ConvToMeApp"
cp Support/ConvToMe-Info.plist "$APP/Contents/Info.plist"
# Die Lizenzen der Drittkomponenten verlangen, dass ihr Text die App begleitet.
cp THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"

# App-Symbol: wird aus Scripts/make-icon.swift gezeichnet, nicht als Binärdatei im Repo abgelegt.
ICONSET="build.noindex/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
swift Scripts/make-icon.swift "build.noindex/AppIcon-1024.png"
for px in 16 32 128 256 512; do
    sips -z $px $px "build.noindex/AppIcon-1024.png" --out "$ICONSET/icon_${px}x${px}.png" >/dev/null
    sips -z $((px * 2)) $((px * 2)) "build.noindex/AppIcon-1024.png" --out "$ICONSET/icon_${px}x${px}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

xattr -cr "$APP"
# Die Berechtigungen enthalten bewusst keinen Netzwerkzugriff.
codesign --force --sign - --entitlements Support/ConvToMe.entitlements "$APP"
codesign --verify --strict "$APP"

echo "Fertig: $PWD/$APP"
