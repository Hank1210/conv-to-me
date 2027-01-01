# Changelog

All notable user-facing changes to Conv to me are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and version numbers follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.2.0] - 2027-01-01

### Added

- New menu "to-me Family": opens the other to-me apps on your Mac, also the ones inside Utility to me. If an app is
  missing, "Learn More" opens its page on GitHub in your browser.

## [1.1.2] - 2027-01-01

### Changed

- The floating bar with the formats is opaque and stands out more clearly from the canvas.
- The window framework now comes from [ToMeKit](https://github.com/Hank1210/to-me-kit), the package shared by the to-me
  apps. Nothing else looks or works differently.

## [1.1.1] - 2026-12-29

### Fixed

- The settings window of the new design no longer keeps the height of the previous tab, which could cut off options.

## [1.1.0] - 2026-12-29

### Added

- New window design, turned on by default: recent files in a sidebar, a preview of the file or the list of files in the
  middle, the options in an inspector on the right, and a status bar that shows the result. To go back to the previous
  design, turn off "New design" in the settings (⌘,).
- In the new design, you choose the format first (⌘1 to ⌘5) and then click the blue "Convert" button (↩). The chosen format
  is white. At first, it is the one you used last for this kind of file.
- "Start Over" (⌘N) in the new design closes the open files. The toolbar can be customized with View → Customize Toolbar.
- Recent files in the sidebar of the new design. The list is kept by macOS; "Clear List" empties it. Only files opened
  one at a time are added.
- Choose German or English in the settings, independent of the language of your Mac. The menu bar follows after a restart
  of the app.

### Changed

- In the new design, the settings are split into the tabs "General", "Saving" and "Formats".
- The window of the new design is at least 920 × 560 points in size.

### Known limits

- The new design has not been tested on macOS 14 yet. If something does not work there, turn off "New design" in the
  settings (⌘,).
- The list of recent files can be empty after an update, because every community build has a new signature.

## [1.0.0] - 2026-12-28

### Added

- Convert images (HEIC, PNG, JPG, TIFF, WebP, GIF, BMP) to JPG, PNG, HEIC or TIFF. Metadata such as the location is
  removed by default.
- Convert videos (MOV, MP4, M4V) to MP4 with H.264 or HEVC, in the original resolution or up to 1080p or 720p, or save
  only the audio as M4A. Location, device and title are removed by default.
- Convert audio (WAV, AIFF, M4A, MP3, CAF) to M4A, WAV or AIFF.
- Convert documents (DOCX, RTF, HTML, TXT, ODT, Markdown) to PDF, DOCX, RTF, HTML, TXT or Markdown.
- Convert tables between CSV and JSON, or to a Markdown table, with an option for European Excel.
- Change the text encoding and line endings of TXT and CSV files.
- Open files by drag and drop, from the clipboard or with "Open With", one or many at once.
- Finder services to convert selected files to JPG, MP4, PDF, Markdown or M4A without opening a window.
- German and English user interface.

### Known limits

- A video with several audio tracks keeps only one of them.
- Conversions started in the Finder show no progress.
