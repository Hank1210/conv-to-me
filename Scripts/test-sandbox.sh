#!/bin/zsh
# Prüft das Speichern in der echten App-Sandbox. Baut dafür eine eigene Test-App mit eigener Bundle-ID und arbeitet nur
# mit erzeugten Dateien in build.noindex/sandbox-test. `swift test` läuft ohne Sandbox und kann das nicht prüfen.
set -euo pipefail
cd "$(dirname "$0")/.."
ID="io.github.convtome.selftest"
APP="$PWD/build.noindex/Conv Selbsttest.app"
T="$PWD/build.noindex/sandbox-test"
OUT="$PWD/build.noindex/sandbox-test.log"

swift build -c release --product ConvToMeApp --scratch-path .build/selftest -Xswiftc -DSELFTEST >/dev/null
BIN="$(swift build -c release --scratch-path .build/selftest --show-bin-path)"
rm -rf "$APP" "$T"
mkdir -p "$APP/Contents/MacOS" "$T"
cp "$BIN/ConvToMeApp" "$APP/Contents/MacOS/"
cp Support/ConvToMe-Info.plist "$APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$ID" "$APP/Contents/Info.plist"
plutil -replace CFBundleName -string "Conv Selbsttest" "$APP/Contents/Info.plist"
plutil -replace CFBundleDisplayName -string "Conv Selbsttest" "$APP/Contents/Info.plist"
# Ordner öffnen kann nur die Test-App; so bekommt sie eine Freigabe ohne Dialog.
plutil -insert CFBundleDocumentTypes.0.LSItemContentTypes.0 -string public.folder "$APP/Contents/Info.plist"
# Nur der JPG-Dienst, unter eigenem Namen neben dem der richtigen App.
for i in 5 4 3 2 1; do plutil -remove "NSServices.$i" "$APP/Contents/Info.plist"; done
for key in default de; do
    plutil -replace "NSServices.0.NSMenuItem.$key" -string "Conv Selbsttest JPG" "$APP/Contents/Info.plist"
done
plutil -replace NSServices.0.NSPortName -string "Conv Selbsttest" "$APP/Contents/Info.plist"
codesign --force --sign - --entitlements Support/ConvToMe.entitlements "$APP" 2>/dev/null
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREGISTER" -f "$APP"
defaults delete "$ID" folderBookmarks >/dev/null 2>&1 || true

cat > build.noindex/make-image.swift <<'S'
import AppKit
let c = CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
c.setFillColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1)
c.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
for (path, type) in [(CommandLine.arguments[1], "public.heic"), (CommandLine.arguments[2], "public.png")] {
    let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, type as CFString, 1, nil)!
    CGImageDestinationAddImage(d, c.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(d))
}
S
swift build.noindex/make-image.swift "$T/foto.heic" "$T/bild.png"
cp "$T/foto.heic" "$T/a.heic"; cp "$T/foto.heic" "$T/b.heic"; cp "$T/bild.png" "$T/b.png"
cp "$T/foto.heic" "$T/vorschau.heic"; cp "$T/foto.heic" "$T/gemerkt.heic"
: > "$T/letzte-oeffnen.txt"; : > "$T/letzte-leeren.txt"
mkdir "$T/dienst"
for i in {01..20}; do cp "$T/foto.heic" "$T/dienst/$i.heic"; done
cat > build.noindex/service.swift <<'S'
import AppKit
let name = "Conv Selbsttest"
let board = NSPasteboard.withUniqueName()
board.clearContents()
board.writeObjects(CommandLine.arguments.dropFirst().map { NSURL(fileURLWithPath: $0) })
NSUpdateDynamicServices()
let isStarted = NSPerformService(name + " JPG", board)
var hadWindow = false, isRunning = true
let end = Date() + 20
while isRunning, Date() < end {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    // Ebene 0 sind gewöhnliche Fenster, keine Menüleiste. Beim Start ist kurz ein durchsichtiges da, das niemand sieht.
    hadWindow = hadWindow || windows.contains { $0[kCGWindowOwnerName as String] as? String == name && $0[kCGWindowLayer as String] as? Int == 0
        && $0[kCGWindowAlpha as String] as? Double != 0 }
    RunLoop.current.run(until: Date() + 0.02)
    isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.convtome.selftest").isEmpty
}
print("gestartet \(isStarted), Fenster \(hadWindow), beendet \(!isRunning)")
S
print -r -- $'Name;Preis\nTee;1,50' > "$T/preise.csv"
print -r -- '[{"Name": "Tee"}]' > "$T/liste.json"
textutil -convert docx -output "$T/brief.docx" "$T/preise.csv" -format txt
print -r -- '<h1>Titel</h1><p>Text</p>' > "$T/seite.html"
print -r -- $'# Titel\n\n- [x] Punkt' > "$T/notiz.md"
cat > build.noindex/main.swift <<'S'
import Foundation
try await TestMedia.movie(URL(fileURLWithPath: CommandLine.arguments[1]))
try TestMedia.sound(URL(fileURLWithPath: CommandLine.arguments[2]))
S
swiftc -target "$(uname -m)-apple-macosx14.0" -o build.noindex/make-media build.noindex/main.swift Tests/ConvertEngineTests/TestMedia.swift
build.noindex/make-media "$T/film.mov" "$T/ton.wav"
BEFORE="$(shasum "$T"/*.*)"
BEFORE_SERVICE="$(shasum "$T"/dienst/*)"

run() { : > "$OUT"; open -n -W --stdout "$OUT" -a "$APP" "$@"; cat "$OUT"; sleep 1; }
FAILED=0
expect() { if [[ "$2" == "$3" ]]; then echo "ok: $1"; else echo "FEHLER: $1"; print -r -- "erwartet: $3"; print -r -- "erhalten: $2"; FAILED=1; fi }
trimmed() { sed 's/ *$//' | paste -sd'|' -; }

expect "HEIC ohne Freigabe und ohne Frage" "$(run "$T/foto.heic" | trimmed)" "jpg foto.jpg|png foto.png|tiff foto.tiff"
expect "Vorschaubild ohne Freigabe" "$(run "$T/vorschau.heic" | trimmed)" "VORSCHAU true"
expect "In „Zuletzt verwendet“ eintragen" "$(run "$T/gemerkt.heic" | trimmed)" "EINGETRAGEN"
expect "Nach Neustart aus „Zuletzt verwendet“, ohne Frage" "$(run "$T/letzte-oeffnen.txt" | trimmed)" "GEMERKT gemerkt.jpg"
expect "„Zuletzt verwendet“ leeren" "$(run "$T/letzte-leeren.txt" | trimmed)" "GELEERT"
expect "Geleerte Liste bleibt leer" "$(run "$T/letzte-oeffnen.txt" | trimmed)" "NICHT IN DER LISTE"
expect "PNG ohne Freigabe und ohne Frage" "$(run "$T/bild.png" | trimmed)" "jpg bild.jpg|heic bild.heic|tiff bild.tiff"
expect "JSON ohne Freigabe und ohne Frage" "$(run "$T/liste.json" | trimmed)" "csv liste.csv|md liste.md"
expect "CSV ohne Frage, nur gleiche Endung fragt" "$(run "$T/preise.csv" | trimmed)" \
    "json preise.json|md preise.md$(printf '|GEFRAGT|csv nicht gespeichert%.0s' {1..4})"
expect "DOCX ohne Freigabe und ohne Frage" "$(run "$T/brief.docx" | trimmed)" \
    "pdf brief.pdf|rtf brief.rtf|html brief.html|txt brief.txt|md brief.md"
expect "HTML ohne Freigabe und ohne Frage" "$(run "$T/seite.html" | trimmed)" \
    "pdf seite.pdf|docx seite.docx|rtf seite.rtf|txt seite.txt|md seite.md"
expect "Markdown ohne Freigabe und ohne Frage" "$(run "$T/notiz.md" | trimmed)" \
    "pdf notiz.pdf|docx notiz.docx|rtf notiz.rtf|html notiz.html|txt notiz.txt"
expect "Video ohne Freigabe, nur das zweite MP4 fragt" "$(run "$T/film.mov" | trimmed)" \
    "mp4 film.mp4|GEFRAGT|mp4 nicht gespeichert|m4a film.m4a"
expect "Ton ohne Freigabe und ohne Frage" "$(run "$T/ton.wav" | trimmed)" "m4a ton.m4a|aiff ton.aiff"
expect "Namenskonflikt fragt nach dem Ordner" "$(run "$T/foto.heic" | trimmed)" \
    "GEFRAGT|jpg nicht gespeichert|GEFRAGT|png nicht gespeichert|GEFRAGT|tiff nicht gespeichert"
expect "Batch ohne Freigabe und ohne Frage" "$(run "$T/a.heic" "$T/b.heic" | trimmed)" "a.jpg b.jpg"
expect "Batch mit Namenskonflikten fragt nur einmal" "$(run "$T/a.heic" "$T/b.heic" "$T/b.png" | trimmed)" "GEFRAGT|"
expect "Finder-Dienst mit 20 Dateien, ohne Fenster" "$(swift build.noindex/service.swift "$T"/dienst/*.heic)" \
    "gestartet true, Fenster false, beendet true"
expect "Finder-Dienst legt 20 Kopien an" "$(ls "$T/dienst" | grep -c jpg)" "20"
expect "Originale des Dienstes unverändert" "$(shasum "$T"/dienst/*.heic)" "$BEFORE_SERVICE"
expect "Ordner freigeben" "$(run "$T" | trimmed)" "ORDNER true"
expect "Freigabe gilt nach Neustart" "$(run "$T/foto.heic" | trimmed)" "jpg foto-1.jpg|png foto-1.png|tiff foto-1.tiff"
expect "Batch mit Freigabe" "$(run "$T/a.heic" "$T/b.heic" "$T/b.png" | trimmed)" "a-1.jpg b-1.jpg b-2.jpg"
expect "Originale unverändert" "$(shasum "$T"/{a.heic,b.heic,b.png,bild.png,brief.docx,film.mov,foto.heic,gemerkt.heic,letzte-leeren.txt,letzte-oeffnen.txt,liste.json,notiz.md,preise.csv,seite.html,ton.wav,vorschau.heic})" "$BEFORE"

"$LSREGISTER" -u "$APP" || true
rm -rf "$APP"
exit $FAILED
