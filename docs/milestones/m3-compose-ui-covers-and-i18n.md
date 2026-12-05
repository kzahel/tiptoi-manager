# M3: Modern Compose UI, Library Covers & DE/FR/IT/EN

Status: **Implementation complete (Slices 1–7, 2026-12-05); acceptance open.**
Slices 1–6 are committed on `main` and Slice 7 is in the audited working tree.
The plan stays active until physical Pixel and pen acceptance and the two gaps
below close.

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
3. Localize the app in **English, German, French, and Italian** and support
   independent catalog-language selection. German is live. FR/IT require a
   usable publisher feed.
4. Exercise the Compose UI with synthetic screen models and the read-only demo.
   Verify the storage path separately through the debug SAF provider and
   refresh the localized Play screenshots.

## Progress

### Slices 1–5 — Foundations and Compose cutover (2026-12-05)

| Slice | Delivered |
| --- | --- |
| 1 (`92f06f0`) | JVM-testable UI decisions, read-only download-log and capacity support, and Transfer only as the new-install default. |
| 2 (`d701a0a`) | Material 3 Light/Dark shell, three tabs, `AppNavigator`, observable state bridge, shared sheets and transfer pill. |
| 3 (`c2f838b`) | Guided Connect, Pen Home, Pen Storage and Compose cover loading. |
| 4 (`5e0c279`) | Uncapped Library grid/list, Title Details, inline transfers, Catalog Languages and app-private cover photos. |
| 5 (`9b11eea`) | `MainActivity` cut over to Compose. Sync Review, More, Help & about and real-activity demo coverage landed. The legacy Views and drawer were removed. |

### Slice 6 — Italian UI, full EN/DE/FR/IT copy & catalog-language seam (2026-12-05)
- All interim English Compose copy (`PenCopy`, `LibraryCopy`, `AppCopy`,
  `SyncCopy`, `MoreCopy`, `HelpCopy`, wizard emphasis) moved into string
  resources. Counts use plurals. The `*Copy` objects are now typed getters
  over `UiText` `t`/`p`, so the screens and androidTests read the same text
  in the current app language. Changing More → App language
  (System / English / Deutsch / Français / Italiano) recreates the activity,
  so every visible screen recomposes in the new language. Pre-API-33
  lookups reuse one configuration context per language tag.
- Italian (`it`): `values-it/strings.xml` (all 672 resources, one/many/other
  plurals), `localization/terminology/it.json`, `locales.json`,
  `locales_config.xml`, `AppLocales.SUPPORTED`, `AppLanguage.ITALIAN`.
  `i18n.py --locale` choices come from `locales.json`. DE/FR received all new
  strings, and the four new terms (title, board game, transfer only, library)
  were added to all three terminology files. Single-session author checks are
  recorded for de/fr/it (`claude-opus-5-5-slice6`). Independent translation
  review remains open.
- Catalog seam: `PublisherUrls.catalogUrl(CatalogLanguage)`, a live-only
  allowlist, per-language caches (German keeps `catalog.json`), and
  `LibraryStore.refresh(selected)`. A refresh fetches `de_DE` only and adds
  an honest localized note for selected FR/IT feeds. See
  [book metadata](../topics/book-metadata.md#network-and-local-caches).
- Tests: `UiTextTest` (Italian tag parsing, catalog/locale-config parity),
  `BookMetadataTest` (routing, allowlist, zero requests for FR/IT),
  `MoreScreenModelTest` (five language choices), and
  `scripts/test_localization_locales.py` (`i18n.py check` passes for de/fr/it).

### Slice 7 — End-to-end Compose suite, Play screenshots & visual audit (2026-12-05)
- `ComposeE2eTest.kt` adds `ComposeLocaleE2eTest` (EN/DE/FR/IT through
  per-app locales: tab bar + Pen Home, first run + Connect Allow step, Library
  Grid/List + Title Details, More + App language sheet + Help & about, and a
  format sweep of every string and plural resource), `ComposeLargeFontE2eTest`
  (150% font in a 320dp frame; Light/EN, Dark/EN, Light/DE, Dark/FR, Dark/IT;
  primary actions inside the frame, unclipped, clickable, with 48dp touch
  targets including Material icon buttons) and
  `MainActivityE2eTest` (real activity in the demo: Grid/List, read-only notices
  for install and removal, Dark appearance, Catalog languages, App language
  → Italiano and back, and Help & about with settings restored).
  See [device smoke](../topics/device-smoke.md#compose-ui-tests).
- Pen Home allows its identity and Rename button to wrap, and its storage
  glance wraps the *installed* / *more titles fit* line at large font. Demo
  **Put on pen** (Title Details and Library `+`) and **Remove…** show a
  read-only notice. Demo pens carry sample capacity for the storage meter.
  See [navigation](../topics/navigation.md#end-to-end-checks-and-visual-polish-m3-slice-7).
- `scripts/store_screenshots.py` now drives the 3-tab Compose UI (labels come
  from the app's string resources; fresh app data; demo via More › Demo mode;
  `it-IT` captions; `--tour`, `--dark`, `--font-scale`, `--package`), with
  offline `scripts/test_store_screenshots.py`. `store/{en-US,de-DE,fr-FR}/phone`
  hold five new framed captures each (Connect Allow step, Library grid, Title
  Details, Pen Home, Library in Dark). The listings' demo pointer and step 3
  now name More › Demo mode and **Put on pen**. There is still no Italian Play
  listing; Italian captures are local review only.
- Final build, emulator, localization and store results are recorded in
  [the M3 acceptance ledger](../acceptance.md#m3-final-compose-audit--2026-12-05).

## Acceptance & Retirement

- Physical acceptance is pending. Verify the Compose connect and grant flow,
  verified write/read-back and physical book playback on a Pixel with a
  fourth-generation pen. Repeat the single-pen flow with a household parent.
- Close [`../../gaps/single-pen-flow-complexity.md`](../../gaps/single-pen-flow-complexity.md)
  and [`../../gaps/catalog-german-only-and-cover-coverage.md`](../../gaps/catalog-german-only-and-cover-coverage.md).
  The browse 80-item-cap / full-rerender gap closed with the Slice 5
  `MainActivity` cutover to the uncapped Compose Library.
- Update [`../architecture.md`](../architecture.md), [`../topics/navigation.md`](../topics/navigation.md),
  and archive this plan to `archive/`.
