# Privacy policy

Last updated: 28 December 2026

## In short

AeroFiles TV has no accounts, no ads, no analytics and no tracking. The developer receives nothing
from the app.

## What stays on the TV

- The address, folder, username and password of each server you add. The passwords are encrypted with
  a key in the Android Keystore.
- If you connect Home Assistant: its address, which solar sensors you chose, and a key it gives this
  TV, encrypted in the same way. The password is not kept. Camera pictures are not saved.
- If you set up the camera window: which camera it shows and which button opens it.
- Which videos you started or finished, and where you stopped.
- Which videos were seen on a server before, to tell what is new, and titles you matched by hand.
- Posters, title details and small pictures made from videos on pendrives, until you clean the cache.

Android backups are turned off for the app, so none of this is copied to a cloud backup.

## Connections the app makes

- Your server, at the address you enter. For its temperature, CPU, RAM and storage the app also asks
  the Glances page on that server, if there is one.
- Home Assistant, only if you connect it, at the address you enter: for camera pictures, live video and
  the solar readings. To find these, the app reads the list of everything this login can see there.
- Cinemeta (v3-cinemeta.strem.io) and Metahub (metahub.space), for pictures, ratings and
  descriptions. They receive the names of your films and series as the app reads them from file and
  folder names. From a pendrive they only receive names with a year or with numbered episodes, so that
  names of private videos stay on the TV. When you use Fix details, they receive the name you search
  for. What you type on the Search tab stays on the TV. They do not receive the files, your photos or your login.
- GitHub (api.github.com and github.com), to look for new versions when the app opens and to download
  them.

As with every website, these services can see your internet address. Their own privacy policies
apply to them.

## Permissions

- Storage: to show and manage files on the TV and on pendrives.
- Install packages: to install APK files you choose, and updates. Android asks you each time.
- Internet: for the connections above.
- Display over other apps, only if you turn it on: for the camera window. Nothing else is shown there.
- Accessibility, only if you turn it on: for the button that opens the camera window, since Android
  has no other way to notice it in other apps. The app then sees which buttons of the remote are
  pressed, and uses this only to recognise the one you chose. It keeps no record of the others, sends
  nothing, and cannot read the screen. It does not get text that you type with the keyboard on the
  screen.

## Questions

Open an issue at github.com/ASHISDEY1998/aerofiles-tv.
