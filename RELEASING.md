# Releasing

## Versions

`MAJOR.MINOR.PATCH+BUILD`, or `MAJOR.MINOR.PATCH-beta.N+BUILD` for a beta, in `pubspec.yaml`.

- MAJOR: a redesign. MINOR: new features. PATCH: only fixes.
- BUILD goes up by one with every release, beta or not. Android refuses to go back.

The tag is the version without the build: `v1.0.0-beta.1`.

## Channels

| Branch | GitHub release | Who gets it |
| --- | --- | --- |
| `main` | normal | everybody |
| `dev` | pre-release | only with Settings, Beta versions turned on |

## Signing key, once

Android only installs an update that is signed with the same key as the version before. Without a key
of its own the app is signed with this computer's debug key, which must never be published.

1. Create the key. Choose the password yourself, and keep it in a password manager:

   ```bash
   keytool -genkeypair -v -keystore ~/aerofiles-tv.jks -alias aerofiles-tv -keyalg RSA -keysize 4096 -validity 10000
   ```

2. Create `android/key.properties`. Git ignores it:

   ```properties
   storeFile=/Users/you/aerofiles-tv.jks
   storePassword=...
   keyAlias=aerofiles-tv
   keyPassword=...
   ```

3. Keep a copy of the key somewhere else too. If it is lost, nobody can update any more.

A TV with a debug version needs the app uninstalled once before the first signed version.

## Each release

1. Raise the version in `pubspec.yaml` and add it to `CHANGELOG.md`.
2. If libmpv, dart_smb2 or a service changed, update `THIRD_PARTY_NOTICES.md` and `PRIVACY.md`.
3. Commit, then run `tool/release.sh`. It tests, builds, checks the signature and puts the APKs into
   `release_binaries/`. It publishes nothing.
4. Try the APK on a TV.
5. Run the commands that the script printed.

The app finds its update by the file names `AeroFilesTV-armv7.apk` and `AeroFilesTV-arm64-v8a.apk`,
and checks the download against the SHA-256 that GitHub gives. Do not rename the files.
