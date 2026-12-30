# Changelog

Versions follow [semantic versioning](https://semver.org/). Each release tag needs a matching
section here, which becomes the release notes.

## 0.1.0

First release: record a side of vinyl, split it into tracks on the waveform, tag them, and export
lossless FLAC files. For macOS 14 or later, on Apple silicon and Intel.

- **Record** to a lossless FLAC master at 44.1, 48, 96 or 192 kHz and 16 or 24 bits, with level
  meters and a clip warning. Recording stops with an error, keeping what's captured so far, if the
  input stops delivering audio or the disk is nearly full.
- **Split** a side into tracks with markers that snap to zero crossings, placed by hand or suggested
  from the silences.
- **Tag** each track and the album, with cover art, or look the album up on MusicBrainz and the
  Cover Art Archive.
- **Export** one tagged FLAC file per track, with an adjustable fade at the cuts and optional click
  removal.
- **Projects** keep every full-side recording, so you can split or tag again without playing the
  record again.

Known problem: choosing an input other than the Mac's default may record nothing, in which case
Runout stops with an error after about two seconds. If that happens, make your interface the default
in System Settings → Sound → Input.
