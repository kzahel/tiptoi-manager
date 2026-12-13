# Pen Library for tiptoi

An independent, open-source, offline-first Android manager for tiptoi pens:
inspect what is on a pen over USB, browse and download books without an
account, manage space safely with verified backups, and keep a family's pens in
sync.

**[Available on Google Play](https://play.google.com/store/apps/details?id=io.github.kzahel.tiptoimanager).**
Automated [preview APKs](https://github.com/kzahel/tiptoi-manager/releases) are
published from `main` using a dedicated signing key and the separate package ID
`io.github.kzahel.tiptoimanager.debug`.

The app offers an English, German, French, Italian, Dutch and Russian interface (matching all five live book catalogs plus English).
The live publisher catalog and its audio are German. Open **More → Demo mode**
to explore the read-only sample library. See the
[German setup guide](https://kzahel.github.io/tiptoi-manager/de/) and
[acceptance record](docs/acceptance.md).

## Motivation

Adding a book to a tiptoi pen should be as simple as plugging it into your
phone and tapping OK—not spending hours fighting charging-station Wi-Fi,
installing a desktop manager, or manually shuffling files between a mobile
browser and a file manager.

Fourth-generation tiptoi pens expose standard USB mass storage, and standard
book files are downloadable from Ravensburger without a personal account. Pen
Library keeps your data on your phone and has no accounts or analytics.

## Features

- **Guided USB connection:** plug-in / folder-access / ready wizard using
  Android's Storage Access Framework (no root or all-files permission), with
  remembered folder grants and serial-based pen recognition.
- **Safe, non-overwriting transfers:** downloads verify GME headers, size, and
  trailing checksums; USB installs stage temporary `.part` files, check full
  read-back SHA-256, and never overwrite existing filenames.
- **Verified removal & offline restore:** removing a book from a pen saves and
  verifies a local phone backup first so titles can be restored offline later.
- **Book catalog & covers:** direct Ravensburger CSV + publisher metadata and
  cached covers, with graceful fallbacks when publisher metadata is absent or
  ambiguous.
- **Multi-pen profiles & selections:** local nicknames, saved last-observed
  inventories when offline, shared family selections, per-pen additions, and
  reviewed additive synchronization.
- **Phone storage controls & custom `.gme` installs:** keep downloads for
  offline reuse or use transfer-only mode, clean up phone audio selectively, or
  install standalone custom `.gme` files (see [custom books](docs/topics/custom-books.md)
  and [Moon Base](examples/moon-base/README.md)).

## Documentation & roadmap

- [Product plan and active milestones](docs/plan.md) — roadmap for hardening &
  virtual-USB testing (M1), interactive UX mocks (M2), Jetpack Compose + dark
  mode + covers + DE/FR/IT/EN (M3), and iOS (M4)
- [Architecture and invariants](docs/architecture.md)
- [Topic docs index](docs/topics/README.md) — USB connection, navigation,
  book metadata, cleanup, phone storage, multi-pen, custom books, protocol
  research, device smoke tests, CI distribution, and Play publication
- [Decisions log](docs/decisions.md)
- [Known gaps](gaps/README.md)
- [Hardware acceptance record](docs/acceptance.md)
- [Agent instructions](AGENTS.md)

## Build and test

Use JDK 17 and an Android SDK with platform 36. From `android/`:

```sh
./gradlew :app:testDebugUnitTest :app:lintDebug :app:assembleDebug
adb -s YOUR_PHONE install -r app/build/outputs/apk/debug/app-debug.apk
```

Bootstrap, localization, and store-asset checks from the repository root (using
[uv](https://docs.astral.sh/uv/) with `pyproject.toml` and `uv.lock`):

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
