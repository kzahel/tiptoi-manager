# M3: Modern Compose UI, Library Covers & DE/FR/IT/EN

Status: **Queued** (starts once M1 storage/queue foundations and the M2 UX
baseline are approved).

Related: [`../architecture.md`](../architecture.md),
[`archive/m1-hardening-and-virtual-usb.md`](archive/m1-hardening-and-virtual-usb.md),
[`m2-ux-mocks-and-baseline.md`](m2-ux-mocks-and-baseline.md),
[`../topics/book-metadata.md`](../topics/book-metadata.md),
[`../../scripts/LOCALIZATION.md`](../../scripts/LOCALIZATION.md).

## Goals

1. Migrate the Android UI layer from imperative `MainActivity.kt` Views to
   **Jetpack Compose + Material 3** with full **Light and Dark mode** support,
   implementing the approved M2 design baseline.
2. Deliver a fast, visual Library with real covers, cover grid/list views,
   filters, improved publisher cover matching, clean fallbacks, optional local
   cover photos for unmatched/custom books, and zero 80-item browse cap.
3. Expand app localization to **English, German, French, and Italian** (and
   integrate FR/IT publisher catalogs based on M1 Slice 4 findings).
4. Cover all core UI flows with automated **Compose UI tests** backed by M1's
   `FakePenVolume` and updated multi-locale Play screenshot scripts.

## Planned Slices

### Slice 1 — Compose + Material 3 shell, theming & navigation
- Add Jetpack Compose BOM, Material 3, Compose Navigation, and lifecycle
  ViewModel/StateFlow dependencies to `android/app/build.gradle.kts` (keeping
  minSdk 26 / targetSdk 36 and clean APK licenses/notices).
- Implement Material 3 Light & Dark theme (system default + manual override in
  Settings), adaptive edge-to-edge insets, and the approved M2 top-level
  navigation shell.
- Wire Demo mode and the floating/expandable Transfer Queue bar.

### Slice 2 — Pen home, Guided Connect & Storage screens
- Implement the simplified single-pen home (with progressive multi-pen switcher
  when 2+ pens exist), visual storage bar, sortable installed books
  (`LazyColumn`), safe removal with verified backup confirmation, and one-tap
  "Install X missing books" prompt for known pens with pending selections.
- Migrate the 3-step Guided USB Connect wizard and multi-pen review/selection
  screens.

### Slice 3 — Visual Library, Cover Grid & Improved Cover Pipeline
- Implement `LazyVerticalGrid` / `LazyColumn` browse & downloads screens with
  instant search, filter chips, and no 80-item cap.
- Upgrade image loading (clean async Compose cover loader with bounded memory +
  64 MiB disk cache, smooth fade-in, distinctive fallback art).
- Apply M1 Slice 4 cover-matching improvements (multi-edition representative
  cover + edition chooser in Book Details, filename normalization).
- Add optional local user cover photo attachment (stored in app-private cover
  overrides; never uploaded or written to the pen) for custom `.gme` or
  unmatched books.
- Implement one-tap Install from Browse/Book Details feeding the M1
  `TransferQueue`.

### Slice 4 — Italian (`it`) localization & multi-language catalogs
- Add Italian (`it`) terminology, strings, and Store listing metadata through
  `scripts/i18n.py` and `scripts/check_store.py` alongside EN/DE/FR.
- Wire FR/IT publisher catalog/metadata feeds (per M1 Slice 4 findings) with a
  clear catalog-language selector so Swiss/French/Italian families can browse
  and download books in their language(s).
- Update `scripts/store_screenshots.py` for the new Compose UI and capture
  reviewed Play screenshots across EN/DE/FR/IT (light + dark checks).

### Slice 5 — Compose UI test suite & physical pen acceptance
- Add automated Compose UI tests driving the full app against `FakePenVolume`
  (first connect, browse/filter, one-tap install, multi-book queue, cancel,
  remove + backup + restore, multi-pen sync, dark mode, large font).
- Perform physical Pixel + 4th-gen pen verification and record results in
  [`../acceptance.md`](../acceptance.md).

## Acceptance & Retirement

- Unit tests, lint, Compose UI tests, CI `FakePenDocumentsProvider` emulator
  tests, `scripts/i18n.py check`, `scripts/check_store.py`, and physical-pen
  read/write acceptance all pass.
- Close [`../../gaps/single-pen-flow-complexity.md`](../../gaps/single-pen-flow-complexity.md)
  and [`../../gaps/catalog-german-only-and-cover-coverage.md`](../../gaps/catalog-german-only-and-cover-coverage.md).
  The browse 80-item-cap / full-rerender gap closed with the Slice 5
  `MainActivity` cutover to the uncapped Compose Library.
- Update [`../architecture.md`](../architecture.md), [`../topics/navigation.md`](../topics/navigation.md),
  and archive this plan to `archive/`.
