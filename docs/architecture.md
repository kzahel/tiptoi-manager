# Architecture

Status: **contract** for Android `v0.3.0` and iOS MVP `v0.4.0`, with **target** seams marked
explicitly for later slices. Updated: **2026-12-13**.

Pen Library is an offline-first, account-free USB manager for tiptoi pens on
Android and iOS (`io.github.kzahel.tiptoimanager`, `.debug` for Android
previews). Pen profiles, inventories, selections, client catalog caches,
covers, downloads and pen-removal backups live locally on the phone.

## Android Structure

Kotlin sources live under `android/app/src/main/java/io/github/kzahel/tiptoimanager/`,
in one package plus the Compose `ui` subpackage:

| Layer | Files | Responsibility |
| --- | --- | --- |
| **Pure domain & formats** | `Content.kt`, `GmeFormat.kt`, `BookMetadata.kt`, `FileManagement.kt`, `PenProfiles.kt`, `PhoneAudio.kt`, `LocalUsageStats.kt` | CSV parsing (UTF-8 / Latin-1 fallback), GME header & trailing checksum verification, streaming language adaptation, SHA-256 streaming integrity, publisher JSON/HTML/ISBN parsing, URL allowlists, `.tiptoi.log` serial parsing, sync planning, backup manifests, retention/sort rules, and local-only on-device usage counters (`usage-stats.json`) with foreground session tracking (aggregate counts/timestamps only; never uploaded, no serials or filenames). |
| **Headless UI decisions** | `UiDecisions.kt` | No `android.*`/`androidx.*` imports: theme and catalog-language preferences, connect-wizard step, product kind, storage summary, primary title action, multi-pen disclosure, read-only `system/download.log` tap requests, auto-install eligibility, batch planner (`planAutoInstalls`) and once-per-connection-session guard, and new-install retention default. |
| **Pen storage safety** | `PenStorageCore.kt`, `PenVolume.kt` | JVM-testable identity, inventory, staged install/restore, and verified backup-before-delete. `PenVolume` and `LocalStorageOps` supply pen and phone storage operations. |
| **USB & SAF adapters** | `PenStorage.kt`, `SafPenVolume.kt`, `UsbConnection.kt` | URI-based app API, USB discovery, SAF document-tree queries, `AndroidLocalStorageOps` (`StatFs` + `Os.fsync`), file-descriptor sync, and free-space inspection. |
| **Covers & demo** | `CoverImages.kt`, `CoverOverrides.kt`, `DemoLibrary.kt`, `UiText.kt` | Bounded cover download/memory (12 MiB)/disk (64 MiB) cache, user-chosen local cover photos (app-private `cover-overrides/`, keyed by a SHA-256 of the normalized filename, ≤720 px and ≤512 KiB, never uploaded or written to a pen), read-only demo dataset, in-app locale override. |
| **App state** | `ManagerApp.kt`, `PenSessionStore.kt`, `LibraryStore.kt`, `PhoneStorageStore.kt`, `ObservableState.kt` | Android application facade, USB attach/detach and polling, observable `AppStatus` (busy/task/message/failure), pen session and demo overlay, catalog/metadata, downloads and backups, one-tap `putOnPen`, opt-in automatic installs, local `.gme` inspection, and off-main-thread local usage-stats recording. |
| **Transfers** | `BookTransfers.kt`, `TransferQueue.kt`, `TransferCancellation.kt`, `TransferService.kt` | FIFO content transfers on one worker, cooperative cancellation through network and storage, in-memory outcomes, and an Android data-sync foreground service. |
| **Compose UI** | `ui/Theme.kt`, `ui/StateBridge.kt`, `ui/Routes.kt`, `ui/Components.kt`, `ui/Icons.kt`, `ui/BookCover.kt`, `ui/PenScreenModel.kt`, `ui/PenWidgets.kt`, `ui/PenCopy.kt`, `ui/ConnectWizardScreen.kt`, `ui/PenHomeScreen.kt`, `ui/PenStorageScreen.kt`, `ui/LibraryScreenModel.kt`, `ui/LibraryCopy.kt`, `ui/LibraryScreen.kt`, `ui/CatalogLanguagesSheet.kt`, `ui/TitleDetailScreen.kt`, `ui/TitleDetailSheets.kt`, `ui/SyncReviewModel.kt`, `ui/SyncReviewScreen.kt`, `ui/MoreScreenModel.kt`, `ui/MoreScreen.kt`, `ui/HelpAboutScreen.kt`, `ui/MoreCopy.kt`, `ui/PenLibraryApp.kt` | Pen Library Material 3 light/dark theme, `ObservableState` → Compose `State` bridge, typed routes, headless `AppNavigator` and its saved-state codec, shared bottom sheets, covers, transfer pill/sheet and 3-tab scaffold; the Pen, Library, Sync Review, More and Help & about screens rendered from Compose-free models; and `PenLibraryApp` with its activity-scoped `AppController`, which wires every route to `ManagerApp`. |
| **Activity** | `MainActivity.kt` | Thin `ComponentActivity` host: `setContent { PenLibraryTheme { PenLibraryApp } }`, ActivityResult launchers (USB folder grant, local `.gme`, cover photo, notification permission), the transfer-notification intent, connection probe and wizard USB polling, keep-screen-on and edge-to-edge system bars. No `View` trees or platform dialogs. |

## iOS Structure

Swift sources mirror the same domain contracts and safety invariants under `ios/`
([D20](decisions.md), [iOS host](topics/ios-host.md)):

| Layer | Location | Responsibility |
| --- | --- | --- |
| **Pure core & storage (`PenLibraryCore`)** | `ios/PenLibraryCore/Sources/PenLibraryCore/` | Swift Package implementing `.tiptoi.log` read-only parsing/salted serial hashing (`TiptoiLog.swift`), GME header & trailing checksum validation and streaming language adaptation (`GmeFormat.swift`), five-locale hosted catalog/metadata and anonymous German CSV and catalog fallback (`Content.swift`, `BookMetadata.swift`, `LibraryStore.swift`), bounded cover cache & local overrides (`CoverCache.swift`, `CoverOverrides.swift`), headless decisions (`UiDecisions.swift`), POSIX/security-scoped volume & safety core (`PosixPenVolume.swift`, `PenStorageCore.swift`, `BookmarkStore.swift`), profile/session/phone stores, `TransferQueue`, `BookTransferCoordinator`, and `LocalUsageStats`. Locked to Android via `shared/test-vectors/`. |
| **SwiftUI MVP (`PenLibraryApp`)** | `ios/PenLibraryApp/Sources/` (`ios/project.yml`) | `xcodegen`-generated iOS 17+ SwiftUI 3-tab app (`Pen`, `Library`, `More`), `@Observable` `AppModel` coordinator, `UIKitExecutionHooks` (`isIdleTimerDisabled` + `beginBackgroundTask`), real `UIDocumentPickerViewController` + `.fileImporter` bridges, Light/Dark `PenPalette`, live EN/DE/FR/IT/NL/RU `L10n` synced via `scripts/ios_i18n.py`, and bundled offline `THIRD_PARTY_NOTICES.md`. |

## Catalog Service

[`services/catalog/`](../services/catalog/README.md) is a standalone Python
3.11+ service. It keeps public Ravensburger snapshots and exact-URL probe
results in SQLite and serves compiled JSON from memory. Under
[D21](decisions.md), the HTTPS host is `tiptoi.graehlarts.com`.
`GET` and `HEAD` on `/v1/manifest.json` and `/v1/catalog/<locale>.json`
publish the populated locale list, public book metadata and download records.
The service supports gzip and weak ETags. It accepts no user or pen uploads
and serves no audio or cover bytes. See the [v1 catalog contract](topics/book-metadata.md#read-only-catalog-service-d21).

Android and iOS load DE, FR, IT, NL and RU from v1. On a German hosted refresh
failure, both apps try the German CSV and anonymous German catalog directly
from Ravensburger.

## Hard Invariants (Must Not Regress)

Every refactor, UI migration, or future platform port must preserve these
contracts:

1. **Non-overwriting pen writes** ([cleanup](topics/cleanup.md), [multi-pen](topics/multi-pen.md)):
   Never overwrite an existing filename on a pen (including legacy Latin-1
   filename spellings). Stage every write to `.tiptoi-manager-<uuid>.part`,
   `fsync`, read back the entire file and match SHA-256, recheck pen identity
   and destination absence, and only then rename to the final `.gme` filename.
   With adaptation enabled ([D22](decisions.md)), verify and adapt foreign-language
   GME headers in temporary phone storage, then use the adapted hash for pen
   read-back. [Pen storage](topics/pen-storage.md)
2. **Verified backup before removal** ([cleanup](topics/cleanup.md)):
   Deleting a book from a pen requires streaming the file into app-private
   storage, verifying size + SHA-256 on disk, writing a durable manifest,
   rechecking the source file hash and pen fingerprint, and only then deleting.
   Shared support ID `14999` (`WissenManage.gme`) is protected from UI removal.
   Switching a 1-to-1 book to another language (Android Title Details) is one
   confirmed transfer. It verifies the new language on the phone first, takes
   the verified backup and deletes the old file, then makes the staged,
   read-back-verified install. The backup always stays on the phone; a failed
   install is rolled back only through the approved, still-live connection and
   never when the new file already committed. It never leaves two
   languages of one audio ID side by side ([pen storage](topics/pen-storage.md#per-book-language-switch-android)).
3. **File identity ≠ product ID alone** ([research](topics/research.md), [book-metadata](topics/book-metadata.md)):
   Multiple official `.gme` files can intentionally share one audio product ID
   (companion files, figures, Wissen & Quizzen). Inventory and sync decisions
   must key on **both** filename and audio ID. Publisher metadata joins by
   case-insensitive filename only, because the catalog's `gameFiles[].id` is a
   backend record ID; the CSV and GME headers stay authoritative for audio IDs.
4. **Pen identity & safety** ([multi-pen](topics/multi-pen.md)):
   Parse the 64-byte `.tiptoi.log` read-only. Hash the normalized serial for
   profile matching; never persist raw serials, never rewrite `.tiptoi.log`,
   and never clone configuration/identity files between pens. Bind every write
   confirmation to the expected profile UUID, serial identity, and live session
   fingerprint.
5. **Honest dates & cleanup** ([cleanup](topics/cleanup.md)):
   Filesystem `COLUMN_LAST_MODIFIED` is not playback history. Never advertise
   true least-recently-played (LRU) eviction without hardware evidence.
6. **Strict network & privacy boundaries** ([book-metadata](topics/book-metadata.md)):
   Android and iOS allowlist the read-only Graehl Arts locale endpoints under
   D21. Audio, cover bytes and on-demand publisher details use allowlisted
   Ravensburger URLs. The anonymous German fallback uses the exact station
   CSV and publisher catalog endpoints.
   Authorization headers never follow redirects. Never send pen identity, inventory or household selections over the
   network. Android requires
   `FOREGROUND_SERVICE` and `FOREGROUND_SERVICE_DATA_SYNC` for active transfers.
   `WAKE_LOCK` lets the service hold a bounded CPU wake lock while the queue is
   active. On Android 13+, the notification drawer requires optional
   `POST_NOTIFICATIONS` access.
7. **No bundled copyrighted media** ([book-metadata](topics/book-metadata.md), [play-publication](topics/play-publication.md)):
   Never commit or bundle Ravensburger `.gme` audio or publisher cover artwork;
   store media uses the original demo library.

## Milestone Architecture

M1–M3 extend storage testing, app state, UI, and catalog support while
keeping the pure domain logic intact.

1. **Storage abstraction and virtual USB instrumentation (M1 Slices 1–2, landed).**
   `PenStorageCore` uses `PenVolume` and `LocalStorageOps`, with JVM fault tests
   using `FakePenVolume`. The private, debug-only `FakePenDocumentsProvider`
   exercises `SafPenVolume` through Android SAF on CI emulators. Release
   manifest checks verify the provider is excluded. Physical USB and playback
   have separate acceptance checks. [Device smoke](topics/device-smoke.md)
2. **Repositories and foreground transfer queue (M1 Slice 3, landed).**
   The repositories publish snapshots through dependency-free `ObservableState`.
   The transfer queue serializes book downloads, installs, selection syncs,
   removals and restores. The service tracks the active item and stops after
   cleanup and queue drain. On Android, each executed item's outcome is reported
   before the next item starts or the queue goes idle. Final rename and delete each check for cancellation
   before committing. A canceled removal retains any backup that has reached durable
   verification, and a canceled selection sync keeps earlier finalized books.
   Pending work and recent outcomes live in the app process. [Navigation](topics/navigation.md)
3. **Jetpack Compose + Material 3 UI — M3 (cut over in M3 Slice 5):**
   `MainActivity` hosts the Compose app; the imperative view builders, drawer
   and platform dialogs are gone. `LazyColumn`/`LazyVerticalGrid` lists have no
   item cap, Material 3 light & dark themes follow System/Light/Dark, and Compose
   UI tests cover each screen plus a real-activity demo walkthrough. Slice 7
   adds `ComposeE2eTest.kt`: every UI locale (with a format sweep of all string
   and plural resources), 150% font in a 320dp frame in Light and Dark, and a
   real-activity demo walk including the activity recreation when switching
   to Italian. Demo install and title removal actions show a read-only notice
   without reaching `TransferQueue`. Play screenshots come from the same
   Compose UI. [M3 acceptance](acceptance.md#m3-final-compose-audit--2026-12-05)
4. **Multi-locale catalog & i18n — M1 research / M3 implementation:**
   The UI ships in EN/DE/FR/**IT** (M3 Slice 6). Compose copy is string
   resources resolved through `UiText` in the in-app language, which
   `AppLocales` and `res/xml/locales_config.xml` advertise. Catalog
   endpoints, caches and refresh are keyed by `CatalogLanguage` on Android
   and iOS. Both apps load cached catalogs from disk and use a dedicated
   serial worker for catalog requests. Once a cache exists, startup and
   foreground entry check selected locales due for their 24-hour refresh.
   Adding a locale checks its cache if it is missing or stale.
   Manual Refresh checks every selected locale. On Android, every refresh
   also silently caches stale inactive live feeds (about 124 KB in total)
   for per-book language variants only. Browse and tap resolution stay on the
   active languages. The first-run selection follows the device locale and
   then a connected pen's language until the user chooses. [Catalog refresh rules](topics/book-metadata.md#network-and-local-caches)
