# Installing Conv to me Community

[Deutsche Fassung](COMMUNITY_INSTALLATION.md)

Conv to me is free and only available as a community build. It is ad hoc signed and not notarized by Apple, so macOS
shows a security warning the first time you open it.

Requirements: a Mac with Apple silicon and macOS 14 or later. Intel Macs are not supported.

## Check the download

1. From the same [GitHub release](https://github.com/Hank1210/conv-to-me/releases), download the zip file
   `Conv-to-me-<version>-Community-macOS.zip` and the `.sha256` file with the same name.
2. Open Terminal, go to the download folder and check the archive, for example for 1.2.0:

   ```sh
   cd ~/Downloads
   shasum -a 256 -c Conv-to-me-1.2.0-Community-macOS.zip.sha256
   ```

3. Terminal must report `OK`. Do not install the app if the check fails.

## Install

1. Unpack the zip file.
2. Drag "Conv to me" into the Applications folder.
3. Double-click the app. macOS blocks it the first time; the next section shows what to do.

## If macOS does not open the app

The first time you open the app, macOS usually shows this message:

> Apple could not verify "Conv to me" is free of malware that may harm your Mac or compromise your privacy.

This does not mean that malware was found. Apple has not checked the app because it is not notarized. To open it anyway:

1. Click "Done" in the message, not "Move to Trash".
2. Open System Settings → Privacy & Security and scroll down to "Security".
3. Next to the note about "Conv to me", click "Open Anyway" and confirm with your password or Touch ID.
4. If the message appears again, click "Open Anyway" there.

On macOS 14 there is a shorter way: in Applications, Control-click "Conv to me", choose "Open" and confirm with "Open"
again.

Only allow the app if you downloaded it from the project's GitHub page and the checksum matches.

## First start

The app needs no setup and no account. Drop a file on the window, choose a format and click
"Convert".

The copy is saved next to the original. If the name is already taken there, the app asks once for access to the folder,
because macOS allows other names only with your permission. Choose the suggested folder and click "Allow". It is
remembered.

After the first start, right-click a file in the Finder to find entries such as "Convert to JPG" and "Convert with Conv to
me…", depending on macOS in the menu itself or under "Services". If they are missing, turn them on in System Settings →
Keyboard → Keyboard Shortcuts → Services.

The first time you convert from the Finder, macOS asks whether Conv to me may send notifications. If you allow it, the app
tells you when the copies are ready.

## Update

There is no automatic updater. New versions are published on GitHub Releases.

1. Quit Conv to me with ⌘Q.
2. Check and unpack the new version as described above.
3. Drag "Conv to me" into Applications and replace the old app.
4. macOS may ask you to allow the app again as described under "If macOS does not open the app", because every community build has a new
   signature. For the same reason, the app may ask for access to your folders again, and the list of recent
   files may be empty.

## Uninstall

1. Quit Conv to me and move the app from Applications to the Trash.
2. To remove the app's data as well, delete this folder in the Finder:
   `~/Library/Containers/io.github.convtome.app` (the Finder may show it as "Conv to me").

Your files are not affected.

## Build it yourself

Instead of downloading the community build, you can build the app from source. See
[Building from source](README.md#building-from-source) in the README.
