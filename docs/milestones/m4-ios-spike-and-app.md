# M4: iOS Hardware Spike & App

Status: **Slices 1 & 2 complete (2026-12-09); ready for Slice 3 (iOS MVP)** —
all physical hardware checks (including zero-tap security-scoped bookmark
persistence across cold relaunch and physical unplug/replug) passed on iPhone SE
(3rd gen, iOS 27.2.1) with a powered **Apple Lightning to USB 3 Camera
Adapter** and a 4th-gen tiptoi pen. Core architecture decided as **Option B:
native Swift core + shared fixture test vectors** ([D20](../decisions.md)).

Related: [`../plan.md`](../plan.md), [`../architecture.md`](../architecture.md),
[`../topics/ios-host.md`](../topics/ios-host.md),
[`../topics/research.md`](../topics/research.md).

## Why a Hardware Spike First

iOS does not allow third-party apps to mount raw USB mass storage without MFi
drivers, so—just like Android SAF—an iOS app must work through the system
**Files / Document Picker (`UIDocumentPickerViewController` / SwiftUI
`.fileImporter`)** and security-scoped URLs. On Lightning iPhones, passive
USB-A adapters typically fail with *"This accessory requires too much power"*
because the pen draws bus power; a powered Lightning-to-USB-3 Camera Adapter
(with Lightning power pass-through) is required.

Before designing or building the full iOS UI, Slice 1 must prove real hardware
viability.

## Slices

### Slice 1 — Physical iOS USB Hardware Spike (Gate)
Build a minimal throwaway/prototype SwiftUI test harness and verify on a real
iPhone + 4th-gen tiptoi pen:
1. **Mounting & power (verified 2026-12-09):** Confirmed on iPhone SE (3rd
   gen, iOS 27.2.1) with the powered Apple Lightning to USB 3 Camera Adapter
   and a 4th-gen tiptoi pen. The phone charges through the adapter with no
   power-draw error, dismissing the initial iCloud prompt does not block USB
   access, and `tiptoi` mounts cleanly in iOS Files under Locations. (USB-C
   iPhone/iPad testing remains optional/separate.)
2. **Dotfile & inventory visibility (verified 2026-12-09):** After picking the
   `tiptoi` root volume, `FileManager` directly read hidden 64-byte
   `.tiptoi.log` (hashed serial + firmware/language/processor), enumerated and
   header-checked all `.gme` files (0 errors, including non-ASCII filenames and
   `WissenManage.gme`), read `system/download.log`, and queried exact capacity
   via `volumeAvailableCapacityKey` / `statfs` (note:
   `volumeAvailableCapacityForImportantUsageKey` returns `0` on external FAT32).
3. **Verified write & rename (verified 2026-12-09):** A disposable 1 MiB staged
   write (`.tiptoi-manager-spike-*.part` → `fsync` = 0 → SHA-256 read-back →
   destination-absence check → `FileManager.moveItem` → post-rename SHA-256 →
   cleanup) passed at ~1.56 MB/s write speed with zero Files interference.
   Production read-back should use POSIX `F_NOCACHE` to bypass OS buffer cache.
4. **Bookmark persistence (verified 2026-12-09):** Security-scoped bookmark
   resolution survived full app process termination and cold relaunch—both while
   the pen stayed attached and after physically unplugging the pen for ~10 s and
   replugging it (`userfsd` reused the same volume mount UUID, `resolvedStale =
   false`). iOS supports zero-tap auto-reconnect after initial folder selection.
5. **Background limits (verified 2026-12-09):** `isIdleTimerDisabled = true`
   and `beginBackgroundTask` both succeeded; active multi-tens-of-MB transfers
   must stay screen-awake in foreground and handle bounded background expiry
   cleanly.

Record findings in [`../acceptance.md`](../acceptance.md) and a new
`docs/topics/ios-host.md`.

### Slice 2 — Core Sharing Decision (Decided 2026-12-09: Option B)
Chosen: **Option B — Native Swift core + shared fixture test vectors**
([D20](../decisions.md)):
- Keeps iOS builds pure Swift/Xcode with zero Gradle/KMP toolchain bridge,
  native `CryptoKit` / `URLSession` / Swift Concurrency, and direct POSIX
  `open`/`fsync`/`F_NOCACHE` control over external `userfsd` USB storage.
- Keeps pure domain contracts (`.tiptoi.log` parsing/hashing, GME header &
  trailing checksum validation, CSV/Ravensburger catalog matching, sync
  planning, and backup manifests) aligned with Android via shared test vectors.

### Slice 3 — iOS MVP (Mirroring Approved M2/M3 UX)
- Implement the same offline-first, non-overwriting, backup-before-delete
  experience in SwiftUI (Light & Dark mode, DE/FR/IT/EN) backed by the Slice 1
  storage layer and virtual-folder unit tests.
- Set up TestFlight / App Store release provenance separate from Android
  credentials.
