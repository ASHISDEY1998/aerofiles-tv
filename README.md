# AeroFiles TV

Movies, series, photos and files from a home server and pendrives, for Android TV. Made for the
remote, and small enough for TVs with 2 GB of memory. The app for phones is
[AeroFiles](https://github.com/ASHISDEY1998/aerofiles).

## What it does

- Shows the films, series and photos of an SMB server or a pendrive with pictures, ratings and
  descriptions.
- Plays them with mpv. The TV's video chip decodes and draws, so 4K stays smooth.
- Copies, moves, renames and deletes files on the TV, on pendrives and on the server.
- Shows the server's temperature, CPU, RAM and storage, in the control room and, if wanted, as small
  gauges over a video. This needs [Glances](https://glances.readthedocs.io) on the server with its web
  server on port 61208.
- Installs APK files from the TV, a pendrive or the server.
- Updates itself from GitHub releases, stable or beta.

## Library folders

Point the app at a folder on the server. It sorts what it finds:

- a video by itself is a film: `Film Name (2026).mkv`
- a folder with episodes is a series: `Show/Season 1/Show S01E02.mkv`
- a folder with pictures is an album

## Build

Needs Flutter 3.44 or newer and JDK 17.

```bash
flutter pub get
flutter test
flutter build apk --release --split-per-abi --target-platform android-arm,android-arm64
```

[RELEASING.md](RELEASING.md) says how versions are numbered, signed and published.

## Known limits

- Google Play does not accept the app as it is: it targets Android 10 (API 29), because TVs have no
  settings page for access to all files, and it updates itself.
- Some TVs only allow reading NTFS pendrives. exFAT and FAT32 can be changed.

## Licence

[MIT](LICENSE). The parts it is built from have their own licences, see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). [PRIVACY.md](PRIVACY.md) and [TERMS.md](TERMS.md)
are shown in the app too.
