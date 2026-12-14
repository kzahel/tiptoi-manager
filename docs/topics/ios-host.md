# iOS host & USB storage

Status: **M4 Slices 1, 2, and 3.1–3.4 complete (2026-12-11)** — physical USB
hardware spike passed (2026-12-09), native Swift core (`PenLibraryCore`) +
SwiftUI MVP (`PenLibraryApp`) implemented with shared test vectors, and
non-pen physical iPhone SE (iOS 27.2.1) verification passed including real
Files picker, zero-tap bookmark reconnect, APFS `F_NOCACHE` + exclusive
finalization, live anonymous catalog, EN/DE/FR/IT/NL/RU, Light/Dark, and Liquid Glass
UI fixes.
The [2026-12-12 physical run](../acceptance.md#hosted-5-locale-catalog--cross-platform-verification--2026-12-12)
also verified the external FAT32 rename fallback. Physical audio playback and
TestFlight / App Store release provenance remain open.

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

### Lightning power follow-up (2026-12-12)

Tested on the physical iPhone SE (3rd generation, `iPhone14,6`, iOS 27.2.1)
with the Apple Lightning to USB 3 Camera Adapter and a fourth-generation
tiptoi pen:

- With the pen switched on and the Camera Adapter’s Lightning power input
  disconnected, iOS immediately displayed
  `Cannot Use Accessory — usbdisk: This accessory requires too much power.`
- An earlier laptop USB hookup showed the charging icon on the iPhone but
  triggered the same alert. Switching to a wall charger cleared the alert
  and the pen mounted normally.
- A direct MacBook USB-C port supplied the adapter’s Lightning power input.
  macOS listed Apple Charging Device (`0x05ac:0x1396`) with both Power Sink
  Capability and Power Allocated at `12 W (2400 mA)`. The `tiptoi` drive mounted
  as `lifs` (flags `0x1470121c`) with no warning. Pen Library reconnected
  using its bookmark without a tap and reported 68 titles and 992.9 MB free.

The minimum required wattage remains unmeasured, including whether a 5 W
charger suffices.

For USB-C phones and iPads, prefer a direct USB-C data cable or a simple
single-port USB-C to USB-A adapter. Unpowered multi-port USB-C hubs can
draw substantial power themselves. Connect a charger to the hub’s pass-through
power port if a hub is needed. The same hub guidance applies to Android.

### Connector-specific connection guidance

`PenLibraryCore.DeviceUsbConnector` classifies the POSIX `uname` machine
identifier without UIKit. Known Lightning families (including the iPhone 14
Pro generation) and USB-C model ranges get dedicated setup and troubleshooting
copy. Older 30-pin models, simulators, and unrecognized identifiers use the
general guidance. Debug Diagnostics can override the connector for the current
launch, and Debug UI tests can override the battery state.

While the Lightning wizard is visible in the foreground, it observes public
`UIDevice.batteryState` change notifications. The monitor restores the prior
battery-monitoring setting when the last observation ends. The status row is
hidden for unknown battery state and offers power setup help when unplugged.
For a charging or full battery, it shows a neutral note about phone charging.
`UIDevice.batteryState` reflects only the phone’s charging state. Wireless
chargers (including MagSafe) and low-power USB ports can also report charging
even if the adapter has insufficient power for USB storage. The banner is
advisory and the Files picker remains available regardless of the battery state.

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

## Slice 3 architecture & verification (2026-12-11)

- **Modules & build:**
  - `ios/PenLibraryCore`: pure Swift Package implementing `.tiptoi.log` parsing
    and salted serial hashing, GME header/checksum validation, Ravensburger CSV
    and anonymous `de_DE` metadata/cover caching, `PosixPenVolume` /
    `PenStorageCore`, `PenProfilesStore`, `PenSessionStore`, `PhoneStorageStore`,
    `BookmarkStore`, `TransferQueue`, `BookTransferCoordinator`, and
    `LocalUsageStats`, locked to Android via shared JSON test vectors in
    `shared/test-vectors/`.
  - `ios/PenLibraryApp`: SwiftUI 3-tab app (`Pen`, `Library`, `More`, version
    `0.4.0`) generated from `ios/project.yml` via `xcodegen`, with EN/DE/FR/IT/NL/RU
    live language switching synchronized by `scripts/ios_i18n.py`.
  - **Signing hygiene:** `ios/BaseSigning.xcconfig` keeps `DEVELOPMENT_TEAM`
    empty in Git and optionally includes gitignored `ios/LocalSigning.xcconfig`
    (or accepts `DEVELOPMENT_TEAM=<team>` via `xcodebuild` CLI flags). Never
    commit Apple Team IDs, signing certificates, or device UDIDs.
- **Non-overwriting rename contract in `PosixPenVolume`:**
  - Pins the volume root directory descriptor (`open(root, O_RDONLY | O_DIRECTORY)`)
    and binds every handle to `(mountToken, st_dev, st_ino, name)`. After
    `fsync`, refreshes the inode from the same verified open file descriptor.
    The document ID stays stable across the FAT32 first-cluster allocation,
    so read-back, the pre-rename listing, and rename can verify the same file.
  - Primary atomic primitive: `renameatx_np(..., RENAME_EXCL)` (atomic
    no-replace; refuses `EEXIST` without fallback).
  - Secondary fallback when `RENAME_EXCL` returns `ENOTSUP` or `EINVAL`:
    `linkat` creates the destination atomically without replacing an existing
    file (`EEXIST` refusal), and `unlinkat` removes the staged filename in a
    separate operation (tried on any filesystem, including APFS, if
    `RENAME_EXCL` returns `ENOTSUP`/`EINVAL`).
  - Coordinated fallback (`NSFileCoordinator` + `mutationLock` +
    `fstatat(ENOENT)` + case-insensitive directory scan + stage
    `(st_dev, st_ino)` recheck + `renameat`) **only** when both `RENAME_EXCL`
    (`ENOTSUP`/`EINVAL`) and `linkat` (`ENOTSUP`/`EPERM`/`EINVAL`) fail with
    unsupported errors **and** `fstatfs` confirms a non-local mount
    (`(f_flags & MNT_LOCAL) == 0`), an `msdos`/`exfat` filesystem, or a
    `lifs`/`userfs` filesystem with `(f_flags & MNT_REMOVABLE) != 0`. Local
    APFS, HFS, and non-removable `lifs`/`userfs` mounts fail closed. A
    fourth-generation tiptoi pen on iOS 27.2.1 reported
    `lifs (flags=0x1470121c, local=true, removable=true)`.
- **iOS 27 SE (`375×667 pt`) verification notes:**
  - Verified on physical iPhone SE (iOS 27.2.1) without a physical pen attached
    (synthetic disposable folder in `Documents/` picked via real
    `UIDocumentPickerViewController`; see
    [`../acceptance.md`](../acceptance.md#m4-slice-34--physical-iphone-se-verification-without-physical-pen--2026-12-11)).
  - Liquid Glass floating tab bars sit taller than pre-iOS-26 bars; docked
    overlays (`StatusBannerView` and `FloatingTransferPill`) apply `92 pt`
    bottom clearance on iOS 26+.
  - `BookCoverView` wraps image overlays in `Color.clear.overlay { ... }.clipped()`
    so landscape Ravensburger game/puzzle boxes never blow out grid columns or
    adjacent list rows.
- The app language sheet opens at `.fraction(0.72)` and the five-locale
  catalog sheet opens at `.fraction(0.86)`. Both can expand to `.large`.
  The connection wizard pads its scroll content below the Files picker for
  the floating tab bar on iOS 26 and later.
- Pen and More keep transfer history available in the toolbar after the queue
  drains. Failed and manually completed transfers show banners. Debug
  diagnostics show the mounted filesystem type, flags, local and removable
  bits, whether the last synced write refreshed the inode, the latest storage
  failure without paths or identities, and recent transfer stages and errors.
  Debug builds also count orphaned `.tiptoi-manager-*.part` regular files in
  the connected pen root. The explicit cleanup button removes those files
  while transfers are idle and reports the number removed.
- **Verified physical-pen E2E (`2026-12-12`, `06e7275`):** Exercised on physical
  iPhone SE (iOS 27.2.1) + real 4th-gen tiptoi pen over wall-powered Apple
  Lightning to USB 3 Camera Adapter (`lifs (flags=0x1470121c, local=true,
  removable=true)`): zero-tap bookmark reconnect across cold relaunch and
  unplug/replug, staged write with first-cluster inode refresh (`Write refreshed
  inode = true`), `4/4` `F_NOCACHE` read-back successes, coordinated FAT32
  rename (`Coordinated fallback used = true`), duplicate-filename refusal,
  verified backup-before-delete, offline restore, and clean teardown back to the
  exact original 68 files.
- **Remaining physical-pen checks:** Optional USB-C iPhone/iPad confirmation,
  second-pen multi-pen flows, and TestFlight / App Store release provenance.

## Foreground USB recovery (2026-12-13)

A fourth-generation pen unplugged while Pen Library stayed foregrounded could
leave a stale `lifs` mount that failed with `openat(.): errno 20`. Reopening
the same bookmark before ending the old security scope could also leave the
next transfer stuck at Preparing. On `4bf07ec` (2026-12-13), the Darwin
`DispatchSource` vnode revoke watcher was physically confirmed to fire live on
iOS 27.2.1 `lifs` unplug, cleanly retiring the mount, switching `Pen 1` to
`Disconnected`, and allowing foreground `Reconnect pen` + 54.3 MB removal +
58.8 MB offline restore with zero app restart, zero `errno 20`, and zero
`Preparing` hang.

The app's backstops are the pre-transfer `isMountHealthy` check and serialized
teardown before bookmark resolution. Reconnect reuses a healthy mount with its
existing scope and token. Once leases drain, it closes a stale mount's pinned
directory descriptor and ends its scope before resolving and mounting a
replacement. A manual folder pick closes idle mounts at the selected path and
the idle current mount before acquiring new access. If a transfer lease holds
the selected folder, the app keeps the mount and asks the user to pick the
folder again after the transfer. A lease on another folder can keep that mount
alive until its transfer finishes. The transfer's inventory scan checks
cancellation between GME header reads.

Capacity queries clear the URL's cached resource values before reading total
and available bytes and cross-check the result with `statfs`. Verified live on
`4bf07ec`: removing a 58.8 MB book immediately updated `Pen 1` from 992.9 MB to
1.05 GB free without a cold relaunch.

The same 2026-12-13 run confirmed a fourth-generation pen recorded a tapped
missing book (`274`) in `system/download.log`, iOS read it live over `lifs`,
unmodified French-tagged `A_la_decouverte_de_la_musique.gme` was silently
ignored by the German pen, and on-device D22 language-header adaptation allowed
the German pen to play the French book cleanly.
[Tap detection](../../gaps/missing-book-tap-detection-unproven.md) · [Pen storage & D22](pen-storage.md)

On-device catalog defaults, silent background caching of inactive feeds,
in-place per-book audio language switching on Title Details, and core-enforced
two-language collision guards (backup-before-replace switch, Phone Storage
restore, queued/auto-install, sync planning, and pre-rename staging) follow the
shared contract in [Pen storage](pen-storage.md#per-book-language-switch-android-and-ios)
and [Book metadata](book-metadata.md).

## Hardware invariants carried from Android

Every iOS implementation must preserve the hard invariants in
[`../architecture.md`](../architecture.md#hard-invariants-must-not-regress):
never overwrite existing pen filenames (including legacy Latin-1 spellings),
stage writes to `.tiptoi-manager-<uuid>.part` with full read-back SHA-256
before rename, require a verified local phone backup before deleting a pen
file, key inventory by filename + audio ID, and keep `.tiptoi.log` strictly
read-only with hashed serial profiles only.

## App Store distribution

The public iOS release uses the explicit Universal bundle ID
`com.graehlarts.penlibrary`. Android uses `io.github.kzahel.tiptoimanager`.
The iOS identifier, release version, and build are set in
[`ios/project.yml`](../../ios/project.yml). XcodeGen includes
[`PrivacyInfo.xcprivacy`](../../ios/PenLibraryApp/Resources/PrivacyInfo.xcprivacy)
as an app resource. It declares no tracking or data collection and lists the
required reasons for UserDefaults, file timestamps, and disk space access.
Help & about links to the privacy policy, setup guide, and source code.

[`store/ios/`](../../store/ios/README.md) contains the six localized listings,
App Review walkthrough, and release notes. Use
[`scripts/check_ios_store.py`](../../scripts/check_ios_store.py) to validate
the bundle IDs, metadata, manifest, app icon, and screenshot formats offline.
[`scripts/ios_screenshots.py`](../../scripts/ios_screenshots.py) captures the
USB-C setup guide and the read-only demo on disposable 6.9-inch iPhone and
13-inch iPad simulators. Generated screenshots use the sample library’s
original artwork.

[`scripts/ios_app_store.mjs`](../../scripts/ios_app_store.mjs) registers the
bundle identifier, checks App Store Connect status, cloud-signs and uploads the
Release archive, syncs listings and screenshots, and attaches and optionally
submits a validated build.
[The iOS release workflow](../../.github/workflows/ios-release.yml) runs
the same checks and submission path. Signing and review contact settings are
read at runtime. See the [release setup](../../store/ios/README.md#app-store-connect)
for the account prerequisites and commands.

### First public App Store submission — 13–14 December 2026

Version `0.5.0 (1)` (`com.graehlarts.penlibrary`) was archived, cloud-signed,
uploaded and validated (`processingState: VALID`, `APP_STORE_ELIGIBLE`,
`usesNonExemptEncryption: false`), and submitted for Apple App Review on
13 December 2026 at 20:16 UTC (`WAITING_FOR_REVIEW`, automatic release
`AFTER_APPROVAL`). All six localized listings (`en-US`, `de-DE`, `fr-FR`, `it`,
`nl-NL`, `ru`), 60 demo-mode screenshots (6.9-inch iPhone and 13-inch iPad),
`4+` age rating, `UTILITIES`/`EDUCATION` categories, free pricing, worldwide
availability excluding China mainland (`CHN`), App Privacy (`Data Not
Collected`, published), and Demo mode reviewer walkthrough were synced. Apple
approved `0.5.0 (1)` for distribution on 14 December 2026 (`id6846843193`).

### Unified multilingual Library and Book details — 14 December 2026

Version `0.5.1 (2)` (`com.graehlarts.penlibrary`, tag `ios-v0.5.1`) was built,
cloud-signed, uploaded and validated (`buildId: 3823b35f-a3ad-48bd-a270-17583dcf1911`),
and submitted for Apple App Review via CI on 14 December 2026 at 19:19 UTC
(`versionId: 34102fb5-14fa-4a5a-aaea-30ae80a414c8`,
`submissionId: 0d739130-a157-4890-871a-75d520120fa2`, `WAITING_FOR_REVIEW`,
automatic release `AFTER_APPROVAL`). All six localized listings and `whatsNew`
notes (`en-US`, `de-DE`, `fr-FR`, `it`, `nl-NL`, `ru`) were synced, with all
60 demo-mode screenshots confirmed unchanged. The release unifies switched
1-to-1 book language variants into a single Library entry, adds a swipeable
per-language cover carousel in Book details, adds accent-folded multilingual
search, and settles stale `download.log` tap prompts when a playable edition
is already on the pen. Evidence is SwiftPM `PenLibraryCore` tests and CI
simulator unit + XCUITest runs (`49362698122`); no new physical-pen run.

- [iOS App Store release workflow run](https://github.com/kzahel/tiptoi-manager/actions/runs/49368171238)
- [iOS core and app CI run](https://github.com/kzahel/tiptoi-manager/actions/runs/49362698122)
