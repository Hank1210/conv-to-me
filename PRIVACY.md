# Privacy

Conv to me works entirely on your Mac. It has no account, no analytics, no advertising, no telemetry and no server
operated by the developers.

## No network connections

The app does not connect to the internet. It runs in the macOS sandbox without permission to use the network. It does
not check for updates and does not send crash reports.

If a web page or Markdown file refers to images on the internet, the app does not load them. When you convert Markdown
to HTML, such links stay in the new file, and your browser can load the images when you open it.

The "to-me Family" menu looks for the other to-me apps only on your Mac. If one is missing, "Learn More" opens its page on
GitHub in your default browser, and only when you click it.

## Your files

- **Only what you open.** The app can read only the files you open in it or pass to it from the Finder. To save where it
  has no access yet, it asks for the folder once and remembers it.
- **The original is never changed.** Each conversion creates a new file.
- **Temporary files.** Each conversion works in a temporary folder, which is deleted when the conversion ends. If the
  app crashes, the folder can remain until macOS cleans it up.
- **Pasted text and images.** What you paste is stored as a temporary file. It is deleted when you open something else
  or start over. If you quit the app before that, it can remain in the sandbox folder.

## Metadata

Photos and videos can contain the place where they were taken, the device and other details.

- **Images.** By default, the place, date, camera and descriptions are removed.
- **Videos.** By default, the place, the device and the title are removed. **The recording date stays.**
- **Audio.** Title, artist, album, composer and cover are kept in M4A files. The place and the device are never copied.

You can turn off "Remove metadata" for images and videos. For documents, the app does not search the text for personal
details; what is in the original can also be in the copy.

## Notifications

When a conversion started from the Finder is finished, the app can show a notification. It contains the name of the new
file, and in the background the paths of up to 100 files, so that a click can show them. macOS keeps notifications until
you remove them. You can turn them off in the settings.

## Data stored on your Mac

The app stores its data in its own sandbox folder, `~/Library/Containers/io.github.convtome.app/`.

| What | Where | Contents |
| --- | --- | --- |
| Settings | managed by macOS, in the sandbox folder | Options for each kind of file, the last format you chose, the folders you allowed or chose, and the language and design. |
| Temporary files | `Data/tmp/` in the sandbox folder | Files of a running conversion and pasted text or images, as described above. |
| Recently opened files | managed by macOS | The files shown under "Recent" in the sidebar. "Clear List" empties it. |

The app writes no log. You can delete the sandbox folder while the app is not running; your settings are then lost.

## Reporting a problem

Never attach personal files to a public issue. Photos and videos can contain the place where they were taken.
