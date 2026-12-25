# Contributing to AeroFiles TV

Thank you for your interest in AeroFiles TV.

## Problems and ideas

Open an [issue](https://github.com/ASHISDEY1998/aerofiles-tv/issues). Say which version you have
(Settings, Check for updates), which TV, and what you pressed. Issues are public: leave out server
addresses, usernames, passwords and private pictures.

## Changes

1. Fork the repository and make a branch from `dev`.
2. Get the packages, then check and test:

   ```bash
   flutter pub get
   flutter analyze
   flutter test
   ```

3. Open a pull request into `dev`. The maintainer reviews every pull request, and only the maintainer
   can merge.

`main` holds the stable versions, `dev` the next one. [RELEASING.md](RELEASING.md) has the rest.

## Guidelines

- `flutter analyze` stays without errors or warnings, and new behaviour comes with a test.
- Everything works with the arrows, OK and Back alone, and stays smooth on a TV with 2 GB of memory.
- No accounts, ads, analytics or tracking. A new connection to the internet needs a good reason and a
  line in [PRIVACY.md](PRIVACY.md).
- Never commit signing keys or passwords (`key.properties`, `*.jks`, `*.keystore`).
- By contributing you agree that your work is released under the [MIT licence](LICENSE).
