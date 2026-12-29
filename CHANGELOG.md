# Changelog

Newest first. Versions follow [Semantic Versioning](https://semver.org).

## 1.6.0

- A camera of Home Assistant in the corner of the screen, over other apps too. One button of the
  remote, which you choose, opens it for a minute and closes it. Off until you set it up: Settings,
  Cameras and solar, Camera window and button.
- Android asks for two permissions for this. The app sees which buttons are pressed, only to
  recognise yours, and cannot read the screen.
- The control room lists the cameras without pictures, which could be minutes old. A camera runs only
  while you watch it, so the server has less to do.

## 1.5.0

- Settings for the player, for all videos: Settings, then Player. The most used are in the player too.
- Picture: seven shapes, a refresh rate that fits the film, and a choice of decoder.
- Sound: a delay for soundbars, louder sound for quiet videos, and surround sound sent on as it is.
- Subtitles: colour, background, position, and a language to start with.
- Playback: sleep timer, repeat one or all, intros skipped by themselves where the file marks them,
  the length of a jump, and the usual speed.
- Video information: resolution, format, decoder, sound and more.

## 1.4.0

- Cameras and solar panels from Home Assistant in the control room. Connect it there or in the
  settings; without it nothing changes.
- Cameras: pictures that renew themselves, and OK for live video. Left and right change the camera.
- Solar: power now, today and this month. When the inverter sends nothing, the app says since when,
  and shows no 0.
- The app only reads from Home Assistant. It keeps a key for this TV, encrypted, and no password.

## 1.3.1

- Opening another video right after Back works, and no longer blames the server.
- The next episode never gets the position of the one before, however quickly Next is pressed.
- When the last video ends while a panel is open, the player closes and not only the panel.
- A paused video lets the TV go to sleep. A slideshow keeps it awake.
- Posters that could not be loaded are tried again.
- Gauges no longer freeze when the server stops answering.
- Checking for updates gives up on a bad connection, and names the internet and not the server.
- The home page and a pendrive's gallery keep each other's film details.

## 1.3.0

- New videos on the server show up by themselves, in the new row Recently added.
- Search for films, series, episodes and albums, on its own tab.
- Fix details on the page of a film or series: choose the right title when the poster is wrong or
  missing, or show no online details.
- Continue watching also shows unfinished videos of a pendrive while it is plugged in.
- Several servers: add, switch, edit and delete them under Settings, Server. The saved one stays.
- The top bar has the sections on the left, and Search, Refresh and Settings as icons on the right.
  Refresh can be reached with the remote now.
- A gauge no longer goes empty when the server misses one answer.

## 1.2.0

- A pendrive opens as a gallery with its movies, series and photos. Its files are on the last tab.
- Camera clips and folders with holiday photos and videos are shown as albums, not as films.
- Videos on a pendrive show a picture from the video. Only films with a year in their name and series
  with numbered episodes are looked up online.

## 1.1.0

- Control room: the server's temperature, CPU, RAM and storage. Needs Glances on the server.
- Settings, Server status in the player: small gauges over videos, for server videos only or all the
  time. Each gauge can be turned on and off.

## 1.0.0

The first stable version. New since 1.0.0-beta.1:

- Smooth motion with the remote: the chosen picture grows, lists glide, backgrounds dissolve, and
  pages and player controls come in softly. Off where the TV is set to remove animations.
- New player: a time bar to move on, round buttons, an episode list with pictures, sound and
  subtitles in a side panel, subtitle size and timing, and speed.
- "Skip intro" for files with named chapters, and a card for the next episode near the end.
- Pausing shows what is being watched. The languages chosen are used for the next video too.
- Edit or delete the saved server under Settings, Server.
- Leaving the server screen no longer loses what was typed.
- A beta version now has Beta versions turned on by itself.

## 1.0.0-beta.1

- Film and series library with pictures, IMDb ratings, descriptions, seasons and "Continue watching".
- Tabs that switch as the remote moves over them: Home, Movies, Series, Photos, Folders, Control
  room and Settings.
- Player with the TV's video chip, subtitles, sound tracks, next episode and resume.
- File manager for the TV, pendrives and SMB servers.
- Installs APK files.
- Settings with update check, beta versions, cache cleaning, privacy policy, terms and licences.
