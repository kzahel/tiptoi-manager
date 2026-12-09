# iOS host & USB storage

Status: **M4 Slice 1 complete (2026-12-09)** — physical USB mounting,
`UIDocumentPickerViewController` grant, hidden `.tiptoi.log` & `.gme` scanning,
capacity queries, verified 1 MiB staged write/rename/cleanup, security-scoped
bookmark persistence across both app cold relaunch and physical unplug/replug,
and idle-timer/background-task APIs all passed on real hardware.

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

| Check | Status | Verified evidence / contract |
| --- | --- | --- |
| USB mounting & pass-through power in iOS Files | **Verified (2026-12-09)** | `tiptoi` mounts in Files under Locations with charging active and no power-draw error. |
| Folder grant (`UIDocumentPickerViewController` / `.fileImporter`) | **Verified (2026-12-09)** | Selecting the `tiptoi` root volume returned a security-scoped `LiveFiles/com.apple.filesystems.userfsd` URL (`volumeName = "tiptoi"`, `isRemovable = true`, `isReadOnly = false`) where `startAccessingSecurityScopedResource()` succeeded. |
| Hidden `.tiptoi.log` & `.gme` inventory | **Verified (2026-12-09)** | `.tiptoi.log` appeared in directory listing and read directly (64 bytes, normalized serial hashed with `tiptoi-serial-v1:` SHA-256 without storing/logging raw serials; firmware/language/processor parsed). Every `.gme` file on the pen scanned with `0` invalid headers (`0x238b` magic + product ID at `0x14`), including non-ASCII filenames, shared audio ID groups, protected `14999` (`WissenManage.gme`), and `system/download.log`. |
| Volume capacity queries | **Verified (2026-12-09)** | `URLResourceValues` (`volumeTotalCapacityKey`, `volumeAvailableCapacityKey`) agreed identically with POSIX `statfs`. **Caveat:** `volumeAvailableCapacityForImportantUsageKey` returned `0` on the external FAT32 drive—production iOS code must use `volumeAvailableCapacityKey` or `statfs`, not `importantUsage`. |
| Verified staged write, `fsync`, rename & cleanup | **Verified (2026-12-09)** | Using a disposable 1 MiB fixture only (existing `.gme` files and `.tiptoi.log` untouched): POSIX `open(O_CREAT \| O_EXCL \| O_WRONLY)` to `.tiptoi-manager-spike-<id>.part` (~1.56 MB/s), `fsync` returned `0`, full SHA-256 read-back matched, destination-absence recheck passed, `FileManager.moveItem` renamed cleanly on FAT32, post-rename SHA-256 matched, and cleanup removed both paths cleanly. **Caveat:** `Data(contentsOf: .uncached)` read back at ~843 MB/s (hitting OS/userfsd cache), so production iOS read-back verification should open with POSIX `fcntl(fd, F_NOCACHE, 1)` to force physical USB media reads. |
| Security-scoped bookmark persistence | **Verified across relaunch & unplug/replug (2026-12-09)** | Bookmark created via `url.bookmarkData(options: [])` resolved cleanly (`resolvedStale = false`, `startAccessOk = true`, full read-only inventory + `.tiptoi.log` scan passed) after killing and cold-relaunching the app—both while the pen stayed attached and after physically unplugging the pen for ~10 s and replugging it (`userfsd` reused the same volume mount UUID). iOS therefore supports **zero-tap auto-reconnect** after the first folder grant, matching Android SAF. |
| Transfer runtime limits | **Verified (2026-12-09)** | `UIApplication.shared.isIdleTimerDisabled = true` and `beginBackgroundTask(withName:expirationHandler:)` both succeeded (`bgTaskValid = true`). Because iOS limits background execution time once backgrounded, production transfers must keep the screen awake while foregrounded and use `beginBackgroundTask` for bounded grace/cleanup on background transition. |

## Implementation notes from Slice 1

- **Free-space API:** Use `URLResourceKey.volumeAvailableCapacityKey` (cross-checked with `statfs`), never `volumeAvailableCapacityForImportantUsageKey` (returns `0` on `userfsd` external FAT32 drives).
- **Read-back cache bypass:** `Data(contentsOf:options: .uncached)` does not prevent kernel/userfsd buffer cache hits right after a staged write on external USB storage. Use POSIX `open` + `fcntl(fd, F_NOCACHE, 1)` when streaming SHA-256 read-back verification.
- **UI automation on iOS 27:** Liquid Glass navigation/toolbar chrome causes XCTest semantic hit-testing to flag list cells and SwiftUI controls inside `NavigationStack` / `UIDocumentPickerViewController` as `[covered]`. Keep real-device test scripts able to fall back to frame-derived coordinate taps.

## Hardware invariants carried from Android

Every iOS implementation must preserve the hard invariants in
[`../architecture.md`](../architecture.md#hard-invariants-must-not-regress):
never overwrite existing pen filenames (including legacy Latin-1 spellings),
stage writes to `.tiptoi-manager-<uuid>.part` with full read-back SHA-256
before rename, require a verified local phone backup before deleting a pen
file, key inventory by filename + audio ID, and keep `.tiptoi.log` strictly
read-only with hashed serial profiles only.
