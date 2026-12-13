# Opt-in USB smoke runner

`UsbSmokeInstrumentation` is in the separate Android test APK, not the manager
APK. It invokes the real application's storage, catalog, cache and install
operations. For physical-pen modes, grant the pen folder normally through the manager first and explicitly select the
authorized phone.

Build and install matching app/test APKs with the same signing configuration:

```sh
cd android
./gradlew :app:assembleDebug :app:assembleDebugAndroidTest
adb -s YOUR_PHONE install -r app/build/outputs/apk/debug/app-debug.apk
adb -s YOUR_PHONE install -r app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
```

## Virtual USB SAF on an emulator

Use the matching debug and Android test APKs on an Android 35 or 36 emulator:

```sh
adb -s YOUR_EMULATOR shell am instrument -w -r -e virtualUsbSuite true \
  io.github.kzahel.tiptoimanager.debug.test/io.github.kzahel.tiptoimanager.UsbSmokeInstrumentation
```

The suite uses synthetic pen headers and GME data in the debug app's private
cache. It exercises Android's document queries, file descriptors, free-space
and capacity reporting, bounded read-only download-log handling, verified
transfers, backups, profiles, and provider faults. It also
uses synthetic queue work to verify that the foreground service runs after
moving the activity to the background, then stops after cancellation and queue
drain. The notification action must open the Compose Transfers sheet on a
cold launch and reopen it in the running activity after Back dismisses it.
The suite reads the Cancel button and waiting count through the accessibility
tree. It cleans up its fixtures after every run. No folder grant or catalog
download is required. Preview and release CI run `-e demoReadOnly true`, `-e virtualUsbSuite true`,
and the full `AndroidJUnitRunner` Compose UI + cover-override instrumentation
suite on an API 35 emulator and require `INSTRUMENTATION_CODE: -1` (plus JUnit
`OK (N tests)` with no failures for `AndroidJUnitRunner`). Release manifest checks keep
the debug provider out of the production app.

These runs verify the SAF adapter and storage safety paths on Android using an
in-process debug provider; cross-process Binder/permission transport, USB
enumeration, cable and adapter compatibility, system picker grants for real
pens, and playback require separate acceptance.

## Compose UI tests

The same test APK also declares `androidx.test.runner.AndroidJUnitRunner` for
JUnit and Compose UI tests; `UsbSmokeInstrumentation` stays the Gradle default,
so the commands above are unchanged. Use Android 13 or newer for the
per-app language tests:

```sh
adb -s YOUR_EMULATOR shell am instrument -w -r \
  -e package io.github.kzahel.tiptoimanager.ui \
  io.github.kzahel.tiptoimanager.debug.test/androidx.test.runner.AndroidJUnitRunner
```

`-e package` runs every Compose class (`ComposeShellTest`, `PenScreensTest`,
`LibraryScreensTest`, `AppFlowTest`, `MainActivityDemoFlowTest`,
`VirtualPenLanguageSwitchE2eTest`, and the `ComposeE2eTest.kt` classes below);
`-e class` selects individual ones.

The M3 Compose suite returns `OK (123 tests)` and
`INSTRUMENTATION_CODE: -1`. Component tests render Pen, Library / Title Details,
Sync Review, More and Help & about in Light and Dark with synthetic state.
`MainActivityDemoFlowTest` (in `AppFlowTest.kt`) launches the real activity,
enters the read-only demo and walks Pen → Library → Title Details → More →
Help & about. It closes File Details with Done and uses Android Back for
route navigation and the licenses sheet.
`ComposeE2eTest.kt` (M3 Slice 7) adds three classes:

- `ComposeLocaleE2eTest` runs once per UI language (`en`, `de`, `fr`, `it`). Its
  `AppLocaleRule` sets the app locale through Android 13+ per-app locales (the
  same API as More › App language) before the activity starts and restores it
  afterwards. It renders Pen Home with the tab bar, the first-run card and the
  Connect wizard's Allow step, Library Grid and List, Title Details, More and
  Help & about, and checks verbatim tab labels and that key copy is not the
  English fallback. It also formats every string and plural resource (several
  quantities) with arguments derived from the English placeholders, so a
  missing resource or a broken placeholder fails the test.
- `ComposeLargeFontE2eTest` renders at 150% font scale inside a 320dp-wide frame
  in Light/English, Dark/English, Light/German, Dark/French and Dark/Italian. Each
  primary action (Pen Home's waiting install, storage glance, Rename, tabs; the
  first-run Connect and Allow-step buttons; Library refresh, language pill, `+`
  and cards in Grid and List; Put on pen and File details; More's settings and
  Help) must sit inside the frame, be fully visible after scrolling, keep a 48dp
  touch target (40dp drawn for Material icon buttons), and respond to a click.
- `MainActivityE2eTest` launches the real activity in English in the read-only
  demo, toggles Library Grid → List → Grid, and verifies that Put on pen,
  Remove… and the Pen Home batch install show the demo notice without queuing
  work. It switches Appearance to Dark, toggles French in Catalog languages,
  changes App language to Italiano (recreating the activity on More) and back
  to English, and opens Help & about. It restores the theme, catalog languages,
  app locale and demo state afterwards.

Run `io.github.kzahel.tiptoimanager.CoverOverridesAndroidTest` with the same
runner to check all eight EXIF orientations and metadata stripping using
generated photos in the emulator's app-private cache.
Omit the package filter to run all 124 JUnit instrumentation tests together.

## Physical pens

Read-only inventory by default (no network or pen writes):

```sh
adb -s YOUR_PHONE shell am instrument -w -r \
  io.github.kzahel.tiptoimanager.debug.test/io.github.kzahel.tiptoimanager.UsbSmokeInstrumentation
```

An explicitly authorized standard-book test can add these arguments before the
instrumentation component:

```text
-e refreshCatalog true -e downloadProductId PRODUCT_ID -e installProductId PRODUCT_ID
```

Omit `installProductId` for a download-only test. The runner refuses installs
without an identical download selection, ambiguous multi-file product IDs and
existing destination filenames. For an install, it checks the final file's
complete GME integrity and SHA-256, then compares the prior inventory's names,
sizes and IDs. This is not a full hash comparison of all existing content.

Success is `INSTRUMENTATION_CODE: -1` and a passed stream message. Failure is
code `0`; ADB's process exit status alone is not the acceptance result. Output
contains counts, so retain raw results privately. This runner proves real
storage operations, not every UI interaction, playback or hot-unplug recovery.

To verify a file installed through the Android picker, pass
`-e verifyGmeFilename FILENAME -e verifyGmeSha256 EXPECTED_SHA256`. The runner
reads that finalized GME from the pen and checks its checksum and full SHA-256
without making any pen writes.

For metadata without requiring an attached pen, pass `-e metadataProductId ID`.
It refreshes the catalog, verifies an unambiguous audio-file match, reads a
publisher-confirmed ISBN and decodes cached thumbnail/detail artwork. A
subsequent `-e metadataProductId ID -e metadataCachedOnly true` run uses only
local catalog, page details and image files and makes no metadata requests.
These modes do not download or install audio files.

To test manual removal without selecting a real installed book, pass
`-e removalFixtureProductId ID` for an unambiguous, already-cached product. This
mode makes no download requests. It installs a uniquely named disposable copy,
uses the app's removal action, reloads the persisted backup, restores and hashes
the copy, checks refusal to overwrite, and cleans up only that unique fixture.
It compares the original inventory's filenames, sizes and IDs after removal and
cleanup. This is an opt-in pen-write test, never automatic cleanup of real books.

`-e cacheFixtureProductId ID` exercises retention using an already-cached,
unambiguous source product. It temporarily selects Transfer only, installs a
uniquely named/keyed cached copy and checks source deletion after read-back,
then downloads and installs a new disposable copy and checks temporary cleanup.
Phone deletion/clear scopes are exercised in separate fixture directories.
It restores the prior retention preference and compares original phone/pen
inventories; real originals are not selected for cleanup. This mode makes a
publisher audio request. Download-only smoke mode requires Keep downloads.

`-e profilesReadOnly true` checks that the connected pen's serial parses, rescan
recognizes the same local UUID, and a fresh profile-store instance reloads the
saved inventory. It writes profile state on the phone, not the pen.

`-e profilesFixtureProductId ID` requires an already-cached unambiguous source
and an empty selection for the connected pen. It creates a synthetic offline
profile sharing the same tree URI, checks that install/sync cannot write through
that profile, then syncs a uniquely named disposable copy through a reviewed
plan for the actual pen. It verifies read-back and shared-cache retention,
cleans up only its own file/profile/selection and restores retention. Existing
family selections and original audio are not selected for cleanup.
