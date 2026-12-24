# Third-party notices

The packages written in Dart are listed in the app under Settings, Licences. The parts below come as
finished libraries.

## mpv and FFmpeg 6.0

The video engine, libmpv.so, contains mpv and FFmpeg. It is built without the parts under the GPL
(FFmpeg with --disable-gpl --disable-nonfree --enable-version3, mpv with gpl=false). FFmpeg is
therefore under the GNU LGPL 3 or later, mpv under the GNU LGPL 2.1 or later.

- Built by: github.com/media-kit/libmpv-android-video-build, release v1.1.7, variant "default"
- Source: github.com/mpv-player/mpv and github.com/FFmpeg/FFmpeg

## libsmb2 6.1.0

Access to SMB servers, libsmb2.so. GNU LGPL 2.1 or later. It comes with the package dart_smb2 0.1.3.

- Source: github.com/sahlberg/libsmb2

## Your rights under the LGPL

These libraries are separate files inside the APK and are used unchanged. You may replace them with
your own versions: the source of the app and the way to build it are at
github.com/ASHISDEY1998/aerofiles-tv. Taking the app apart to debug such changes is allowed. The
texts of the licences are in the folder "licenses" and in the app.

## Film and series details

Names, pictures, ratings and descriptions come from Cinemeta and Metahub, which belong to the
Stremio project. IMDb is a trademark of IMDb.com, Inc. They are not part of this project's licence.
