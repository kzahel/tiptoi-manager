<div align="center">

<img src="store/icon.png" width="96" alt="Pen Library for tiptoi app icon">

# Pen Library for tiptoi

An independent, open-source, offline-first USB manager for tiptoi pens on **Android, iPhone, and iPad**.

<a href="https://apps.apple.com/app/pen-library-for-tiptoi/id6846843193"><img src="site/assets/badges/app-store-en.svg" height="52" alt="Download on the App Store"></a>&nbsp;&nbsp;<a href="https://play.google.com/store/apps/details?id=io.github.kzahel.tiptoimanager"><img src="site/assets/badges/google-play-en.svg" height="52" alt="Get it on Google Play"></a>

**[Website](https://kzahel.github.io/tiptoi-manager/)** · **[Deutsch](https://kzahel.github.io/tiptoi-manager/de/)** · **[Android Preview APKs](https://github.com/kzahel/tiptoi-manager/releases)** · **[Privacy](https://kzahel.github.io/tiptoi-manager/privacy/)** · **[MIT License](LICENSE)**

</div>

<p align="center">
  <img src="site/assets/screens/en-ios-02-library.png" height="360" alt="Library with book covers on iPhone">
  <img src="site/assets/screens/en-ios-04-pen.png" height="360" alt="Connected pen and storage overview on iPhone">
  <img src="site/assets/screens/en-android-03-title.png" height="360" alt="Book details on Android">
  <img src="site/assets/screens/en-ios-05-dark.png" height="360" alt="Pen Library in Dark mode on iPhone">
</p>

## Features

- **Direct USB on Android, iPhone, and iPad.** Android 8+ uses USB OTG and the
  Storage Access Framework. iOS and iPadOS 17+ use the Files picker with a USB-C
  data cable or a powered Apple Lightning to USB 3 Camera Adapter. Tested with
  fourth-generation pens. Remembered folder grants and bookmarks can reconnect
  your pen without a tap after setup.
- **Five live book catalogs and six app languages.** Browse German, French,
  Dutch, Italian, and Russian books through the read-only public index at
  `tiptoi.graehlarts.com`. Audio and covers come directly from Ravensburger.
  The app itself is available in English, German, French, Italian, Dutch, and
  Russian.
- **Per-book language switching and Play books in any language.** Switch audio
  languages on supported single-file books after verifying a local backup.
  Optional on-device GME header adaptation lets your pen play foreign-language
  audio without changing its firmware.
- **Verified transfers and offline backups.** The app checks GME headers and
  checksums, stages writes as `.part` files, and verifies the full SHA-256
  read-back before renaming without overwriting. Removing a book from a pen
  requires a verified local backup that you can restore offline.
- **A family shelf and offline flexibility.** Name your pens, browse their
  saved inventories offline, and review which missing books to add from your
  shared family selection. Keep downloads for offline use or choose
  **Transfer only**. Install standalone custom `.gme` files, explore the
  built-in read-only **Demo mode**, or switch between Light and Dark themes.
- **Private and open source.** No accounts, ads, or analytics. Pen inventories,
  selections, downloads, and backups stay on your device.

<p align="center">
  <img src="art/source/library-still-life.png" width="560" alt="Pen Library still-life illustration">
</p>

## Documentation & roadmap

- [Product plan and milestones](docs/plan.md) — Android's Compose redesign
  (M3), the iPhone and iPad launch (M4), and remaining work
- [Architecture and invariants](docs/architecture.md)
- [Topic docs index](docs/topics/README.md) — USB and iOS Files access,
  catalogs, custom books, pen storage, and store distribution
- [Decisions log](docs/decisions.md)
- [Known gaps](gaps/README.md)
- [Hardware acceptance record](docs/acceptance.md)
- [Agent instructions](AGENTS.md)

## Build and test

For Android, use JDK 17 and an Android SDK with platform 36. Run from `android/`.

```sh
./gradlew :app:testDebugUnitTest :app:lintDebug :app:assembleDebug
adb -s YOUR_PHONE install -r app/build/outputs/apk/debug/app-debug.apk
```

For iOS, run `swift test` in `ios/PenLibraryCore`. From the repository root,
run `xcodegen generate --spec ios/project.yml`, then open
`ios/PenLibraryApp.xcodeproj` to build and test the SwiftUI app in Xcode.
See the [iOS host guide](docs/topics/ios-host.md).

Run the bootstrap, localization, and store-asset checks from the repository
root with [uv](https://docs.astral.sh/uv/).

```sh
uv sync --locked
uv run --locked python scripts/references.py validate
uv run --locked python scripts/i18n.py check
uv run --locked python -m unittest discover -s scripts
uv run --locked python scripts/check_store.py
```

`repos.yaml` pins read-only upstream reference checkouts under the ignored
`references/` directory (`scripts/references.py sync` / `status`). Reference
checkouts are never build inputs or runtime dependencies.

## Independence and licensing

Project-authored code is MIT licensed. Upstream references retain their own
licenses and notices. The MIT license does not cover Ravensburger audio,
artwork, firmware, trademarks, or third-party reference code.

tiptoi is a Ravensburger trademark. This project is independent and is not
affiliated with or endorsed by Ravensburger. It does not redistribute their
book files.

Apple, App Store, and the App Store logo are trademarks of Apple Inc.
Google Play and the Google Play logo are trademarks of Google LLC.
