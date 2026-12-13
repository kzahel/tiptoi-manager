# Navigation

The app is one Jetpack Compose activity with a 3-tab Material 3 bottom bar:
**Pen**, **Library** and **More** (M3 Slice 5 cutover; the 13-screen hamburger
drawer of `v0.3.0` is gone). Each tab keeps its own back stack. Child screens use
a Back arrow. System Back first closes an open bottom sheet, then pops the
active tab's child screens, then returns to Pen Home, and only then leaves the
app.

| Screen | Open from | Responsibility |
| --- | --- | --- |
| Pen Home | Pen tab | Viewed pen, connection, storage glance, installed titles, tapped/waiting hero cards, pen switcher with 2+ pens |
| Connect wizard | Pen Home (USB icon, Connect) | Plug in → Allow access → Ready |
| Pen Storage | Pen Home storage glance | Free space, file list, removal with verified backup |
| Sync Review | Pen Home **Review** | Additive diff and **Sync N titles** for one pen |
| Library | Library tab | Cover grid/list, search, filters, catalog languages |
| Title Details | Any title | Primary action with inline progress, per-book audio language, pen checkboxes, file details, phone copies, local cover photo |
| More | More tab | Automatic loading, languages, appearance, phone storage and backups, tools |
| Help & about | More | Setup steps, local-only data, version and licenses |
| Transfers (sheet) | Transfer pill, notification | Active item, waiting items, cancel, latest outcome |

Raw filenames, product IDs and catalog versions are available through the
title's File details sheet. They are not repeated across list rows. Library
search, filter and layout survive navigation and activity recreation, and so do
the tab back stacks (`NavigationCodec`).

Start another transfer from any screen while one runs. Transfers execute in
submission order. The floating transfer pill shows the active item and the
waiting count and opens the Transfers sheet. Cancel stops the active item at
the next cooperative check, and the next waiting item begins after cleanup. In
a selection sync, books that finished before cancellation stay on the pen.

The app keeps the screen awake while work is queued or running. Android's
foreground service holds a bounded CPU wake lock for active transfers when
switching apps or turning off the screen. On Android 13+, the first transfer
started from the app can prompt for optional progress notifications. Transfers
start immediately, and the notification permission can also be changed in system
settings. Tapping the progress notification (`TransferService.OPEN_TRANSFERS`,
or the `MainActivity.EXTRA_OPEN_TRANSFERS` relaunch extra) opens the Transfers
sheet. If Android restricts a background service start, the queue continues
while the app process is alive. Pending work and recent outcomes live in memory
for this process. Keep the pen connected for pen transfers.

Installed files offer removal after confirmation and a verified local backup is
required before deletion. See [cleanup](cleanup.md) for file dates and backup
behavior.

## Approved M2/M3 Target Navigation (Compose + Material 3 Rewrite)

Approved 2026-12-05 based on the interactive M2 wireframes
([`mocks/index.html`](../../mocks/index.html)) and household user-test findings
([`ux-review.md`](ux-review.md)). It defined the M3 target; Slice 5 made it the shipped UI.

- **Top-level navigation:** 3-tab Material 3 bottom bar (**Pen**, **Library**,
  **More**), replacing the 13-screen hamburger drawer.
- **Guided Connect Wizard:** 3-step Plug in → Allow Access (one sentence +
  annotated Android SAF picker graphic pointing directly to **Allow**) → Ready.
- **Pen Home:** Farm USB pen avatar, cleanly labeled Material 3 **Rename**
  bottom sheet, at-a-glance **Storage Bar** (`% free`, GB, *"~N more titles
  fit"*), searchable/sortable installed titles, 1-tap **"Install N waiting
  (OK)"** hero banner when reconnecting with queued titles (plus opt-in per-pen
  auto-install), and 1-tap prompt for verified `system/download.log` missing-book
  taps (plus opt-in per-pen checkbox).
- **Visual Library & Title Details:** Cover-forward 2-column **Grid** / **List**
  toggle with zero 80-item cap, Books + Board Games product types, decoupled
  **Catalog Languages** header pill + More setting (independent of App UI
  language), one-tap **Put on pen** with **inline progress** on Title Details,
  and a non-blocking **Floating Transfer Pill** opening the **Transfer Queue**
  Material 3 bottom sheet.
- **Default Retention:** **Transfer only** for brand-new installs (preserving
  existing users' saved retention preference), so single-pen installs feel like
  one step with no surprise phone copies.
- **Progressive Multi-Pen Disclosure:** Hidden completely while 1 pen is known.
  With 2+ pens, shows a top **Pen Switcher Pill**, simple **Pen Checkboxes**
  (`All pens` + per-pen) replacing *Family collection + individual selection*,
  and an additive **Sync Review** diff screen.
- **Dialogs & Theming:** Replace stock `AlertDialog`s with styled Material 3
  bottom sheets (distinct destructive styling) and full **Light / Dark / System**
  Material 3 theming.

### Compose shell foundation (M3 Slice 2)

The reusable Compose layer lives in `io.github.kzahel.tiptoimanager.ui`.

- `AppNavigator` (`ui/Routes.kt`) keeps one back stack per tab (`PEN`,
  `LIBRARY`, `MORE`), each rooted at Pen Home, Library or More. Re-selecting the
  active tab returns to its root. System Back pops the active tab's child
  routes, then returns from Library/More to Pen Home, then exits. Title routes
  carry filename and audio ID together. It has no Compose or Android imports and
  is covered by `AppNavigatorTest`.
- `collectAsComposeState()` (`ui/StateBridge.kt`) observes any store's
  `ObservableState` snapshot without polling or full-tree rebuilds.
- `PenScaffold` docks the `FloatingTransferPill` between content and the
  Material 3 navigation bar; the pill appears only while a transfer is active
  or queued and opens `TransferQueueSheet` with progress, waiting items, and
  the latest outcome. Cancel requests cooperative cancellation by the ID shown
  in the sheet. `ActionConfirmSheet` and `TextInputSheet` use Material 3 bottom
  sheets and accept one action per presentation.
- Components reuse existing string resources. Labels without a resource yet
  (tab names, sheet copy) are caller-supplied until the M3 string expansion.
- `ComposeShellTest` runs with the test APK's second runner; see
  [device smoke](device-smoke.md#compose-ui-tests).

### Pen screens (M3 Slice 3)

Stateless Compose screens for the Pen tab. `buildPenScreenModel` (`ui/PenScreenModel.kt`, no Compose
imports, covered by `PenScreenModelTest`) turns pen profiles, the viewed pen's
plan, resolved `system/download.log` taps and catalog lookups into one immutable
`PenScreenModel`; `ManagerApp.penScreenModel(session, dismissedTapIds)` wires it
to the app.

- **`ConnectWizardScreen`** shows the 3-step flow (Plug in → Allow access →
  Ready) for a caller-derived `ConnectStep` (`resolveConnectStep` in
  `UiDecisions.kt`). Step 1 has an expandable cable note that separates power
  from data without blaming every detection failure on the cable. Step 2 is one
  sentence plus `SafPickerDiagram`, an original drawing of Android's picker on
  the pen root with dimmed folders and a callout arrow pointing at the
  highlighted **Use this folder / Allow** button. A canceled picker or non-pen
  folder shows an error banner and stays on step 2. Manual folder choice stays
  available.
- **`PenHomeScreen`** shows a plain title with 0–1 known pens. With 2+ pens it
  shows a switcher pill opening `PenSwitcherSheet` (avatar, connected or last
  seen, % free). No known pen shows a welcome hero with **Connect your pen**. The
  pen hero card has the Farm USB avatar, connection status, a labeled
  **Rename** button (`TextInputSheet`) and a tappable storage glance (% free,
  free bytes, installed count, ~N more titles; "capacity unknown" without a
  total). Hero cards cover a child-tapped missing title (`Ready`: cover, size,
  the per-pen *Always download & install tapped titles* checkbox, Cancel for
  this session only, **Put on pen**; `Ambiguous`/`Unknown`: explanation only,
  never installed) and waiting planned additions (**Install N waiting** only
  when connected, conflict-free, serial-recognized and fitting; **Review** with
  2+ pens or conflicts; an info card while disconnected). The installed list is
  a `LazyColumn` with search and Title / Largest / Newest file / Oldest file
  sorts (`PenSort`), with no item cap.
- **`PenStorageScreen`** shows the free/total breakdown, the honest file-date
  note, and a Largest / Oldest file date / Title list. **Remove** opens a
  destructive `ActionConfirmSheet` naming the freed size and the SHA-256
  verified phone backup taken before deletion. It is disabled while the pen is
  disconnected, and the shared support file (`WissenManage.gme` / ID 14999)
  shows *Protected* instead, even if a caller mislabels it removable.
- **`BookCover`** (`ui/BookCover.kt`) loads publisher art through the existing
  bounded `CoverImages` cache via `LocalCoverImages`. The request is canceled
  when the URL or tile size changes. Demo art renders directly; loading,
  offline and unmatched titles show `FallbackCoverArt`.
- Copy lives in string resources (EN/DE/FR/IT since Slice 6); `ui/PenCopy.kt`
  is a typed getter layer over them.
- `PenScreensTest` runs every case in Light and Dark; see
  [device smoke](device-smoke.md#compose-ui-tests).

### Library and Title Details (M3 Slice 4)

Stateless Compose screens for the Library tab. `ui/LibraryScreenModel.kt` has no Compose imports and is
covered by `LibraryScreenModelTest`. It takes a `LibrarySnapshot` with the
catalog, profiles, the viewed pen, family selection, verified backups,
completed phone downloads, the transfer queue, catalog languages and
retention, and builds `LibraryScreenModel` and `TitleDetailModel`.
`ManagerApp.libraryScreenModel()` and `ManagerApp.titleDetailModel(route,
selectedEdition)` wire them to the app.

- **`LibraryScreen`** has a fixed header with a **Catalog Languages pill**
  (`DE ▾`, `DE + FR ▾`), a Refresh catalog button that shows a small spinner
  while busy, and a Grid/List toggle. Below it are instant search across the
  publisher title, series, every edition title, the filename-derived title, the
  filename and the exact audio ID, plus filter chips: **All**, **On pen**,
  **Board Games**, **Books**, **Queued (N)** and **Backups (N)**. Content is a
  2-column cover `LazyVerticalGrid` or a `LazyColumn` with **no item cap**.
  Cards show the cover, an *On pen* / *Queued* / *Backup* / *Transferring*
  badge (with text, not color alone), the product type and size. When more than
  one catalog language is browsed, grid cards and list rows also show a compact
  feed tag (`DE`, `FR`, `IT`, `NL`, `RU`; spoken as the language name), as on
  iOS. Titles not on
  the pen get a `+` button: **Put on pen** when the viewed pen is connected,
  **Queue for next connect** when it is known but unplugged. Custom or unlisted
  files on the viewed pen and unlisted phone backups appear beside catalog
  entries. An unloaded catalog shows one **Load catalog** button. A
  metadata-failure banner offers a retry. The query, chip and layout live in a
  hoisted `LibraryBrowseState` (`LibraryBrowseStateSaver`), so they survive
  navigation.
- **`CatalogLanguagesSheet`** is reusable by the More tab. It shows German
  (`de_DE`, *Live*) and French/Italian (*Publisher feed pending*), states that
  the choice is independent of the app's display language, and never lets the
  last language be unchecked. The CSV is the `de_DE` feed, so selecting FR or IT
  alongside DE keeps every German title and shows an honest notice. Selecting
  only pending languages hides publisher titles behind a notice; custom pen
  files stay visible.
- **`TitleDetailScreen`** shows a large cover, the title, product type, age,
  size, an **N editions ▾** button (`EditionSwitcherSheet`) and, for custom or
  unmatched titles, **Add/Change local photo cover** (`CoverPhotoSheet`).
  The primary area follows `resolvePrimaryTitleAction`:
  - **TRANSFERRING:** an inline progress card with stage, percent, cooperative
    **Cancel** by transfer ID, or the queue position while waiting. The user is
    never sent to a Transfers screen.
  - **INSTALLED:** *Installed on Pen*, then **Remove…**, which opens the
    destructive verified-backup `ActionConfirmSheet`. Remove is disabled while
    the pen is disconnected. The shared support file shows *Protected*.
  - **INSTALL_NOW:** one **Put on pen (size)** button with a one-line
    Transfer-only / Keep-downloads / saved-copy subtitle and a space warning.
  - **QUEUE_FOR_PEN:** an unplugged card with **Queue for next connect**.
  - **QUEUED_FOR_PEN:** a warm card with **Remove from queue**.
  - **RESTORE_OFFLINE:** **Restore to pen (Offline)** from a verified backup.

  **Audio language.** A book published as one file per language
  (`CatalogLanguageVariants`, from every cached catalog including inactive
  ones) gets an *Audio language* section with one chip per language. The
  shown language is selected, and the language on the viewed pen has a check
  and is announced as "on the pen". Tapping another chip shows that variant
  through `AppNavigator.replace`, which swaps the top Title Details route, so
  Back still returns to the Library. `buildTitleDetailModel` resolves the
  variant from `cachedCatalog` and `cachedEntryLanguages` even when its
  language is not browsed. When another language of the book is on the
  connected, writable pen, the INSTALL_NOW / RESTORE_OFFLINE area becomes a
  notice ("The German version is on Pen 1 …", plus the D22 adaptation
  sentence when it applies) with **Switch to <language>**. That button opens
  a destructive `ActionConfirmSheet` listing the backup, removal, install and
  read-back steps, then queues `ManagerApp.switchBookLanguage`
  ([contract](pen-storage.md#per-book-language-switch-android)). The sheet
  says the old file is backed up to the phone first and stays in Phone copies
  if the switch fails or is canceled; it does not promise an automatic
  rollback. The Library card for such a title shows no `+`, and Phone copies
  → **Restore backup** is unavailable for it (the switch is the only write).

  A file without a catalog entry explains that it can't be downloaded. Pen
  checkboxes (**All pens** plus one per pen: *On pen*, *Queued*, *Not
  selected*) appear only when `knownPenCount > 1`; a pen that already has the
  file stays checked and disabled. **File details** (`FileDetailsSheet`)
  shows the filename, audio ID, catalog version, product type, each edition's
  article and its verified ISBN and pages (loading or unavailable when unknown),
  the pen file date and backup date, with the honest-dates note. **Phone
  copies** (`PhoneCopiesSheet`) replaces the old item-list `AlertDialog`. It
  has a filled **Save a phone copy** (Keep downloads only), a tonal **Restore to
  pen**, and outlined destructive **Delete phone download** / **Delete pen
  backups** buttons, each confirmed in a destructive sheet.
- Callbacks are grouped in `TitleDetailActions`; every write stays the caller's
  to queue through the existing destination checks. Inline progress joins by
  filename and audio ID. `ManagerApp.cancelTransfer(id)` cancels the item
  displayed by the card. A pen, file, or copy change closes a pending
  confirmation. `ManagerApp.deleteTitleBackups` scopes the delete to the
  confirmed filename and audio ID, including any corroborated legacy spelling.
  `setCoverOverride` / `removeCoverOverride` store or delete a local cover
  photo off the main thread. The picker callback uses the filename supplied
  at launch, including the catalog spelling for a matched legacy pen filename.
- Copy lives in string resources (EN/DE/FR/IT since Slice 6), read through
  `ui/LibraryCopy.kt`.
- `LibraryScreensTest` runs every case in Light and Dark; see
  [device smoke](device-smoke.md#compose-ui-tests).

### Sync Review, More and the MainActivity cutover (M3 Slice 5)

- **`MainActivity`** is a thin host: `setContent { PenLibraryTheme(theme) {
  PenLibraryApp(...) } }` with edge-to-edge bars whose icon contrast follows the
  in-app theme. It keeps the ActivityResult launchers: `ACTION_OPEN_DOCUMENT_TREE`
  starting at the attached drive's root (`UsbConnection.folderIntent` /
  `pickerInitialUri`), persisted read/write grants, the local `.gme` picker
  (starting in Downloads, `*/*`), and the `image/*` cover photo picker. It also
  keeps the Android 13+ notification prompt on the first admitted transfer and
  the transfer-notification intent. `ManagerApp`'s 3-second foreground probe and
  the wizard's 1-second mount polling run off the UI thread and publish
  observable state. Compose keeps an in-progress rename tied to its original
  profile. `FLAG_KEEP_SCREEN_ON`
  follows `transferQueue.isBusy || appStatus.busy`.
- **`PenLibraryApp`** routes every screen through `AppNavigator` and wires each
  callback to `ManagerApp`'s existing checks. **Put on pen** calls
  `ManagerApp.putOnPen`: a saved phone copy installs directly. Without one,
  Transfer only downloads a temporary copy (`downloadAndInstall`), and Keep
  downloads queues a single transfer that saves a verified phone copy and then
  installs it (`BookTransfers.downloadKeepAndInstall`). Opening Title Details or
  File details requests publisher pages for up to five editions, under
  `LibraryStore`'s 7-day freshness and attempt-once rules. Selection and setting
  writes wait for the shared operation worker; a busy tap shows a snackbar instead
  of being dropped silently. Failed scans, saves and transfers are announced once.
- **`SyncReviewScreen`** renders `buildSyncReviewModel` (`PenPlan.create` on the
  profile and its targets). It lists the titles to add with their total size and
  whether each one is ready offline or needs a download. It counts the titles
  already installed. Filename, legacy-spelling and competing-version conflicts
  are listed as refused. A note says that extra files on the pen stay in place.
  The filled **Sync N titles** button is enabled only for the live pen of this
  exact profile, when it is the viewed profile, has a recognized serial, matches
  the live session fingerprint, has no conflicts, fits with the 1 MiB margin, and
  the worker is free. Otherwise a card explains the reason (offline, a different
  pen, unverified serial, changed session, conflicts, space, busy or demo).
  `BookTransfers.applySelection` still rechecks everything before writing.
- **`MoreScreen`** (from `buildMoreScreenModel`):
  - **Automatic loading** (per viewed pen, off by default): *Auto-install queued
    titles on connect* and *Auto-load child-tapped missing books*.
  - **Catalog & language**: the Catalog Languages sheet (independent of the app
    language), an App language sheet (Device language / English / Deutsch /
    Français / Italiano, through `UiText` and an activity recreate), and a
    System/Light/Dark appearance selector bound live to `ThemePreference`.
  - **Phone storage & backups**: a retention sheet (Transfer only / Keep
    downloads), downloads vs. backups usage, and removal backups grouped by
    filename and audio ID. Each backup offers **Restore to pen** when the viewed pen has a
    verified serial and the filename is absent. The confirmation names the pen
    and expires when that connection changes. **Delete
    backup**, **Clear downloads** (backups kept) and **Delete all phone audio**
    (backups erased too) each need a destructive confirmation sheet.
  - **Tools & support**: **Install a custom .gme file**, **Forget pen**,
    **Demo mode** and **Help & about**. After the picker, the custom `.gme` flow
    reads the header and checksum off the main thread, then shows a sheet with
    the audio ID, size, destination filename and the non-overwrite result.
    Install is disabled for an unusable or existing name, too little space, or
    a duplicate or unsupported audio ID. The picker retains the connection it
    was opened for, and `installLocal` rechecks the chosen file's SHA-256
    before writing. Forget pen is only for a known,
    unplugged pen and deletes only the local profile.
- **`HelpAboutScreen`** shows the setup steps, the local-only privacy
  explanation, privacy and source links, the version name, and a viewer for the
  bundled `NOTICE.txt` and license texts.
- The legacy imperative views, `DrawerLayout` dependency, `UiIcon`/`IconDrawable`
  and `CoverView` are removed. No `AlertDialog` is used in app code.
- Copy lives in string resources (EN/DE/FR/IT since Slice 6), read through
  `ui/MoreCopy.kt`. `AppFlowTest` runs the Sync Review, More, local `.gme` and Help
  cases in Light and Dark, and `MainActivityDemoFlowTest` launches the real
  activity in demo mode; see [device smoke](device-smoke.md#compose-ui-tests).

### End-to-end checks and visual polish (M3 Slice 7)

- **Read-only demo actions explain themselves.** In the demo, **Put on pen** on
  Title Details and the Library `+` stay tappable and show the localized
  *This is a sample library…* notice; nothing is queued or written. Previously
  Title Details showed a disabled button without a reason, and the Library `+`
  asked to "connect and scan" the demo pen that is shown as connected. Remove…
  on an installed demo title shows the same notice after its confirmation.
  The Pen Home waiting-title install button also shows the read-only notice.
  Demo pens report a sample 3.8 GB capacity so Pen Home shows the storage meter.
- **Pen Home at large font.** The hero allows the Rename button to move
  below the pen identity when space is tight. The storage glance wraps the
  installed count and estimated remaining titles onto separate lines as
  needed, including at 150% font in a 320dp-wide window.
- `ComposeE2eTest.kt` covers every UI language, 150% font in a 320dp frame in
  Light and Dark, and a real-activity demo walk through Library Grid/List, Put
  on pen, Remove…, Appearance, Catalog languages, App language (Italiano
  and back) and Help & about. [Device smoke](device-smoke.md#compose-ui-tests)
- `scripts/store_screenshots.py` drives this 3-tab UI for Play screenshots and
  the local visual tour; see [store](../../store/README.md).
