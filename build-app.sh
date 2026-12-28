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

xattr -cr "$APP"
# Die Berechtigungen enthalten bewusst keinen Netzwerkzugriff.
codesign --force --sign - --entitlements Support/ConvToMe.entitlements "$APP"
codesign --verify --strict "$APP"

echo "Fertig: $PWD/$APP"
