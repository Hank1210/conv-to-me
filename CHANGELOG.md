# Changelog

All notable user-facing changes to Conv to me are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and version numbers follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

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
