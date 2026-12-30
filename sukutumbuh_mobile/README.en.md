# sukutumbuh_mobile

[Bahasa Indonesia](README.md) | English

SukuTumbuh Flutter app for Android.

## Prerequisites

- Flutter `3.41.9` (see `pubspec.yaml` for the SDK constraint and dependencies).
- Android SDK plus an Android device or emulator to build an APK.
- Firebase is already configured in the repo (`firebase_options.dart`, `android/app/google-services.json`).

## Running

```sh
flutter pub get
flutter run
```

To point the app at a different backend, use `--dart-define` **without a trailing `/`**:

```sh
flutter run --dart-define=API_BASE_URL=https://suku-tumbuh.vercel.app
```

`API_BASE_URL` is read in `lib/core/network/dio_client.dart`. When omitted, it defaults to `https://suku-tumbuh.vercel.app`. Do not add a trailing `/` because endpoint URLs are appended directly to `baseUrl`.

## Tests and analysis

```sh
flutter test
flutter analyze
```

## Release signing

A release build requires `android/key.properties` (ignored by Git). Fill it with the **dummy example values** below as a template, then replace them with your own key:

```properties
storeFile=C:/keystore/sukutumbuh.jks
storePassword=dummy_store_password
keyAlias=dummy_key_alias
keyPassword=dummy_key_password
```

- `storeFile` is resolved from `sukutumbuh_mobile/android/app/` when a relative path is used; the example above uses an absolute path outside the repo.
- Keep the `.jks` file **outside the repo** (`.gitignore` ignores `key.properties`, `*.keystore`, and `*.jks`) and **back it up**. If the file or its passwords are lost, update APKs cannot be signed with the same key as the already installed app.
- Debug, tests, and `flutter run` work without `key.properties`; signing validation only runs for `*Release` tasks.

## Creating a release

1. Bump `version: X.Y.Z+N` in `pubspec.yaml`. **Both parts must increase**: `X.Y.Z` (`versionName`) and `N` (`versionCode`). Commit and push this change to `master` first.
2. From that updated `master`, make sure `android/key.properties` and the `.jks` file are available, then build the APK:

   ```sh
   flutter build apk --release
   ```

3. Rename `build/app/outputs/flutter-apk/app-release.apk` to `sukutumbuh-X.Y.Z.apk`.
4. From branch `master`, create a GitHub Release tagged `vX.Y.Z`, upload the APK, and **do not mark it as a pre-release** (the app reads `/releases/latest`, so pre-releases are not detected).

## In-app update notes

- The GitHub release notes (body) appear in the `Pembaruan tersedia` (Update available) dialog before downloading; if empty, `Perbaikan dan peningkatan.` (Bug fixes and improvements.) is shown.
- Adding `[FORCE]` to the release notes makes the update mandatory: `Nanti Saja` (Not now) is hidden, Back cannot close the dialog, and the `[FORCE]` tag is stripped from the displayed text.
- `[FORCE]` is **only read from the latest release** (`/releases/latest`), not from older releases.
- Changes to a release (including notes or the `[FORCE]` marker) may take about 1 minute to become visible to the app.

## Installation warning during development

`flutter install` may uninstall the existing app first, losing local data on the device. Use `-r` to keep the data:

```sh
adb install -r build/app/outputs/flutter-apk/app-release.apk
```
