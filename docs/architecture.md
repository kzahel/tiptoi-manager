# Architecture

Status: **contract** for `v0.2.2` (current), with **target** seams marked
explicitly for M1–M3. Updated: **2026-12-04**.

Pen Library is an offline-first, account-free Android USB manager for tiptoi
pens (`io.github.kzahel.tiptoimanager`, `.debug` for previews). All state—pen
profiles, inventories, selections, cached catalogs, covers, downloads, and
pen-removal backups—lives locally on the phone.

## Android Structure

All Kotlin sources currently live in one package under
`android/app/src/main/java/io/github/kzahel/tiptoimanager/`:

| Layer | Files | Responsibility |
| --- | --- | --- |
| **Pure domain & formats** | `Content.kt`, `BookMetadata.kt`, `FileManagement.kt`, `PenProfiles.kt`, `PhoneAudio.kt` | CSV parsing (UTF-8 / Latin-1 fallback), GME header & trailing checksum verification, SHA-256 streaming integrity, publisher JSON/HTML/ISBN parsing, URL allowlists, `.tiptoi.log` serial parsing, sync planning, backup manifests, retention/sort rules. |
| **Pen storage safety** | `PenStorageCore.kt`, `PenVolume.kt` | JVM-testable identity, inventory, staged install/restore, and verified backup-before-delete. `PenVolume` and `LocalStorageOps` supply pen and phone storage operations. |
| **USB & SAF adapters** | `PenStorage.kt`, `SafPenVolume.kt`, `UsbConnection.kt` | URI-based app API, USB discovery, SAF document-tree queries, `AndroidLocalStorageOps` (`StatFs` + `Os.fsync`), file-descriptor sync, and free-space inspection. |
| **Covers & demo** | `CoverImages.kt`, `DemoLibrary.kt`, `UiText.kt`, `UiIcon.kt` | Bounded cover download/memory (12 MiB)/disk (64 MiB) cache, read-only demo dataset, in-app locale override, programmatic vector icons. |
| **App coordinator** | `ManagerApp.kt` (443 lines) | `Application` subclass holding mutable state, single-thread worker, USB attach/detach broadcast receiver, 3-second polling watch, catalog/download/install/sync orchestration. |
| **UI** | `MainActivity.kt` (1,151 lines) | Single `ComponentActivity` with programmatic `LinearLayout` / `ScrollView` / `DrawerLayout` screens and full-tree `root.removeAllViews()` re-renders. |

## Hard Invariants (Must Not Regress)

Every refactor, UI migration, or future platform port must preserve these
contracts:

1. **Non-overwriting pen writes** ([cleanup](topics/cleanup.md), [multi-pen](topics/multi-pen.md)):
   Never overwrite an existing filename on a pen (including legacy Latin-1
   filename spellings). Stage every write to `.tiptoi-manager-<uuid>.part`,
   `fsync`, read back the entire file and match SHA-256, recheck pen identity
   and destination absence, and only then rename to the final `.gme` filename.
2. **Verified backup before removal** ([cleanup](topics/cleanup.md)):
   Deleting a book from a pen requires streaming the file into app-private
   storage, verifying size + SHA-256 on disk, writing a durable manifest,
   rechecking the source file hash and pen fingerprint, and only then deleting.
   Shared support ID `14999` (`WissenManage.gme`) is protected from UI removal.
3. **File identity ≠ product ID alone** ([research](topics/research.md), [book-metadata](topics/book-metadata.md)):
   Multiple official `.gme` files can intentionally share one audio product ID
   (companion files, figures, Wissen & Quizzen). Inventory, metadata matching,
   and sync decisions must key on **both** filename and audio ID.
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
   Only `INTERNET` permission; direct HTTPS requests to allowlisted Ravensburger
   hosts only (`cdn.ravensburger.de`, `ttapiv2.ravensburger.com`,
   `oauth.ravensburger.com`, `www.ravensburger.de`, `ravensburger.cloud`). Auth
   headers never follow redirects. Never send pen identity, inventory, or
   household selections over the network.
7. **No bundled copyrighted media** ([book-metadata](topics/book-metadata.md), [play-publication](topics/play-publication.md)):
   Never commit or bundle Ravensburger `.gme` audio or publisher cover artwork;
   store media uses the original demo library.

## Target Architecture (Planned: M1–M3)

To support rapid UX iteration, dark mode, cover grids, and CI testing without
physical hardware, M1–M3 will introduce four clean seams while keeping the
pure domain logic intact:

1. **Storage abstraction (`PenVolume`, landed) & virtual USB instrumentation (M1 Slice 2):**
   `PenStorageCore` is decoupled via `PenVolume` + `LocalStorageOps`, with JVM
   fault tests using `FakePenVolume`. A planned debug/test
   `FakePenDocumentsProvider` will exercise `SafPenVolume` through the real
   Android SAF stack in CI emulators. This seam also accommodates future
   `libaums` or iOS equivalents.
2. **Repositories & transfer queue — M1:**
   Replace the god-object `ManagerApp` state with reactive `StateFlow`
   repositories (pen session, catalog/metadata, profiles, phone storage) and a
   cancelable, multi-item **TransferQueue** backed by an Android foreground
   service/notification so transfers survive app backgrounding.
3. **Jetpack Compose + Material 3 UI — M3 (after M2 mock baseline):**
   Replace imperative `MainActivity.kt` view builders with Compose screens,
   `LazyColumn`/`LazyVerticalGrid` (removing the 80-item browse cap), Material 3
   light & dark themes, and Compose UI tests driven against `FakePenVolume`.
4. **Multi-locale catalog & i18n — M1 research / M3 implementation:**
   Extend `scripts/i18n.py` localization from EN/DE/FR to include **Italian
   (`it`)**, and decouple catalog/metadata endpoints from hardcoded `de_DE`
   where Ravensburger provides FR/IT feeds.
