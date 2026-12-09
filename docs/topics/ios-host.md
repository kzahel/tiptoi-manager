# iOS host & USB storage

Status: **M4 Slice 1 in progress** (physical USB mounting verified on
2026-12-09; app-side picker, dotfile, write, and bookmark checks pending).

Related: [`../milestones/m4-ios-spike-and-app.md`](../milestones/m4-ios-spike-and-app.md),
[`../acceptance.md`](../acceptance.md), [`../architecture.md`](../architecture.md).

## Verified hardware path (2026-12-09)

- **Phone:** iPhone SE (3rd generation), iOS 27.2.1.
- **Adapter:** Official **Apple Lightning to USB 3 Camera Adapter** with
  Lightning pass-through power connected.
- **Pen:** Fourth-generation tiptoi pen connected to the adapter's USB-A port.
- **Power & mounting:** The phone charged normally through the adapter with no
  *"This accessory requires too much power"* error. The pen mounted cleanly in
  the system **Files** app under **Browse → Locations** as an external drive
  named `tiptoi`, exposing `.gme` files (including non-ASCII German filenames)
  and `autorun.inf`.
- **First-connect prompts:** Plugging in the adapter triggered an iOS accessory
  update prompt followed by a system **"Sign in to iCloud"** dialog. Dismissing
  the iCloud dialog with **Cancel** did not interfere with USB enumeration or
  Files access.
- **Development workflow with occupied Lightning port:** Because the Lightning
  port holds the Camera Adapter during pen tests, deployment and device
  automation run over Xcode / CoreDevice `localNetwork` (Wi-Fi) from the Mac
  host.

## Slice 1 verification checklist

Browsing a mounted volume in the system Files app proves USB power and OS-level
mass-storage mounting, but does not by itself prove third-party app behavior.
The Slice 1 SwiftUI spike must still verify these contracts on the physical
device:

| Check | Status | What must pass |
| --- | --- | --- |
| USB mounting & pass-through power in iOS Files | **Verified (2026-12-09)** | `tiptoi` mounts in Files under Locations with charging active and no power-draw error. |
| Folder grant (`UIDocumentPickerViewController` / `.fileImporter`) | Pending | Selecting the `tiptoi` root volume grants a security-scoped URL where `startAccessingSecurityScopedResource()` succeeds. |
| Hidden `.tiptoi.log` & `.gme` inventory | Pending | Read-only 64-byte `.tiptoi.log` read (hashing serial without storing/logging raw serials), `.gme` header scan (`0x238b` magic + product ID at `0x14`), non-ASCII filenames, and volume free-space query (`URLResourceValues` / `statfs`). |
| Verified staged write, `fsync`, rename & cleanup | Pending | Using a disposable fixture only (never touching existing `.gme` files or `.tiptoi.log`): write `.tiptoi-manager-<id>.part`, `fsync`, full read-back SHA-256 check, destination-absence recheck, `FileManager.moveItem` rename, final read-back SHA-256, and removal of the disposable file. |
| Security-scoped bookmark persistence | Pending | Create bookmark via `url.bookmarkData(options: [])`, resolve after app relaunch, and test whether the bookmark survives physical pen unplug/replug or requires re-picking. |
| Transfer runtime limits | Pending | Confirm `UIApplication.shared.isIdleTimerDisabled` and `beginBackgroundTask` behavior for multi-tens-of-MB copies. |

## Hardware invariants carried from Android

Every iOS implementation must preserve the hard invariants in
[`../architecture.md`](../architecture.md#hard-invariants-must-not-regress):
never overwrite existing pen filenames (including legacy Latin-1 spellings),
stage writes to `.tiptoi-manager-<uuid>.part` with full read-back SHA-256
before rename, require a verified local phone backup before deleting a pen
file, key inventory by filename + audio ID, and keep `.tiptoi.log` strictly
read-only with hashed serial profiles only.
