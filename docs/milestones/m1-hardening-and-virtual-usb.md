# M1: Hardening, Storage Seam & Virtual USB Testing

Status: **Planned (Next)**. Target: establish rock-solid safety seams,
automated virtual-USB test coverage, reliable background transfers, and
catalog/cover research *before* migrating the UI in M3.

Related: [`../architecture.md`](../architecture.md),
[`../topics/usb-connection.md`](../topics/usb-connection.md),
[`../topics/book-metadata.md`](../topics/book-metadata.md),
[`../../gaps/no-virtual-usb-ci-testing.md`](../../gaps/no-virtual-usb-ci-testing.md),
[`../../gaps/transfers-require-foreground-and-no-queue.md`](../../gaps/transfers-require-foreground-and-no-queue.md).

## Goals

1. Make every safety-critical storage operation (scan, install, restore,
   backup-before-delete, multi-pen swap, fault recovery) testable in
   milliseconds on JVM and end-to-end on CI emulators without a physical pen.
2. Replace `ManagerApp`'s single-slot blocking operation worker with a clean
   repository/state layer and a cancelable, multi-item transfer queue that
   survives app backgrounding.
3. Gather concrete facts on Ravensburger French/Italian catalog endpoints and
   cover hit-rates so M2 mocks and M3 implementation are grounded in real data.

## Slices

### Slice 1 — `PenVolume` storage abstraction & JVM `FakePenVolume` *(Landed)*
- Extract a minimal `PenVolume` interface from `PenStorage.kt` (directory
  listing with modified dates/flags, input stream read, staged file creation,
  `writeSynced` output + `fsync`, rename, delete, free-space reporting) plus
  `LocalStorageOps`.
- Implement `SafPenVolume` wrapping the existing `ContentResolver` /
  `DocumentsContract` / `Os.fstatvfs` behavior with zero behavior change.
- Implement `FakePenVolume` in JVM tests with controllable virtual pens (valid
  64-byte `.tiptoi.log`, synthetic valid `.gme` files, free-space limits) and
  injectable faults:
  - Hot-plug / detach / swap between Pen A and Pen B mid-session.
  - Mid-transfer disconnect, read-back SHA-256 mismatch, insufficient space.
  - Provider refusing rename, provider mutating filename, legacy Latin-1
    duplicate collision, pre-existing destination appearing mid-transfer.
  - Removal backup failure before delete vs. delete failure after verified
    backup.
- **Gate:** `./gradlew :app:testDebugUnitTest :app:lintDebug :app:assembleDebug`
  with comprehensive JVM storage-safety suite passing.

### Slice 2 — CI-run Android `FakePenDocumentsProvider` (Virtual USB SAF Fixture)
- Add a debug/androidTest-only `DocumentsProvider` backed by app-local
  synthetic pen directories (never shipped in `release` APKs!).
- Allow instrumentation tests to attach, swap, disconnect, or set free-space
  limits on virtual pens exposed through Android's real `DocumentsContract` /
  `ContentResolver` stack.
- Add automated instrumentation tests exercising `SafPenVolume` + `PenStorage`
  end-to-end: scan, install + read-back, refuse overwrite, remove with backup,
  offline restore, multi-pen profile recognition, and disconnect handling.
- Wire the instrumentation test suite into CI (emulator job) so regressions
  fail PRs/main automatically.
- **Gate:** Green instrumentation run on Android emulator + release APK
  verified not to declare the debug `DocumentsProvider`.

### Slice 3 — State extraction & cancelable foreground TransferQueue
- Pull pen session, catalog/metadata, profile, and phone-storage state out of
  `ManagerApp.kt` into focused Kotlin repositories exposing `StateFlow` (or
  observable state holders) ready for Compose in M3.
- Build a sequential, cancelable `TransferQueue` (multiple queued
  downloads/installs/removals/restores; clean cancellation cleans up `.part`
  staging files and preserves completed items).
- Add an Android foreground service + progress notification during active
  transfers (with appropriate `foregroundServiceType="dataSync"` / notification
  handling for API 26–36) so switching apps no longer risks killing a transfer.
- Keep existing `MainActivity` working cleanly on top of the new state layer so
  we can ship stability improvements before M3 if desired.
- **Gate:** Unit tests for queue ordering, cancellation, failure isolation,
  and `.part` cleanup + emulator smoke check.

### Slice 4 — Catalog locales (FR/IT) & cover-coverage research spike
- Investigate Ravensburger's public CSV feeds and `ttapiv2` locale endpoints
  (`de_DE`, `fr_FR`, `it_IT`, etc.) using read-only checks and `references/`.
- Measure current cover hit-rate against `tiptoi2.csv` and categorize misses:
  - Missing from `ttapiv2` (older/out-of-print titles)
  - Hidden by strict multi-edition title disagreement (`distinct().size > 1`)
  - Filename normalization / encoding mismatches
  - Companion / figure / support files
- Document findings in [`../topics/book-metadata.md`](../topics/book-metadata.md)
  and [`../topics/research.md`](../topics/research.md) (sanitized counts and
  endpoint schemas only; no copyrighted payloads committed).

## Acceptance & Retirement

- All 4 slices verified with unit + emulator checks (and a read-only sanity
  check on a real pen before any Play release).
- Close [`../../gaps/no-virtual-usb-ci-testing.md`](../../gaps/no-virtual-usb-ci-testing.md)
  and [`../../gaps/transfers-require-foreground-and-no-queue.md`](../../gaps/transfers-require-foreground-and-no-queue.md).
- Update [`../architecture.md`](../architecture.md) and archive this plan to
  `archive/`.
