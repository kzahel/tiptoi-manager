# M1: Hardening, Storage Seam & Virtual USB Testing

Status: **Slices 1–4 landed (retirement pending)**. Target: establish rock-solid safety seams,
automated virtual-USB test coverage, reliable background transfers, and
catalog/cover research *before* migrating the UI in M3.

Related: [`../architecture.md`](../architecture.md),
[`../topics/usb-connection.md`](../topics/usb-connection.md),
[`../topics/book-metadata.md`](../topics/book-metadata.md),
[`../topics/device-smoke.md`](../topics/device-smoke.md),
[`backlog.md`](backlog.md#engineering--hardware-compatibility).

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

### Slice 2 — CI-run Android `FakePenDocumentsProvider` (Virtual USB SAF Fixture) *(Landed)*
- A private debug-only `DocumentsProvider` exposes synthetic fixtures through
  Android's real `DocumentsContract`, `ContentResolver`, and file descriptors.
- The suite covers scans and free-space fallback, verified installs and
  restores, refusal to overwrite, removal with verified backups, provider
  faults, same-tree profile recognition and stale-write refusal, and detach.
- Preview and release CI run the virtual SAF suite and demo write guards on
  Android 35. Both workflows check the release merged manifest for isolation.
- **Gate passed locally.** Both emulator runs returned `INSTRUMENTATION_CODE: -1`
  and the release manifest excluded the provider. Cable compatibility and
  playback require physical acceptance. [Device smoke](../topics/device-smoke.md)

### Slice 3 — State extraction & cancelable foreground TransferQueue *(Landed)*
- `PenSessionStore`, `LibraryStore` and `PhoneStorageStore` publish snapshots
  through `ObservableState`. `ManagerApp` exposes the existing UI and smoke-runner
  entry points, including demo write guards.
- `TransferQueue` runs content transfers in FIFO order and records their
  outcomes. Cooperative cancellation cleans up staging, preserves verified
  backups, and leaves finalized books in place. Queued pen writes recheck the
  approved destination.
- Android's data-sync foreground service shows progress and opens Transfers
  from the notification. In-app cancellation and the foreground service work
  with notification access disabled.
- **Gate:** JVM ordering, failure isolation and cancellation tests, plus
  foreground-service and demo-write-guard smoke checks on Android 35.
  [Acceptance](../acceptance.md#m1-slice-3--foreground-transfer-queue)

### Slice 4 — Catalog locales (FR/IT) & cover-coverage research spike *(Landed 2026-12-04)*
- The pinned desktop reference and read-only endpoint checks established the
  app OAuth flow, locale responses and limits of the public station CSV.
  [Catalog and locale audit](../topics/research.md#catalog-and-locale-audit-2026-12-04)
- The app parsed **321** GME entries. The HTTP 200 metadata responses
  contained no products, so the JVM replay verified the empty-cache fallback.
  A populated snapshot is still needed to quantify cover hits and
  multi-edition recovery. The measured file groups and recommended M2/M3
  handling are recorded in the
  [cover audit](../topics/book-metadata.md#m1-slice-4-coverage-audit-2026-12-04).

## Acceptance & Retirement

- Slices 1–3 have unit and emulator checks. Slice 4 has read-only HTTP and
  JVM parser evidence. A read-only sanity check on a real pen is required
  before a Play release.
- Update [`../architecture.md`](../architecture.md) and archive this plan to
  `archive/`.
