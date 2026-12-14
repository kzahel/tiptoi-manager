# M4: iOS Hardware Spike & App

Status: **iOS `v0.5.0` approved for distribution on the [Apple App Store](https://apps.apple.com/app/pen-library-for-tiptoi/id6846843193) (2026-12-14).**
`PenLibraryCore` and the SwiftUI app passed simulator checks and end-to-end
testing on an iPhone SE (3rd gen) with a powered Apple Lightning to USB 3
Camera Adapter and a fourth-generation tiptoi pen (2026-12-12–13).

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
- **3.1–3.3 Core & SwiftUI MVP (complete 2026-12-11):** Implemented
  `ios/PenLibraryCore` (shared test vectors, `PosixPenVolume`, `PenStorageCore`,
  stores, `TransferQueue`, `BookTransferCoordinator`, `SecureHttpTransport`,
  `CoverCache`) and `ios/PenLibraryApp` (`xcodegen` project, 3-tab SwiftUI UI,
  Light & Dark mode, live EN/DE/FR/IT localization via `scripts/ios_i18n.py`,
  bundled `THIRD_PARTY_NOTICES.md`, unit & simulator UI tests).
- **3.4 Physical iPhone SE verification without pen (complete 2026-12-11):**
  Verified signed build + 18 on-device unit tests, live anonymous DE catalog &
  cover caching, cold-relaunch offline cache, Light/Dark & EN/DE/FR/IT live
  switching, Demo mode, real `UIDocumentPickerViewController` + zero-tap
  bookmark reconnect + `F_NOCACHE` (`2/2`) + exclusive finalization on APFS
  (`renameUsedExclusivePrimitive = true`) + backup-before-delete /
  offline restore + `.fileImporter` custom `.gme` + no-overwrite refusal +
  146.9 MB background-transition & cooperative cancellation against a disposable
  synthetic folder, and fixed real-device SE/iOS 27 Liquid Glass UI defects
  ([acceptance](../acceptance.md#m4-slice-34--physical-iphone-se-verification-without-physical-pen--2026-12-11)).
- **Physical-pen end-to-end verification (2026-12-12–13):** On iPhone SE,
  verified staged FAT32 writes, USB read-back SHA-256, bookmark reconnect,
  verified backup and offline restore, and playback of German and adapted
  French catalog audio on a fourth-generation German pen.
  [Acceptance record](../acceptance.md#physical-iphone-se--4th-gen-pen-playback-cross-language-adaptation--foreground-usb-recovery--2026-12-13)
- **Release provenance (2026-12-14):** Apple approved iOS `v0.5.0 (1)`
  for distribution on the App Store (app ID `6846843193`).
  [App Store listing](https://apps.apple.com/app/pen-library-for-tiptoi/id6846843193)
- **Hardware follow-ups:** USB-C iPhone/iPad confirmation, second-pen
  multi-pen flows, and broader physical playback coverage across catalog
  languages.
