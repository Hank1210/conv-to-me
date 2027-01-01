# Conv to me

<p align="center">
  <img src="https://github.com/Hank1210/conv-to-me/releases/download/v1.0.0/Conv-to-me-icon.png" width="160" alt="Conv to me app icon">
</p>

<p align="center"><strong>Drop. Convert. Done.</strong></p>

A native macOS app that does one thing: it converts files from one format to another. Images, videos, audio, documents,
tables and Markdown.

The app needs no account and no subscription, and it does not connect to the internet. Your original files are never
changed.

Conv to me is the sister app of [Paper to me](https://github.com/Hank1210/paper-to-me),
[PDF to me](https://github.com/Hank1210/pdf-to-me) and [Pic to me](https://github.com/Hank1210/pic-to-me).

## Features

### What it converts

| Kind | From | To |
| --- | --- | --- |
| Images | HEIC, PNG, JPG, TIFF, WebP, GIF (first frame), BMP | JPG, PNG, HEIC, TIFF |
| Videos | MOV, MP4, M4V | MP4 (H.264), MP4 (HEVC), M4A (audio only) |
| Audio | WAV, AIFF, M4A, MP3, CAF | M4A, WAV, AIFF |
| Documents | DOCX, RTF, HTML, TXT, ODT, Markdown | PDF, DOCX, RTF, HTML, TXT, Markdown |
| Tables | CSV, JSON | JSON, CSV, Markdown table |
| Text encoding | TXT, CSV | UTF-8, UTF-16, Windows-1252, ISO-8859-1 |

### How it works

- **Two clicks.** Drop a file on the window, press ⌘V or use "Open With". Choose a format and click "Convert" (↩). The copy
  is saved next to the original.

- **Many files at once.** Drop several files and convert them all to one format. A damaged file does not stop the
  others.

- **Only what matters.** Image quality, video resolution, audio bit rate, page size and a few more options. The app
  remembers them.

- **Location removed.** By default, converted images and videos do not contain the place where they were taken.

- **Markdown in both directions.** Headings, lists, links, tables and code survive the way from Word to Markdown and back.

### In the Finder

Right-click files and choose "Convert to JPG", "Convert to MP4", "Convert to PDF", "Convert to Markdown" or "Convert to
M4A". The copies appear next to the originals without opening a window. "Convert with Conv to me…" opens the files in
the app. Depending on macOS, the entries are in the menu itself or under "Services".

If the entries are missing, turn them on in System Settings → Keyboard → Keyboard Shortcuts → Services.

### Safe by design

- **Originals stay as they are.** The app only reads them.

- **Nothing is overwritten.** If a name is taken, the copy gets a number, for example `photo-1.jpg`.

### The window

- **One window.** Recent files on the left, your file in the middle, the options on the right. Both sides can be hidden.

- **Your toolbar.** Choose View → Customize Toolbar to move or remove buttons.

- **Previous design.** If you prefer the old window, turn off "New design" in the settings (⌘,).

### Languages

German and English user interface. The app follows the language of your Mac; you can choose the other language in the
settings (⌘,).

## Good to know

- A video with several audio tracks keeps only one of them.
- Converting an H.264 video to MP4 (H.264) in the original resolution copies it without loss; the file does not get smaller.
- Copy-protected videos cannot be converted.
- Documents keep their structure, not their exact layout. Converting PDF files is not supported.

## Requirements

- A Mac with Apple silicon and macOS 14 or later. Intel Macs are not supported.

## Installation

Conv to me is only available as a free community build. It is not notarized by Apple and not available in the App
Store.

1. Download `Conv-to-me-<version>-Community-macOS.zip` and the matching `.sha256` file from
   [GitHub Releases](https://github.com/Hank1210/conv-to-me/releases).
2. Check the download in Terminal, in the folder that contains both files:

   ```sh
   shasum -a 256 -c Conv-to-me-<version>-Community-macOS.zip.sha256
   ```

   Terminal must report `OK`. Do not install the app if the check fails.
3. Unpack the zip and move "Conv to me" into Applications.
4. Open the app. macOS blocks it the first time; see [If macOS does not open the app](#if-macos-does-not-open-the-app).

### If macOS does not open the app

The first time you open the app, macOS usually shows this message:

> Apple could not verify "Conv to me" is free of malware that may harm your Mac or compromise your privacy.

This does not mean that malware was found. Apple has not checked the app because it is not notarized. To open it anyway:

1. Click "Done" in the message, not "Move to Trash".
2. Open System Settings → Privacy & Security and scroll down to "Security".
3. Next to the note about "Conv to me", click "Open Anyway" and confirm with your password or Touch ID.
4. If the message appears again, click "Open Anyway" there.

German instructions / Deutsche Anleitung: [COMMUNITY_INSTALLATION.md](COMMUNITY_INSTALLATION.md#wenn-macos-die-app-nicht-öffnet).

Step-by-step instructions, including updating and uninstalling, are in
[COMMUNITY_INSTALLATION_EN.md](COMMUNITY_INSTALLATION_EN.md) (German: [COMMUNITY_INSTALLATION.md](COMMUNITY_INSTALLATION.md)).

There is no automatic updater. New versions are published on GitHub Releases; changes are listed in
[CHANGELOG.md](CHANGELOG.md).

## Privacy and security

- **No network connections.** The app runs in the macOS sandbox without permission to use the network.

- **Only where you allow.** The app can save a copy next to a file you open. If the name is taken, it asks once for
  access to the folder.

- **What is stored.** The app keeps your settings and the folders you allowed. It writes no log. Temporary files are
  deleted after each conversion. Notifications of finished Finder conversions contain the names and paths of the
  copies. macOS keeps the list of recently opened files for the app; "Clear List" in the sidebar empties it.

## Building from source

The project is a Swift package without an Xcode project. It requires Xcode and a Mac with Apple silicon. It
depends on [ToMeKit](https://github.com/Hank1210/to-me-kit), the shared window framework of the to-me apps, and on Apple's
swift-markdown; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

```sh
swift test
./build-app.sh
open "build/Conv to me.app"
```

`./Scripts/make-release.sh` runs the tests, builds the app and creates the release zip file with its `.sha256` file
in `build/`.

| Path | Contents |
| --- | --- |
| `Sources/ConvertEngine/` | Conversion logic without user interface, one converter per kind of file |
| `Sources/ConvToMeApp/` | User interface, saving in the sandbox and Finder services |
| `Scripts/make-icon.swift` | Draws the app icon during the build |
| `Scripts/test-sandbox.sh` | Tests saving and the Finder service in the real app sandbox |
| `Scripts/make-release.sh` | Creates the release zip file and its checksum |

## Contributing

Issues and pull requests are welcome. Please keep the logic in `ConvertEngine` with tests, and never attach private
files.

## License

[MIT](LICENSE)
