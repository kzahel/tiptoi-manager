# Play publication

Brand: Pen Library; store title: Pen Library for tiptoi. Package:
`io.github.kzahel.tiptoimanager`. The `.debug` preview remains a separate app.
The release is a free, independent USB utility for parents/adults, with no ads,
accounts, purchases or backend. Do not claim Ravensburger endorsement.

## First public release

Production 0.1.0 (102) was submitted on 1 November 2026. The package and
localized listing are publicly available on [Google Play](https://play.google.com/store/apps/details?id=io.github.kzahel.tiptoimanager).
The original [CI candidate and source receipt](https://github.com/kzahel/tiptoi-manager/releases/tag/v0.1.0-rc102)
record the submitted bundle and its checksum. Play App Signing uses a dedicated
Google-managed app-signing key.

## USB setup and listing update — 26 November 2026

Play accepted 0.2.0 (104) to internal testing and accepted the production
submission of the same bundle. The production edit included the text, feature
graphics and four ordered phone screenshots for each of English, German and
French. Google Play review and public delivery follow the API submission.

- [Signed candidate, exact listing and emulator evidence](https://github.com/kzahel/tiptoi-manager/releases/tag/v0.2.0-rc104)
- [Internal upload](https://github.com/kzahel/tiptoi-manager/actions/runs/45869151952)
- [Production and listing submission](https://github.com/kzahel/tiptoi-manager/actions/runs/45870140439)
- [German setup guide](https://kzahel.github.io/tiptoi-manager/de/)

## Farm USB icon update — 26 November 2026

Google Play accepted 0.2.1 (106) on the internal track and accepted the
production submission of the same bundle with the shared Farm USB store icon.
The Play upload verified the icon digest. The signed candidate installed and
launched on the Android 15 emulator. The Farm USB design was also observed in
the emulator launcher in color and with themed icons enabled.

- [Signed candidate and asset receipt](https://github.com/kzahel/tiptoi-manager/releases/tag/v0.2.1-rc106)
- [Internal upload and release checks](https://github.com/kzahel/tiptoi-manager/actions/runs/45880598065)
- [Production and icon submission](https://github.com/kzahel/tiptoi-manager/actions/runs/45881855639)

## Unified multilingual Library and Book details — 14 December 2026

Google Play accepted 0.5.1 (112) on the internal track and accepted the
production submission of the same bundle (status `completed`, 100% rollout,
edit `05937173595951263412`) with updated English, German and French release
notes (`listingsChanged: []`). The release unifies switched 1-to-1 book
language variants into a single Library entry badged with the installed
language (opening that edition directly), adds a swipeable per-language cover
carousel in Book details, adds accent-folded search across all language
editions on Library and Pen Home, and settles stale `system/download.log` tap
prompts when a playable edition is already on the pen. Evidence is JVM unit
tests plus the CI emulator demo, virtual-USB SAF, and Compose UI
instrumentation suites; no new physical-pen run. Submitted 14 December 2026 at
19:01 UTC; `play_status.py` at 19:20 UTC reported `status: "pending"` with
`liveVersion: "0.5.0"` (`updatedOn: "Dec 13, 2026"`).

- [Signed candidate and emulator evidence](https://github.com/kzahel/tiptoi-manager/releases/tag/v0.5.1-rc112)
- [Internal upload and release checks](https://github.com/kzahel/tiptoi-manager/actions/runs/49362703817)
- [Production submission](https://github.com/kzahel/tiptoi-manager/actions/runs/49367348950)

## Multi-language catalogs, Dutch/Russian UI, and language switching — 13 December 2026

Google Play accepted 0.5.0 (111) on the internal track and accepted the
production submission of the same bundle (status `completed`, 100% rollout,
edit `12168833552990732817`) together with updated English, German and French
release notes, store descriptions, and refreshed `02-library` screenshots for
English and French. The release adds 5 hosted book catalog languages
(German, French, Dutch, Italian, Russian) via `tiptoi.graehlarts.com`, Dutch
and Russian app UI localizations (6 UI languages total), per-book audio
language switching with verified backup before removal, on-device D22 language
adaptation for cross-language pen playback, and updated direct-cable USB
guidance. The public website and privacy policy (`site/`) were updated and
deployed the same day for both Android and iOS. Before submission `play_status.py` showed 0.4.1 live (updated 8 December);
submitted 13 December 2026 at 19:00 UTC and verified `live` by `play_status.py`
at 20:16 UTC (`liveVersion: "0.5.0"`, `updatedOn: "Dec 13, 2026"`).

- [Signed candidate and emulator evidence](https://github.com/kzahel/tiptoi-manager/releases/tag/v0.5.0-rc111)
- [Internal upload and release checks](https://github.com/kzahel/tiptoi-manager/actions/runs/49149200036)
- [Production and listing submission](https://github.com/kzahel/tiptoi-manager/actions/runs/49150301157)

## Local usage counters — 8 December 2026

Google Play accepted 0.4.1 (110) on the internal track and accepted the
production submission of the same bundle (status `completed`, 100% rollout)
with updated English, German and French release notes. The release adds
on-device aggregate usage counters for future review/share/support prompt
timing; no prompts are shown yet and nothing is uploaded. The privacy policy
was updated the same day to list the counters among locally stored data.
Evidence is JVM tests plus the CI emulator checks; no new physical-pen run.
Before submission the public listing showed 0.4.0, updated 5 December, so the
previous release had cleared review. At record time 0.4.1 was still pending.

- [Signed candidate and emulator evidence](https://github.com/kzahel/tiptoi-manager/releases/tag/v0.4.1-rc110)
- [Internal upload and release checks](https://github.com/kzahel/tiptoi-manager/actions/runs/48042364202)
- [Production submission](https://github.com/kzahel/tiptoi-manager/actions/runs/48044200782)

## Compose UI, dark mode, Italian, and tapped-book auto-load — 5 December 2026

Google Play accepted 0.4.0 (109) on the internal track and accepted the
production submission of the same bundle together with the refreshed Compose
phone screenshots (5 per locale in English, German, and French) and updated
localized release notes. The release delivers the Jetpack Compose + Material 3
rewrite, Light/Dark mode, full Italian UI localization, cover-forward Library
grid and list views with cached zero-flicker covers and preserved scroll state,
local photo cover overrides, and automatic loading of child-tapped missing
books from `system/download.log`.

- [Signed candidate and emulator evidence](https://github.com/kzahel/tiptoi-manager/releases/tag/v0.4.0-rc109)
- [Internal upload and release checks](https://github.com/kzahel/tiptoi-manager/actions/runs/47568261901)
- [Production submission](https://github.com/kzahel/tiptoi-manager/actions/runs/47569369209)
- [Physical Pixel 9 + 4th-gen pen checks](../acceptance.md#physical-pixel-9--4th-gen-pen-m3-compose-hardware-check--2026-12-05)

## Background transfers and German catalog update — 4 December 2026

Google Play made 0.3.0 (108) available to internal testers and accepted the
production submission of the same bundle with updated English, German and
French listing text. The release adds queued transfers, progress notifications,
cancellation and the anonymous German catalog for book details and covers.

The first API edit for internal testing failed validation because Play needed
the new foreground service declaration. Play Console accepted the signed
candidate on the internal track and then exposed the `dataSync` form. The
declaration covers user-initiated network downloads and local import/export.
The promotion workflow matched Play's bundle checksum to the candidate before
submitting production. Publishing overview showed the production release, the
listing updates and the foreground service declaration in review together.

- [Signed candidate and review video](https://github.com/kzahel/tiptoi-manager/releases/tag/v0.3.0-rc108)
- [Physical pen and emulator checks](../acceptance.md#030-release-checks--2026-12-04)
- [Production submission](https://github.com/kzahel/tiptoi-manager/actions/runs/47359711972)

## Release from Git

1. Commit the intended app version, three localized notes, and reviewed listing
   assets to `main`. Check translations, unit tests, lint, and any physical
   acceptance evidence in [acceptance](../acceptance.md).
2. Tag that main commit `play-vMAJOR.MINOR.PATCH-CODE`, for example
   `play-v0.2.0-104`, and push the tag. The version name must match
   `android/app/build.gradle.kts`. Use an increasing Play version code.
   CI builds and verifies a signed AAB, runs the read-only demo and virtual USB
   checks on an emulator, captures German screens, and publishes a versioned
   GitHub candidate with checksums, source receipt and the listing archive.
   The same AAB goes to the Play internal track.
3. Check the internal track and the Android build. For 0.3.0, record a
   read-only inventory check on a real pen and verify the foreground service
   declaration in Play Console before promoting. To submit to all production
   users, add and push `play-promote-vMAJOR.MINOR.PATCH-CODE` at the exact
   same commit. The publisher verifies the Play bundle's hash against the
   candidate and checks that the version is on internal, then submits
   production and changed listing assets in one edit. Review and delivery are
   separate from a successful submission.
4. Confirm what users get with `python3 scripts/play_status.py`. It reads the
   public listing's version and "Updated on" date, which needs no credentials,
   and compares them with the latest `play-promote-*` tag. It returns `live`
   (exit 0) or `pending` (exit 2). The publishing API and the manual check run
   show the track contents only. They do not show whether Google's review has
   finished, so they cannot prove a version is live. Run this script before
   cutting a release to see the current live version, and after promoting.
   Report the measured state: live, or submitted and pending since a stated
   time. Do not report it as a hypothetical.
5. For a listing-only revision, commit the copy and assets, then push a unique
   `play-listing-*` tag at that main commit, for example
   `play-listing-2026-11-26`. This submits localized text, artwork and
   screenshots without building a new app. The icon is shared through the
   default English locale. Other listing fields and locales are preserved.

Wait for each Play submission before pushing the next publishing tag. A
manual run of **Google Play publication** on main checks access, tracks and
listing locales without saving an edit. A manual **Android release candidate**
run makes GitHub artifacts only. Use different version codes for separate
candidates. If only an upload job fails after the GitHub candidate exists, rerun
the failed jobs to reuse the recorded bundle. If a commit response is lost,
check the Console and the access run before deciding whether to retry. Transient Play reads are retried. Edits fail when changes are already under
review, preserving the pending review.

The direct-download release APK is signed with the upload key. Play
installs use the Play app-signing key. Switching install channels can require
uninstalling, which erases local app data. The `.debug` package is separate.

## CI access

`play-publishing` uses a dedicated app-scoped service account with short-lived
GitHub OIDC credentials. Set the GitHub environment variables
`PLAY_WIF_PROVIDER` and `PLAY_SERVICE_ACCOUNT` after provisioning. The provider
allows this repository's numeric GitHub IDs, the publishing environment
subject, and the expected workflow/ref pairs. In Play Console grant
Pen Library app access for app information, testing and production releases,
and store presence. Leave account-wide grants empty. See
[Play API setup](https://developers.google.com/android-publisher/getting_started)
and [GitHub federation](https://github.com/google-github-actions/auth#workload-identity-federation-through-a-service-account).

`PLAY_UPLOAD_KEYSTORE_BASE64` and `PLAY_UPLOAD_STORE_PASSWORD` are signing
credentials. `CATALOG_CLIENT_ID` and `CATALOG_CLIENT_SECRET` configure the
publisher's application catalog registration. Do not log their values.
Keep recovery material and account identifiers in private publisher inventory.

## Review disclosures

- The app has no login. Open **More → Demo mode** for the public read-only
  sample library.
- Real transfers need compatible USB mass-storage hardware and a data cable.
  The app recommends a direct data cable or a simple single-port adapter and
  warns against unpowered multi-port hubs.
- From 0.5.0 the UI supports English, German, French, Italian, Dutch and
  Russian. Book catalogs cover German, French, Dutch, Italian and Russian.
  Read-only public catalog metadata comes from the
  [D21](../decisions.md) index at `tiptoi.graehlarts.com` (no user or pen
  identifiers, accounts or analytics). If the hosted German catalog fails,
  the app falls back to the anonymous Ravensburger German catalog. Audio,
  covers and product details always come directly from Ravensburger.
- Title Details can switch a book's audio language: the app saves a verified
  phone backup of the installed edition, removes it, then installs the other
  edition, so the pen never holds both. With **Play books in any language**
  (default on), [D22](../decisions.md) adapts the `.gme` header language
  locally on the phone during install when the pen's language differs. Phone
  downloads, backups, `.tiptoi.log` and pen firmware are never modified.
- The Compose build was exercised end-to-end on a physical Pixel 9 (Android 17)
  with a fourth-generation pen (auto-reconnect, verified-backup removal,
  `system/download.log` 1-tap and hands-free auto-load, and playback). On a
  physical Pixel 7a with a German fourth-generation pen, a D22-adapted Dutch
  book installed with read-back verification and its Dutch audio played on the
  pen. Additional pen generations and a second pen remain open.
  [Acceptance ledger](../acceptance.md)
- Removing a book creates a verified phone backup; uninstall/clear app storage
  erases local copies/backups. Sync only adds; it never evicts extra pen files.
- File modification dates are not last-played dates.
- The manifest declares `INTERNET` for catalog and direct publisher requests and
  `FOREGROUND_SERVICE` and `FOREGROUND_SERVICE_DATA_SYNC` for active transfers.
  `WAKE_LOCK` keeps the CPU awake during foreground-service transfers.
  On Android 13+, the app asks once per session when a user starts a transfer
  without notification permission. Optional `POST_NOTIFICATIONS` access
  controls whether progress appears in the notification drawer.
  USB access uses Android's explicit folder picker.
- Before publishing a release targeting SDK 34 or higher with this service,
  complete the **Foreground service declaration** in Google Play Console.
  Provide the justification for `dataSync` and a demo video showing a user
  starting a transfer and its progress while the service runs.
  [Google Play foreground service requirements](https://support.google.com/googleplay/android-developer/answer/13392821)
- From 0.4.1 the app keeps aggregate usage counters (`usage-stats.json`:
  launches, active days, connection and transfer outcomes) in app-private
  storage for future in-app prompt timing. They hold no serials, filenames or
  titles and are never uploaded, so they are not Data safety "collection".
- No telemetry SDK or first-party collection. Catalog index and direct
  publisher requests expose ordinary network/request information; privacy
  policy explains that. Do not
  claim that the app never contacts external servers or assume publisher logs
  are ephemeral without evidence. Data safety responses must match actual
  network behavior and Google's current definitions.

Artwork and exact localized copy live in `store/`; provenance in `art/`.
Privacy/support site is deployed from `site/` using GitHub Pages.
