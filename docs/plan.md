# Pen Library Plan

Updated: **2026-12-12**. Active and queued plans live in
[`milestones/`](milestones/), finished plans in
[`milestones/archive/`](milestones/archive/), architecture and invariants in
[`architecture.md`](architecture.md), subsystem contracts in
[`topics/`](topics/README.md), decisions in [`decisions.md`](decisions.md),
and open defects/limitations in [`../gaps/`](../gaps/README.md).

## Status

| Track | Status | Docs |
| --- | --- | --- |
| **M0 Initial Android Spike & Play Launch (`v0.1.0`–`v0.2.2`)** | **Shipped** on Google Play (EN/DE/FR UI, DE catalog, SAF USB, backups, multi-pen) | [archive](milestones/archive/m0-initial-spike.md) · [acceptance](acceptance.md) · [play](topics/play-publication.md) |
| **M1 Hardening, Storage Seam & Virtual USB Testing** | **Landed** (Slices 1–4 merged; 82 JVM tests, Android 35 virtual-USB SAF CI suite, foreground `TransferQueue`, FR/IT & cover audit) | [archive](milestones/archive/m1-hardening-and-virtual-usb.md) · [architecture](architecture.md) · [acceptance](acceptance.md) |
| **M2 Interactive UX/UI Mocks & Design Baseline** | **Baseline approved** (2026-12-05) and implemented by M3 — 3-tab navigation, guided connect, covers, dark mode, progressive multi-pen | [m2](milestones/m2-ux-mocks-and-baseline.md) · [navigation](topics/navigation.md) |
| **M3 Modern Compose UI, Library Covers & DE/FR/IT/EN** | **Verified on Android 35 emulator (2026-12-12)** — 209 JVM tests, 118 Android Compose UI/E2E tests, `virtualUsbSuite`, `demoReadOnly`, and all 5 hosted locales (`tiptoi.graehlarts.com`) + offline cached reload passed. **Open** — physical Pixel + 4th-gen pen in-place upgrade, multi-locale install/playback, and Play `v0.5.0` release. | [m3](milestones/m3-compose-ui-covers-and-i18n.md) · [acceptance](acceptance.md#hosted-5-locale-catalog--cross-platform-verification--2026-12-12) · [metadata](topics/book-metadata.md) |
| **M4 iOS Hardware Spike & App** | **Physical iPhone SE + real 4th-gen pen E2E verified (2026-12-12)** — `PenLibraryCore` (96 tests) + `PenLibraryApp` (21 simulator tests) verified on physical iPhone SE (iOS 27.2.1) with all 5 hosted locales (`tiptoi.graehlarts.com`), real Files picker on 4th-gen pen (`lifs` FAT32, 68 titles, `0` header errors), zero-tap bookmark reconnect across cold relaunch & unplug/replug, staged write (`Write refreshed inode = true`), `4/4` `F_NOCACHE` read-back, coordinated FAT32 rename, duplicate refusal, verified backup-before-delete, offline restore, and clean teardown. **Open** — real catalog book install + physical audio playback and TestFlight / App Store provenance | [m4](milestones/m4-ios-spike-and-app.md) · [ios-host](topics/ios-host.md) · [acceptance](acceptance.md#hosted-5-locale-catalog--cross-platform-verification--2026-12-12) |
| **Growth & Support Prompts** | **Queued soon** — gentle Play review, partner/friend share, and optional support prompts gated on real-pen install success (`LocalUsageStats` on-device counters landed) | [backlog](milestones/backlog.md#next-up-near-term) · [architecture](architecture.md) |
| **Backlog** | **Deferred** — Guest/party quick-load, missing-book tap auto-load, custom print-out kits, `libaums` fallback | [backlog](milestones/backlog.md) · [custom books](topics/custom-books.md) |

## 1. Motivation

Pen Library started out of practical parent frustration: a tiptoi Wi-Fi
charging station stopped syncing for months, and short bursts of troubleshooting
between family life never fixed it. Getting it working eventually took hours of
debugging—plugging the pen in and out and staring at status LEDs—just to load a
few audio files that already sit publicly on Ravensburger's CDN.

Adding a book to a pen should not require fighting station Wi-Fi, installing a
desktop app, or juggling a mobile browser and a file manager. A fourth-generation
pen exposes standard USB mass storage, which makes a direct, account-free phone
utility practical.

What started as a quick spike is now live on Google Play (`v0.2.2`) with real
organic adoption across Germany, Switzerland, Austria, and France. That real
usage means **stability and effortless basic flows come first**.

## 2. Goals

1. **"Plug in, tap OK, done" for the everyday parent.** Connecting a pen should
   feel effortless: recognize the pen, clearly show what is installed and how
   much space is free, and let a parent install a book (or sync missing books)
   in one tap without navigating a maze of screens.
2. **Rock-solid safety and reliability.** Never overwrite existing files,
   verify every download and USB write with read-back checks, require a verified
   phone backup before removing a pen file, and keep transfers reliable even
   when switching apps.
3. **Visual, browsable library.** Real book covers, cover-forward grid/list
   browsing, series/age filters, clean fallback artwork for older/unmatched
   titles, and no artificial 80-item list cap.
4. **Multilingual support for DACH + France + Italy.** Polished English,
   German, French, and Italian UI localization, plus multi-language catalog
   support where Ravensburger feeds exist.
5. **Clean multi-pen and future extensibility.** Keep shared family shelves and
   per-pen additions easy for multi-pen households without complicating the
   single-pen experience; keep clean seams for guest/party quick-load,
   missing-book tap detection (if hardware-verified), and custom printable
   books/games.
6. **Testable without a physical pen on every commit.** Automated virtual-USB
   unit and emulator tests so we can ship UI and architecture upgrades safely
   to live Play users.
7. **Eventual iOS support.** Validate real iOS Files/USB mounting on hardware
   first, then bring the same local-first experience to iPhone/iPad.

## 3. Non-goals (for now)

- Accounts, analytics, cloud sync, user/pen uploads, or a user-data backend.
  [D21](decisions.md) permits the read-only public [catalog index](../services/catalog/README.md)
  at `tiptoi.graehlarts.com`. Audio and cover bytes come directly from
  allowlisted Ravensburger CDNs.
- Bundling copyrighted Ravensburger audio or artwork in Git or APKs.
- Claiming true least-recently-played (LRU) eviction without hardware evidence
  of playback history.
- Automatic eviction of family books, firmware flashing, or cloning `.tiptoi.log`
  between pens.
- Paid legacy media licensing.

## 4. Open questions & risks

- **Missing-book tap state:** Does tapping an uninstalled book's start symbol
  modify `system/download.log` or another USB-readable file? Needs a controlled
  hardware experiment before promising automatic "load what my child just tapped"
  prompts ([gap](../gaps/missing-book-tap-detection-unproven.md)).
- **Non-German catalogs & cover coverage.** The D21 service publishes
  last-good DE/FR/IT/NL/RU snapshots with verified audio IDs and byte sizes
  for the exact download URLs. Android (emulator) and iOS (physical iPhone SE)
  verified all five hosted catalogs live on 2026-12-12; unmatched publisher
  cover metadata and physical-pen multi-locale playback remain open.
  [Catalog gap and audit](../gaps/catalog-german-only-and-cover-coverage.md)
- **Hardware matrix:** Earlier releases exercised USB storage with a
  fourth-generation pen on Pixel 7a and Pixel 9. M3 physical acceptance,
  second-pen compatibility, reboot recovery across devices, and non-SAF
  phones (`libaums`) remain open
  ([gap](../gaps/second-pen-and-other-hardware-unverified.md)).
- **iOS USB hardware matrix:** Powered Apple Lightning-to-USB-3 Camera Adapter
  mounting, picker access, hidden `.tiptoi.log` reads, `.gme` scans, verified
  1 MiB staged writes/renames, and zero-tap security-scoped bookmark reconnect
  across relaunch and physical unplug/replug are all verified on iPhone SE
  (2026-12-09); USB-C iPhone/iPad confirmation remains optional for Slice 3
  ([ios-host](topics/ios-host.md)).
