# M4: iOS Hardware Spike & App

Status: **In progress (Slice 1 started — 2026-12-09)** — physical pen mounting
in iOS Files is verified on iPhone SE (3rd generation) with a powered **Apple
Lightning to USB 3 Camera Adapter**; app-side picker, dotfile, write/rename,
and bookmark checks are next.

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
2. **Dotfile & inventory visibility:** Once the user picks the pen's root
   volume, can `FileManager` read hidden `.tiptoi.log` (64 bytes), enumerate
   `.gme` headers, and query available volume capacity?
3. **Verified write & rename:** Can the app write a `.tiptoi-manager-*.part`
   file, flush/sync, read back SHA-256, and atomically rename to `.gme` on the
   FAT32 volume without iOS Files interference?
4. **Bookmark persistence:** Does a security-scoped bookmark survive unplug and
   replug, or must the user re-select the pen volume each time? (Directly
   shapes the iOS connect UX.)
5. **Background limits:** Confirm screen-awake (`isIdleTimerDisabled`) and
   background-task behavior during multi-tens-of-MB copies.

Record findings in [`../acceptance.md`](../acceptance.md) and a new
`docs/topics/ios-host.md`.

### Slice 2 — Core Sharing Decision (KMP vs. Native Swift)
After Slice 1 succeeds, decide whether to:
- **Option A — Kotlin Multiplatform (KMP) shared `core` module:** Share pure
  domain logic (GME parser/checksum, `.tiptoi.log` identity, CSV/metadata
  parsing, sync planner, backup manifest format) across Android (Compose) and
  iOS (SwiftUI).
- **Option B — Native Swift core:** Port the ~800 lines of pure domain logic to
  Swift for simpler Xcode-only builds and native Swift concurrency, kept in
  sync via shared fixture test vectors.

Record the choice in [`../decisions.md`](../decisions.md).

### Slice 3 — iOS MVP (Mirroring Approved M2/M3 UX)
- Implement the same offline-first, non-overwriting, backup-before-delete
  experience in SwiftUI (Light & Dark mode, DE/FR/IT/EN) backed by the Slice 1
  storage layer and virtual-folder unit tests.
- Set up TestFlight / App Store release provenance separate from Android
  credentials.
