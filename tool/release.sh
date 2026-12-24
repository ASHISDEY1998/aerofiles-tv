#!/bin/bash
# Tests and builds a release. Publishes nothing: it prints the commands for that.
set -euo pipefail
cd "$(dirname "$0")/.."
stop() { echo "Stopped: $1" >&2; exit 1; }

full=$(sed -n 's/^version: *//p' pubspec.yaml)
version=${full%%+*}
tag="v$version"
[ -z "$(git status --porcelain)" ] || stop "commit your changes first"
[ -f android/key.properties ] || stop "there is no signing key, see RELEASING.md"
grep -qF "## $version" CHANGELOG.md || stop "CHANGELOG.md does not have $version"
if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then stop "$tag exists already"; fi

flutter analyze
flutter test
flutter build apk --release --split-per-abi --target-platform android-arm,android-arm64

out=build/app/outputs/flutter-apk
mkdir -p release_binaries
cp "$out/app-armeabi-v7a-release.apk" release_binaries/AeroFilesTV-armv7.apk
cp "$out/app-arm64-v8a-release.apk" release_binaries/AeroFilesTV-arm64-v8a.apk

sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}
signer=$(find "$sdk/build-tools" -name apksigner | sort -V | tail -1)
[ -n "$signer" ] || stop "apksigner was not found in $sdk"
for apk in release_binaries/*.apk; do
  certificate=$("$signer" verify --print-certs "$apk")
  case $certificate in *"CN=Android Debug"*) stop "$apk has the debug signature" ;; esac
done

# The part of the changelog about this version
awk -v v="## $version" '$0 == v {on = 1; next} /^## / {on = 0} on' CHANGELOG.md > release_binaries/notes.md
shasum -a 256 release_binaries/*.apk

kind=--latest
case $version in *-*) kind=--prerelease ;; esac
cat <<END

Ready. Try the APK on a TV, then publish:

  git tag $tag && git push origin HEAD $tag
  gh release create $tag release_binaries/*.apk --title "AeroFiles TV $version" --notes-file release_binaries/notes.md $kind
END
