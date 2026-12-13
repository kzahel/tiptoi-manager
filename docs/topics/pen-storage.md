# Pen storage: GME language field and install-time adaptation

Status: **Android and iOS implemented; physical playback confirmed on both platforms (2026-12-13)**
(Android JVM/virtual-USB tests and SwiftPM/simulator tests locked to
[`shared/test-vectors/gme-language.json`](../../shared/test-vectors/gme-language.json);
real 4th-gen `GERMAN` pen confirmed playing adapted French
`A_la_decouverte_de_la_musique.gme` installed from iPhone SE and adapted Dutch
`Wij_ontdekken_de_muziek.gme` installed from Pixel 7a on `4bf07ec`).
Decision: [D22](../decisions.md).

Every pen write still follows the [hard invariants](../architecture.md#hard-invariants-must-not-regress):
stage to `.tiptoi-manager-<uuid>.part`, `fsync`, full read-back SHA-256,
identity/destination recheck, non-overwriting rename. This topic adds one
optional step before staging.

## Header language field

From [`GME-Format.md`](../../references/tttool/GME-Format.md) (tttool, MIT) and
2026-12-13 physical testing:

- `0x20`: version string length `vlen`, then `vlen` ASCII bytes from `0x21`.
- An optional 8-byte ASCII date (`YYYYMMDD`) follows. The app skips it only
  when all 8 bytes are ASCII digits, as in real headers, so one stray digit
  never shifts the language field by 8. A digit-led date that would run past
  `0x60` cannot be checked and leaves the language unknown.
- The optional language string follows (`langOffset = 0x21 + vlen [+ 8]`),
  zero-padded up to and including `0x5F`. Real headers: `DE-old` `vlen=48`
  `GERMAN\0` at `0x59`; `DE-new` `vlen=49` with `0x5A..0x5F` all zero; `FR`
  `FRENCH`, `NL` `DUTCH\0`, `IT` `ITALIA` (truncated to fit), `RU` `RUSSIA\0`.
- The pen compares this string with its own firmware language and **silently
  ignores** a mismatching file (a 4th-gen German pen ignored the official French
  audio ID 274). An empty field is accepted by every pen. `.tiptoi.log` plays no
  part in the comparison; the app only reads its language field for display and
  for deciding when to adapt.
- The trailing 4 bytes are the little-endian unsigned 32-bit sum of every
  preceding byte. The pen does not verify it, but the app always does.

`Gme.inspect` (`GmeFormat.kt`) reports the language as `GmeResult.language`
(`null` when empty, non-printable, out of bounds, or the file is shorter than
`0x64` bytes). `GmeLanguage` maps spellings to `de`/`fr`/`nl`/`it`/`ru`/`en`
(`ITALIA` = `ITALIAN`, `RUSSIA` = `RUSSIAN`). A file is compatible when it is
universal, the pen language is unknown, or both name the same language.

## Install-time adaptation (D22)

**More → Catalog & language → Play books in any language** (persisted
`adaptForeignLanguageAudio`, default **on**). For catalog installs (online, cached,
sync selection, auto-load), local custom `.gme` installs and backup restores,
`PenStorageCore.copyVerified`:

1. Uses the source that was already verified (catalog size, product ID and
   checksum for downloads; the header and checksum for local files; the
   manifest SHA-256 for backups).
2. Rescans the pen. Adaptation runs only when the toggle is on, the matching
   fingerprint's `.tiptoi.log` language is known, and
   `!GmeLanguage.isCompatible(fileLanguage, penLanguage)`.
3. `Gme.adaptLanguageToUniversal` streams the source in 64 KiB chunks into a
   temporary file under `transfer-audio/`. It re-verifies the source first
   (size `>= 0x64`, magic, product ID, checksum, language offset, expected
   SHA-256). Then it zeroes `langOffset ..< 0x60`, recomputes the trailing
   checksum, `fsync`s the copy, confirms that the source bytes did not change,
   and re-inspects the copy: same size and product ID, valid checksum, empty
   language, and a SHA-256 equal to the written bytes.
4. The adapted copy and its SHA-256 go through the unchanged staged-write path.
   Read-back must match the **adapted** hash.
5. The temporary copy in `transfer-audio/` is deleted on every exit path
   (success, failure, cancel) on a best-effort basis: the delete never masks
   the transfer outcome. If a delete fails, the leftover is swept when the app
   next starts (`PhoneStorageStore` clears `transfer-audio/`).

The phone's `downloads/` cache and backups keep the unmodified upstream bytes,
so another pen gets an install tailored to its own language. `.tiptoi.log`,
`system/` and firmware are never written. Phone space for the temporary copy
(file size + 1 MiB) is checked first. Any failure writes nothing to the pen.
Turning the toggle off installs verified upstream bytes unchanged.

Title Details shows the catalog audio language against a connected pen's known
language: an info note when adaptation is on, an amber warning when it is off.
Pen Home and Pen Storage show **Pen language: …** from `.tiptoi.log`.

## Tap requests and pen language

`system/download.log` taps resolve against the **active** catalog languages only
(`LibraryState.catalog`), never disabled cached locales. When several active
entries share the tapped audio ID, a known pen language that matches exactly one
entry's catalog language narrows the request to that entry. Auto-load re-checks
the same narrowed candidate. A multi-candidate request is dropped once a file
with that audio ID **that the pen will play** is installed, because the
read-only `download.log` would otherwise keep a stale review card.

The pen scan reads the first `0x60` bytes of each `.gme` (still inside the first
512-byte sector, so no extra I/O) and records the header language on
`PenVolumeFile` / `SavedPenFile.language` (optional in `pens.json`; `null` when
universal, unreadable or shorter than `0x64` bytes). An installed file settles the request when that language is universal (adapted
copies included) or `GmeLanguage.isCompatible` with the pen. This applies both
to multi-candidate requests and to single-candidate requests whose audio ID is a
1-to-1 multilingual book (`CatalogLanguageVariants`) with a playable variant
already on the pen (so switching a German-browsed book to adapted French settles
a lingering `download.log` tap for that ID without affecting companion sets or
unlisted files). An unadapted foreign file (for example a `FRENCH` header on a
`GERMAN` pen) does not settle it, so the pen-language title is still offered or
auto-loaded. Auto-load also enforces `CatalogLanguageVariants.hasCollision` on
both Android and iOS so a second language variant is never auto-installed beside
an installed one. A narrowed entry whose own filename is already on the pen is
never offered, because installing it would collide. With an unknown pen
language, any file with the ID settles the request.

## Per-book language switch (Android and iOS)

Some books are published as one file per language under one audio ID (for
example ID `274`: `Wir_entdecken_die_Musik.gme`, `A_la_decouverte_de_la_musique.gme`,
`Wij_ontdekken_de_muziek.gme`). `CatalogLanguageVariants.forAudioId` (`UiDecisions.kt`) and `CatalogLanguageVariants.variants` (`UiDecisions.swift`) treat an audio ID as a **1-to-1 book** only when it appears in
two or more cached catalog languages, with exactly one entry per language and
distinct filenames. Multi-file companion sets (figures, Wissen & Quizzen,
Spielwelt bases) therefore never qualify, without hardcoded IDs. The shared
support ID `14999` never qualifies. Files are counted per feed **before**
cross-feed deduplication (`LibraryState.cachedCatalogsByLanguage`): if DE lists
`A.gme` and FR lists `A.gme` + `B.gme` for one ID, the deduplicated view would
show DE `A` / FR `B`, but FR really ships two files, so the ID is rejected.

In the Library view (Android and iOS), a 1-to-1 book is unified into **one**
entry across active catalog languages, installed pen files, and phone backups
(unless two or more catalog variants are simultaneously installed on the pen,
in which case they stay separate so no installed file is hidden). Unlisted
custom files (such as `MyBook.gme` reusing ID `274`), multi-file companions, and
support ID `14999` always stay separate. The single card chooses its display
title and cover by priority among active browse languages—app UI language, then
pen firmware language, then `DE`, then catalog order—falling back to the
installed or backed-up variant when no variant is in the active browse set. When
an installed variant differs from the displayed language (or multiple catalog
languages are browsed), the badge shows the installed language (for example
**On pen · FR**); tapping the card opens the installed variant directly, and
Library and Pen Home search match all variant titles/filenames with accent
folding. In Title Details, 1-to-1 books provide a swipeable cover carousel
synced with the audio-language chips, visually and semantically separating the
installed-on-pen language (green check) from an uninstalled previewed language.

Installing a second language beside the first would put two files with one
audio ID on the pen. `CatalogLanguageVariants.otherLanguageOnPen` finds that
case: the viewed language is not on the pen, its destination is free, and the
pen has exactly one readable, removable file with the audio ID, and that file
**positively matches another catalog variant** by filename (or legacy spelling)
and audio ID; adapted copies keep their catalog filename and still match. A file
is never treated as replaceable on its header language alone: an unlisted or
renamed file (`MyBook.gme` with ID 274) is the family's own and gets no switch.
Title Details then replaces **Put on pen** with **Switch to <language>**, the
Library card drops its `+` quick action for that title, and Phone copies →
**Restore backup** (and the plain Put on pen / Restore buttons) are disabled for
that title, so a backup of this language can't be restored beside the other one.

The switch requires an explicit destructive confirmation and runs as one queued
transfer (`BookTransfers.switchBookLanguage` → `PenStorageCore.switchLanguage`):

1. Rescan; the pen identity, fingerprint and serial must match. The old file
   must be unchanged, removable and the only file with the audio ID, and the
   new filename (or its legacy spelling) must be free.
2. The new language comes from the verified phone cache, else from an existing
   phone backup of that same file whose bytes still match its recorded SHA-256
   (so a switch works offline), else it is downloaded first: into `downloads/`
   with Keep downloads, otherwise as a temporary copy in `transfer-audio/`. It
   is re-verified (size, product ID, checksum). If any of this fails,
   **nothing on the pen has changed**. A backup used as the source is never
   modified or deleted.
3. Free space must cover the new file plus the 1 MiB margin, counting the bytes
   the old file frees.
4. The old file gets the usual verified phone backup (size + SHA-256, durable
   manifest, source and fingerprint recheck) before it is deleted.
5. The new file goes through D22 adaptation when needed, the staged `.part`,
   `fsync`, full read-back SHA-256, identity/destination recheck and rename.
6. The verified backup of the old file always stays on the phone (Phone
   copies). If step 5 fails, `PenStorageCore.rollBack` attempts to put it back
   through the normal restore path **only when that is provably safe**:
   - the rollback guard passes: `BookTransfers` supplies a check that the
     approved connection is still the live, writable session for the same pen
     (connection ID, identity, fingerprint, tree) and the task was not canceled,
     never `CancellationCheck.NONE`, so a stale or reconnected session can never
     write back;
   - a fresh rescan shows the same pen;
   - the new destination (or its legacy spelling) is **not** on the pen. A
     provider can commit the rename and then fail to return the renamed entry
     (`RenamedEntryUnavailable`); restoring then would leave both languages side
     by side, so the app reports that the new file is on the pen and asks for a
     rescan;
   - no other file now has the audio ID or the old filename.
   Automatic rollback is never promised. It can be refused, or it can fail: on
   a tight pen where the old file was larger than the new one (for example 40
   MiB old → 30 MiB new plus the 1 MiB reserve), the old file may no longer fit.
   A cancellation after the removal never writes again. In each of these cases
   the message says that the verified backup of the old language stays on this
   phone and can be restored from Phone copies; a canceled transfer carries that
   text (`TransferCancelledException` message) instead of a bare "Canceled".
   The confirmation sheet says the same: the backup stays in Phone copies, the
   app *tries* to put it back if installing fails, and otherwise (no space,
   or canceled) the user restores it from Phone copies.
   The pen is rescanned afterwards, a temporary download is deleted, and
   Transfer only also drops a cached copy it used.

JVM and iOS simulator/virtual-pen evidence:
- Android JVM: `LanguageSwitchTest` (virtual USB: adapted install and backup
  bytes, step order, download/verification failure and collision rejection with
  an untouched pen, freed-space accounting, guarded rollback after a failed
  read-back, no rollback when the renamed new file already committed, through a
  stale connection guard or onto another mounted pen, a tight-pen rollback that
  doesn't fit, cancellation keeping the backup with an explaining message, and
  switch → detach → replug → Library/Title Details/tap-request verification),
  `CatalogLanguageDefaultsTest` (per-feed companion counting, positive variant
  match only), `CatalogRefreshTest`, `TapLanguageTest` & `AutoInstallGuardTest`
  (single-candidate tap settlement by playable 1-to-1 variant and auto-install
  collision guard), `TransferQueueTest`, `PenScreenModelTest` (accent-folded
  cross-variant search), and `LibraryScreenModelTest` (unified 1-to-1 Library
  card across DE→FR switch, `On pen · FR` badge, display-language fallback,
  hand-copied dual-language visibility, no Restore backup beside another
  language, no switch for an unlisted same-ID file).
- Android instrumentation (compiled in `:app:assembleDebugAndroidTest`):
  `VirtualPenLanguageSwitchE2eTest` wires `FakePenDocumentsProvider` into real
  `MainActivity` / `ManagerApp` to exercise synthetic pen attach → Library →
  Title Details carousel → replug with adapted French + `download.log` → single
  card opening French and no stale German tap prompt.
- iOS SwiftPM / simulator: `PenLibraryCoreUnitTests` (`CatalogLanguageVariants`
  raw per-feed counting before merging, single-candidate playable-variant tap
  settlement, display-language priority, `defaultForLocale`,
  `adoptPenLanguageIfDefault`, inactive background caching),
  `TransferQueueTests` (verified download/adapt before delete, two `F_NOCACHE`
  reads, backup-before-delete, restore and queued/sync/pre-rename collision
  refusal, post-delete backup message), and `PenLibraryAppTests` (synthetic
  temp-folder fake-pen E2E switch → replug → unified Library / `On pen · FR` /
  accent-folded search / Title Details / settled tap check, dual-installed
  visibility, queued-language quick-action review guard, in-place variant
  switch, stale confirmation dismissal, Phone Storage restore guard). On iOS,
  failed post-delete installs leave the verified backup in Phone storage with a
  clear recovery message rather than attempting automatic rollback.
- No physical-pen run of the combined switch flow is recorded yet on either platform.

## Evidence

- JVM: `GmeLanguageVectorsTest` (shared vectors, exact adapted bytes, 200 KB
  and 6 MiB streaming), `LanguageAdaptationTest` (virtual-USB install, local
  install, restore, toggle off, read-back against the adapted hash, failure
  cleanup), `LanguageSwitchTest`, `TapLanguageTest`, and the screen-model tests.
- Physical: the German pen ignoring French `FRENCH`-header audio, then playing
  **adapted** French (iPhone SE) and Dutch (Pixel 7a) copies (2026-12-13,
  [acceptance ledger](../acceptance.md)).
