# Acceptance ledger

Evidence is limited to the operations listed here. Raw screenshots,
inventories, phone endpoints and pen identity data stay private.

## Physical iPhone SE + 4th-gen pen playback, cross-language adaptation & foreground USB recovery — 2026-12-13

Tested on a physical iPhone SE (3rd generation, iOS 27.2.1) with an Apple
Lightning to USB 3 Camera Adapter (MacBook USB-C powered, 12 W / 2400 mA) and a
real fourth-generation `GERMAN`-firmware tiptoi pen (`4bf07ec`, all 3 CI
workflows green: `Bootstrap checks`, `Android`, and `iOS core & app checks`).

| Check | Evidence |
| --- | --- |
| Real German catalog install & physical playback | Removed *Wir entdecken die Musik* (`WWW_Wir_entdecken_die_Musik.gme`, audio ID `274`, `58.8 MB`), unplugged, and confirmed the physical pen announced missing audio and recorded `274` in `system/download.log`. Cleared phone backups, downloaded a fresh `58.8 MB` copy directly from Ravensburger CDN via `tiptoi.graehlarts.com`, completed staged FAT32 write + `F_NOCACHE` read-back SHA-256 verification + coordinated rename, unplugged, and confirmed real German audio played normally on the physical book. |
| Cross-language `.gme` adaptation (D22) & physical French playback on German pen | Previously confirmed that unmodified `A_la_decouverte_de_la_musique.gme` (`FR`, `54.3 MB`, header `0x5A..0x5F = "FRENCH"`) was silently ignored by the `GERMAN` 4th-gen pen. With **Play books in any language** enabled (`4bf07ec`), Title Details displayed `French audio · Adapted on install if needed so your German pen can play it.` Tapping **Put on pen** streamed the `54.3 MB` file through `Adapting for the pen’s language` (zeroing the 6 header language bytes and recomputing the 4-byte LE checksum while leaving phone caches unmodified), passed full `F_NOCACHE` read-back SHA-256 verification against the adapted hash, and committed to `Pen 1`. Unplugged and tapped the German *Wir entdecken die Musik* book — **confirmed real French audio played on the German 4th-gen pen**. |
| Foreground USB unplug/replug recovery & live vnode revocation | Left Pen Library open in the foreground during the unplug/tap/replug cycle. The Darwin `DispatchSource` vnode revoke watcher fired live on real iOS 27 `lifs` unmount, retiring the dead mount, switching `Pen 1` to `Disconnected`, and surfacing `Reconnect pen`. After replugging, tapping `Reconnect pen` in the foreground reconnected `Pen 1` with zero app restart, zero `openat(.): errno 20`, and zero `Preparing` hang; immediately removed the `54.3 MB` adapted French file (`Removing from Pen 1…`), verified live free-space refresh (`992.9 MB` → `1.05 GB` immediately without cold relaunch), restored the family's German `58.8 MB` copy offline (`Read-back verified`), and cleared temporary phone backups (`0.0 MB` phone audio, exact original `68` titles on pen). |
| Pen language display & active-locale tap narrowing | `Pen 1` displayed `Pen language: German` parsed from `.tiptoi.log`. With both `DE + FR` catalogs enabled and German `274` removed, Pen Home narrowed `system/download.log` ID `274` unambiguously to German *Wir entdecken die Musik* instead of surfacing a multi-locale ambiguity card, and settled the card cleanly once either German or the adapted French file was installed. |
| Physical Pixel 7a + 4th-gen pen — hosted multi-locale catalog, D22 Dutch adaptation & physical playback (`4bf07ec`) | Fresh install of `4bf07ec` on Pixel 7a detected the USB-attached pen automatically (`Step 2 of 3`), granted SAF access to `tiptoi`, displayed `Pen language: German` (`68 titles installed · 993.1 MB free`), and refreshed `DE + FR + IT + NL` live from `tiptoi.graehlarts.com` with localized covers for all three audio ID `274` editions. Removed German `WWW_Wir_entdecken_die_Musik.gme` (`58.8 MB`, verified phone backup saved), opened Dutch *Wij ontdekken de muziek* (`61.1 MB`, header `DUTCH\0`) showing `Dutch audio · Adapted on install if needed so your German pen can play it.`, tapped **Put on pen** (downloaded fresh from Ravensburger, adapted header to universal, staged & read-back SHA-256 verified, settled the `Pen` tab tap badge), unplugged, and **confirmed real Dutch audio played on the German 4th-gen pen**. |
| Automated parity & CI (`4bf07ec`) | Android: 232/232 JVM tests (including `shared/test-vectors/gme-language.json`), debug lint `0` errors, debug APK verified on physical Pixel 7a. iOS: 112/112 Swift core tests (all 93 shared vector cases), 27/27 iPhone SE simulator app tests, 1/1 toggle UI test, EN/DE/FR/IT localization checks green. |

**Remaining release gates:**
1. **Release provenance:** Cut **Android Play `v0.5.0`** signed AAB and prep **iOS TestFlight / App Store** archive & metadata.
2. **Optional hardware follow-ups:** USB-C iPhone/iPad confirmation, second-pen multi-pen flows, and `system/download.log` multi-tap / power-off persistence.

## Hosted 5-locale catalog & cross-platform verification — 2026-12-12

Scope covers the deployed [D21](decisions.md) catalog service (`tiptoi.graehlarts.com`),
Android 35 emulator E2E (`d85bb6c`), and physical iPhone SE (3rd generation, iOS 27.2.1)
plus real 4th-gen tiptoi pen verification (`4a23bd0`, `529d799`, `06e7275`, and `982605c`).

| Check | Evidence |
| --- | --- |
| Hosted catalog service (`tiptoi.graehlarts.com`) | Live service verified serving `/v1/manifest.json` (`schemaVersion: 1`) and all 5 locales (`de_DE` 332 products / 321 files, `fr_FR` 81/81, `nl_NL` 77/75, `it_IT` 20/20, `ru_RU` 12/12) with `ETag`/`304` and `gzip`. First scheduled 24 h upstream poll ran live (2026-12-12 15:27–15:32 UTC): `csv`, `de_DE`, `it_IT`, `nl_NL`, and `ru_RU` refreshed `200` directly from upstream while `fr_FR` hit `401`, preserved its full 81/81 snapshot, and scheduled a 5-minute retry. All 47 `services/catalog` unit tests wired into `.github/workflows/ci.yml` (`Bootstrap checks` green). |
| Android 35 emulator E2E (`d85bb6c`) | 209/209 JVM unit tests (JDK 17), debug lint (`0` errors), 118/118 `AndroidJUnitRunner` Compose UI & E2E tests, `virtualUsbSuite`, and `demoReadOnly` all passed. All 5 hosted locales refreshed live from `tiptoi.graehlarts.com` matching manifest counts and ETags; German audio ID 248 validated ISBN `978-3-473-49230-5`, decoded 2 publisher images, and passed cached-only offline reload in a fresh process with zero network traffic across non-loopback interfaces. |
| Physical iPhone SE (iOS 27.2.1) — 5-locale hosted catalog & SE UI | Refreshed all 5 hosted locales (`DE + FR + IT + NL + RU`, 511 combined titles) live from `tiptoi.graehlarts.com` with Ravensburger covers and persisted `catalog-v1-{de_DE,fr_FR,it_IT,nl_NL,ru_RU}.json` plus metadata validators locally. Verified `CatalogLanguagesSheet` (`.fraction(0.86)` in `529d799`) displays all 5 live locales cleanly without clipping and `ConnectWizardView` clears the iOS 27 Liquid Glass tab bar on `375×667 pt`. |
| Physical iPhone SE + real 4th-gen tiptoi pen — read-only, cold-relaunch & unplug/replug reconnect | Real `UIDocumentPickerViewController` selected the mounted `tiptoi` volume under Locations over a wall-powered Apple Lightning to USB 3 Camera Adapter. Scanned 68 `.gme` files (`27% free`, 992.9 MB / 3.58 GB) with `0` header errors (including non-ASCII German filenames and protected `WissenManage.gme` `14999`) and verified `pens.json` stored hashed `.tiptoi.log` identity only. Verified zero-tap security-scoped bookmark reconnect across both force-kill/cold-relaunch AND physical unplug/replug + app reinstall. |
| Physical iPhone SE + real 4th-gen tiptoi pen — Lightning adapter power | With the pen switched on and the Camera Adapter unpowered, iOS showed `Cannot Use Accessory — usbdisk: This accessory requires too much power.` An earlier laptop USB hookup showed the charging icon but triggered the same alert. The pen mounted cleanly after switching to a wall charger. A direct MacBook USB-C port allocated `12 W (2400 mA)` to Apple Charging Device `0x05ac:0x1396`. The live `tiptoi` mount was `lifs` (flags `0x1470121c`) and the app reconnected via bookmark without a tap (68 titles, 992.9 MB free). The minimum wattage, including whether a 5 W charger suffices, remains unmeasured. [Power test details](topics/ios-host.md#lightning-power-follow-up-2026-12-12) |
| Physical iPhone SE + real 4th-gen tiptoi pen — `lifs` FAT32 staged write, `F_NOCACHE`, backup & restore (`06e7275`) | Diagnosed and fixed two real iOS 27 `lifs` (`userfsd`) FAT32 hardware behaviors (`fstatfs` reported `lifs (flags=0x1470121c, local=true, removable=true)` and FAT32 reassigned `st_ino` upon first cluster allocation during `writeSynced`). Exercised full E2E with a disposable 64 KiB `.gme` fixture (audio ID `998`, existing 68 family books untouched): staged install (`Write refreshed inode = true`, `Coordinated fallback used = true`, pen increased to `69` titles), duplicate-filename no-overwrite refusal, destructive-confirm verified phone backup before delete (`68` titles, `Restore to pen (Offline)` surfaced), offline restore with read-back match (`69` titles), and clean teardown (removed disposable fixture + phone backup + 3 pre-fix `.tiptoi-manager-*.part` files -> real pen back to exact original `68` titles, `0` orphaned `.part` files, `0.0 MB` phone backups). `DebugDiagnosticsView` confirmed `4/4` `F_NOCACHE` read-back successes (`lastReadUsedNoCache = true`, `lastNoCacheErrno = none`). Follow-up `982605c` additionally refreshes the verified-fd inode on aborted/canceled writes so mid-write cancellation cleans up `.part` files on FAT32 without stranding them. |
| iOS core, app & simulator tests (`982605c`) | Passed 96/96 `PenLibraryCore` Swift package tests (including simulated FAT32 first-write inode reallocation, external swap refusal, aborted-write cleanup, removable `lifs`/`userfs` vs non-removable fail-closed matrix, and debug orphan cleanup), 20/20 `PenLibraryAppTests` unit tests, 1/1 `PenLibraryAppUITests` smoke test on iPhone SE (3rd gen) simulator, and `scripts/ios_i18n.py check` across EN/DE/FR/IT. |

**Remaining human physical & release gates:**
1. **iOS real-book install & physical audio playback:** Install an actual catalog book onto the real pen from iPhone SE, unplug, and tap the physical book's start symbol to confirm playback on the pen (plus optional USB-C iPhone/iPad & second-pen check).
2. **Android physical Pixel + 4th-gen pen check:** In-place upgrade on Pixel 9 / Pixel 7a, live 5-locale hosted catalog refresh, real-pen install/backup/restore, and physical book-tap audio playback.
3. **Release provenance:** Cut **Android Play `v0.5.0`** release candidate and prep **iOS TestFlight / App Store** release provenance.

## M4 Slice 3.4 — physical iPhone SE verification (without physical pen) — 2026-12-11

Tested on a physical iPhone SE (3rd generation, `375×667 pt`) running iOS 27.2.1
with `PenLibraryApp` (`io.github.kzahel.tiptoimanager`, Debug, `0.4.0 (1)`).
No physical tiptoi pen was attached during this pass; storage flows exercised a
disposable synthetic pen folder staged in the app's Files-visible `Documents/`
directory (APFS) and selected through the real iOS folder picker.

| Check | Evidence |
| --- | --- |
| On-device build, signing & unit tests | Generated project with `xcodegen`, signed with personal Apple Development automatic signing (kept outside Git), deployed to physical iPhone SE, and passed all 18 `PenLibraryAppTests` directly on device (`0` failures). |
| Live anonymous catalog, covers & offline cache | Loaded 321 live German titles (`api.tiptoi.ravensburger.com/api/v2/catalog/de_DE` + `tiptoi2.csv`) and real covers over HTTPS via `SecureHttpTransport` + `CoverCache` (zero accounts/telemetry). Verified Grid & List views, `Board games` (146) and `Books` (160) filters, Title Details, File Details (publisher article `49301`, verified ISBN `978-3-473-49301-2`, 16 pages, authoritative CSV Audio ID `306`), and instant cached reload after force-kill and cold relaunch. |
| Appearance, live localization, legal notices & Demo mode | Verified Light and Dark modes on SE, live in-app switching across EN / DE / FR / IT with zero raw keys or crashes, Help & About (`0.4.0 (1)` + offline bundled `THIRD_PARTY_NOTICES.md`), and read-only Demo mode (Demo banner, blocked writes/deletes with read-only notice, clean exit). |
| Real Files picker, bookmark reconnect & `PosixPenVolume` (synthetic APFS folder) | Selected disposable `SyntheticPenVerify` via real `UIDocumentPickerViewController`. Verified read-only 64-byte `.tiptoi.log` hashed serial (confirmed raw synthetic serial absent from `pens.json`), capacity via `volumeAvailableCapacityKey` / `statfs`, non-ASCII German filename (`Bauernhof_Übung.gme`), protected `WissenManage.gme` (`14999`, no Remove action), `system/download.log` both hands-free auto-install (13.5 MB real catalog `.gme`) and visible child-tapped missing-book hero card, and zero-tap security-scoped bookmark reconnect across process termination and cold relaunch. |
| POSIX `F_NOCACHE`, exclusive finalization, backup-before-delete, custom `.gme` & cancellation (synthetic APFS folder) | `PosixPenVolume` diagnostics confirmed `F_NOCACHE` read-back (`2/2` successes, `lastReadUsedNoCache = true`) and exclusive finalization succeeded on APFS (`renameUsedExclusivePrimitive = true`; the Slice 3.4 debug capture did not separately log `lastRenameUsedLinkAt` to distinguish `RENAME_EXCL` from the atomic `linkat` fallback). Verified destructive-confirm backup-before-delete of `Test_Removable_Title.gme`, deletion from the synthetic folder, and byte-identical SHA-256 offline restore from Phone Storage. Verified `.fileImporter` custom `.gme` import both offline (saved to Phone Storage) and connected (staged install with exact SHA-256 match), plus non-ASCII duplicate-filename no-overwrite refusal (`Bauernhof_Übung.gme` untouched). Started a 146.9 MB download (*Weltatlas*), transitioned to Home and back (`beginBackgroundTask`), opened Transfer Queue Sheet from the Floating Transfer Pill, canceled cooperatively (`Transfer canceled`), and confirmed `0` orphaned `.part` or `transfer-audio` files. |
| Real-device SE/iOS 27 UI fixes re-verified on hardware | Fixed and re-verified on physical SE: strict frame clipping in `BookCoverView` for landscape box covers, Dark Mode `.borderedProminent` contrast (`onPrimary`/`onSecondary`/`onError`), iOS 26+ Liquid Glass tab bar clearance (`92 pt`) for docked banners and Floating Transfer Pill, taller compact-screen sheet detents (`AppLanguageSheet` showing all 5 options immediately on SE), `ui_transfer_canceled` recent-outcome wording, and compact step-chip/badge scaling. All synthetic fixtures and temporary files were removed from the device afterward. |

**Remaining physical-pen iOS checks (not proved by synthetic APFS folder tests):**
Attach a real 4th-gen tiptoi pen via a powered Apple Lightning to USB 3 Camera
Adapter (and optionally USB-C iPhone/iPad) to verify `PenLibraryApp` end-to-end
over external FAT32/`userfsd` storage (specifically the `linkat`/coordinated
rename fallback where `RENAME_EXCL` returns `ENOTSUP`, `F_NOCACHE` throughput on
USB 2.0, backup-before-delete + restore, and physical audio playback after
unplugging and tapping the book's start symbol), second-pen recognition, real
disconnect/power-loss recovery, and TestFlight / App Store release provenance.

## M4 Slice 1 — physical iOS hardware spike — 2026-12-09

Tested on a physical iPhone SE (3rd generation) running iOS 27.2.1 with an
official **Apple Lightning to USB 3 Camera Adapter** (Lightning pass-through
power connected) and a fourth-generation tiptoi pen, controlled over Xcode /
CoreDevice `localNetwork` (Wi-Fi) while the Lightning port held the adapter.

| Check | Evidence |
| --- | --- |
| USB mounting & pass-through power | The iPhone charged continuously through the adapter with no power-draw rejection error. Dismissing an initial system iCloud sign-in dialog with **Cancel** did not block USB access. In **Files → Browse → Locations**, the pen mounted cleanly as external drive `tiptoi`. |
| Folder grant & volume metadata | The throwaway SwiftUI spike (`io.github.kzahel.tiptoimanager.spike`) selected the `tiptoi` root via `UIDocumentPickerViewController` and gained security-scoped access to the `LiveFiles/com.apple.filesystems.userfsd` mount (`isRemovable = true`, `isReadOnly = false`). `volumeTotalCapacityKey` and `volumeAvailableCapacityKey` matched POSIX `statfs` identically; `volumeAvailableCapacityForImportantUsageKey` returned `0` on FAT32 (do not use for external USB space checks). |
| Hidden `.tiptoi.log` & `.gme` scan | Read-only `.tiptoi.log` (64 bytes) was visible in directory listings and directly readable; serial parsing and salted SHA-256 hashing succeeded without storing or logging raw serials. Every `.gme` file on the pen scanned with `0` invalid headers (`0x238b` magic + audio product ID), including non-ASCII filenames, shared audio ID groups, protected `14999` (`WissenManage.gme`), and `system/download.log`. |
| Disposable 1 MiB staged write, `fsync`, rename & cleanup | POSIX `open(O_CREAT \| O_EXCL \| O_WRONLY)` staged `.tiptoi-manager-spike-<id>.part` at ~1.56 MB/s, `fsync` returned `0`, full SHA-256 read-back matched, destination-absence recheck passed, `FileManager.moveItem` renamed cleanly on FAT32, post-rename SHA-256 matched, and cleanup removed both disposable paths. No existing `.gme` files or `.tiptoi.log` were modified. Read-back via `Data(contentsOf: .uncached)` hit OS cache (~843 MB/s), so production iOS verification should use `fcntl(fd, F_NOCACHE, 1)`. |
| Bookmark persistence (relaunch & unplug/replug) & background APIs | A saved `url.bookmarkData(options: [])` bookmark resolved cleanly (`resolvedStale = false`, `startAccessOk = true`, full read-only `.tiptoi.log` + `.gme` scan succeeded) after killing and cold-relaunching the spike app both while the pen stayed attached and after physically unplugging the pen for ~10 s and replugging it (`userfsd` reused the same volume mount UUID, proving zero-tap reconnect on iOS). `isIdleTimerDisabled = true` and `beginBackgroundTask` both succeeded. |

The throwaway spike app (`io.github.kzahel.tiptoimanager.spike`) was uninstalled after verification. Optional USB-C iPhone/iPad testing and real-book playback after an iOS MVP install remain future checks for Slice 3.

## Physical Pixel 9 + 4th-gen pen M3 Compose hardware check — 2026-12-05

Tested on a physical Pixel 9 (Android 17) over a StarTech USB-C hub with a
USB-A-to-micro-USB cable connected to a real fourth-generation tiptoi pen,
upgrading the existing preview package (`io.github.kzahel.tiptoimanager.debug`)
in place from `versionCode=17` (`0.3.0`) to M3 Compose (`9ae7fe2` and the
follow-up polish commit).

| Check | Evidence |
| --- | --- |
| In-place upgrade & read-only UI | Preserved the saved pen profile, `Keep downloads` retention setting, and existing phone removal backup. Light and Dark modes, live `api.tiptoi.ravensburger.com` German covers, `DE ▾` Catalog Languages sheet, and zero warnings/errors in `logcat` verified on device. |
| Zero-tap USB auto-reconnect & live capacity | Plugging the pen into the hub triggered automatic USB reconnect without re-opening the SAF picker. Pen Home and Storage reported live free space and total capacity (`28% free`, progress bar, `~N titles fit`). Unplugging transitioned cleanly to `Disconnected` while preserving the observed capacity bar. |
| Verified-backup removal & pen confirmation | Used Title Details → **Remove…** to remove two books (*Wir entdecken die Musik*, Audio ID 274, 58.8 MB; *Unsere Jahreszeiten*, Audio ID 77, 51.8 MB). Both saved SHA-256-verified backups on the phone (visible in **More → Removal backups** and showing `Restore to pen (Offline)`) before deleting from the pen. After unplugging, tapping each book's start symbol on the pen announced missing audio. |
| `system/download.log` 1-tap install & real playback | Tapping *Wir entdecken die Musik* (Audio ID 274) and reconnecting replaced the previous `download.log` entry and surfaced the **Your child tapped a missing title** hero card on Pen Home. Tapping **Put on pen** completed `.part` staging, full SHA-256 read-back verification, and rename in ~15 s and cleared the card without modifying `system/download.log`. After unplugging, tapping *Wir entdecken die Musik* played audio normally on the pen. |
| Hands-free auto-load & real playback | With **Auto-load child-tapped missing books** enabled, tapping *Unsere Jahreszeiten* (Audio ID 77) while unplugged and reconnecting auto-detected the missing title and completed verified install hands-free in ~13 s (zero taps on the phone). After unplugging, tapping *Unsere Jahreszeiten* played audio normally on the pen. |

**Remaining physical & household checks:** Repeat the full everyday parent flow
on a second household phone (first-time SAF connect and follow-up UX review),
check multi-tap back-to-back behavior before connecting, test full pen power-off
persistence for `system/download.log`, and verify background/screen-off transfer
and second-pen recognition on real hardware.

## M3 final Compose audit — 2026-12-05

Scope covers the six M3 commits in `790d327..2384d8b` and the Slice 7
working tree.

| Check | Evidence |
| --- | --- |
| JVM and build | 181 JVM unit tests passed. Debug lint, app and Android test APK assembly, and release manifest processing passed. |
| Source and release manifest | Zero `AlertDialog` usages in the main Kotlin/Java source and zero `android.*` or `androidx.*` imports in `UiDecisions.kt`. The merged release manifest contains zero debug pen providers, test activities or instrumentation runners. |
| Headless Android 36 instrumentation | `AndroidJUnitRunner` reported `OK (118 tests)` and `INSTRUMENTATION_CODE: -1` on the ARM64 emulator. The run included 117 Compose UI tests and one `CoverOverridesAndroidTest`. |
| Headless Android 36 smoke | `demoReadOnly` and `virtualUsbSuite` each returned `INSTRUMENTATION_CODE: -1`. The virtual USB run included `TransferServiceSmoke`, covering background transfers, cancellation, the wake lock, service restart and idle cleanup with synthetic data. |
| Android Back in the running app | A separate headless Android 36 demo run injected Android Back from the File Details sheet. The sheet closed and the title stayed open. |
| Localization and scripts | `scripts/i18n.py check` verified 672 resources per locale in German, French and Italian. All 29 Python script unit tests, reference validation and whitespace checks passed. Independent translation review remains pending. |
| Play media | `scripts/check_store.py` passed for five framed RGB 1080 × 1920 screenshots each in `en-US`, `de-DE` and `fr-FR`. Visual review confirmed the fresh-install connection guide uses a drawn sample folder and all library and pen views use the labeled public demo and original sample artwork. |

**Physical pen and household acceptance remain pending.** Use a Pixel and
fourth-generation pen to verify USB recognition, Android folder access,
inventory, install with verified read-back, and playback after unplugging.
Repeat plug in → Allow → Put on pen → playback with a household parent.
Earlier hardware checks below apply to their recorded revisions.

## 0.3.0 release checks — 2026-12-04

- The source-matched CI preview updated in place on a physical Pixel 9. It
  reconnected using its existing USB folder grant and a manual refresh saved a
  fresh, nonempty inventory. No pen files were written.
- The [signed release candidate build](https://github.com/kzahel/tiptoi-manager/actions/runs/47355105511)
  passed Android unit tests, release lint, the read-only demo and virtual USB
  SAF instrumentation on Android 35. It captured German screenshots and
  verified the debug pen provider was absent from the release manifest.
- A separate disposable Android 35 emulator exercised the user-confirmed local
  file install into a synthetic pen folder. The notification showed activity
  after the app moved to the background, and the app reported verified
  completion after returning. The fixture was synthetic and playback was
  outside the scope of this check.
- The emulator also completed a user-started catalog audio download and
  verified the file size, product ID and checksum. The [Play review video](https://github.com/kzahel/tiptoi-manager/releases/download/v0.3.0-rc108/pen-library-foreground-service-review.mp4)
  shows how the user starts both kinds of transfer.

## Anonymous DE catalog & live cover verification — 2026-12-04

On an isolated headless Android 35 emulator (`x86_64`, `google_apis`), the
debug build (built without `CATALOG_CLIENT_ID` / `CATALOG_CLIENT_SECRET`)
passed all four instrumentation modes (`INSTRUMENTATION_CODE: -1` each):
- `-e metadataProductId 248`: fetched `tiptoi2.csv` + anonymous
  `api.tiptoi.ravensburger.com/api/v2/catalog/de_DE`, matched audio ID 248 to
  article 49230, validated ISBN `978-3-473-49230-5`, and downloaded & decoded
  thumbnail and cover artwork.
- `-e metadataProductId 248 -e metadataCachedOnly true`: loaded the cached
  catalog, publisher details, ISBN, and decoded covers offline without network
  requests.
- `-e virtualUsbSuite true` and `-e demoReadOnly true`: passed cleanly with no
  regressions.

Live UI captures (kept privately in ignored `.local/`) confirmed real book
covers rendering in **Browse books** (321 items, plus generic fallback for an
unmatched title), large cover + title + series + age range on **Book details**
for `Die Jahreszeiten`, and **Book & file details** showing article 49230,
ISBN `978-3-473-49230-5`, 16 pages, and authoritative CSV Audio ID 248.

## M1 Slice 3 — foreground transfer queue

An isolated headless Android 35 emulator passed both `virtualUsbSuite` and
`demoReadOnly` (`INSTRUMENTATION_CODE: -1`). The synthetic transfer exercised
the Android foreground service after moving the activity to the background,
canceled the active item, verified temporary-file cleanup before the waiting
item ran, and checked service shutdown. The emulator also verified the activity's
screen-on flag, the partial wake lock after backgrounding, and wake-lock release
after service destruction and queue drain. The next queued transfer restarted
the service after destruction. The foreground service passed with notifications
disabled. With permission granted, the app posted a notification
with the active title, stage, progress and link back to Transfers. JVM tests
also exercised cancellation during pen copy, read-back, backup copy, and
pen-file recheck. Background and screen-off transfers have yet to be verified
on a physical pen.

## Virtual USB SAF emulator suite — 2026-12-04 (M1 Slice 2)

On an isolated headless Android 35 emulator (`x86_64`, `google_apis`), the
debug and Android test APKs passed both `-e virtualUsbSuite true` and
`-e demoReadOnly true` (`INSTRUMENTATION_CODE: -1`), exercising `SafPenVolume`,
`PenStorage`, `PenProfiles`, and `RemovalBackups` against the in-process
debug-only `FakePenDocumentsProvider` (scan, `fstatvfs` + roots fallback,
verified install, overwrite/legacy-spelling refusal, local GME product-ID
checks, staging/rename/corruption faults, backup-before-delete, swap during
removal, and same-tree multi-pen swaps). Android denied an external `adb shell`
query to the private provider, and `FakePenDocumentsProvider` / `.virtualpen`
were verified absent from the merged release manifest, APK, and AAB.

This is synthetic in-process SAF emulator evidence; cross-process provider
transport, physical USB enumeration, cables/adapters, a second physical pen,
and audio playback remain separate acceptance checks.

## Guided connection revision — after the initial Play submission

This revision adds the plug-in/access/ready wizard described in
[USB connection](topics/usb-connection.md). The initially submitted Play candidate
102 predates this revision; source/preview changes do not update that bundle.

On the physical Pixel, the existing development app was updated in place.
The waiting screen, real picker cancellation, cable-help dialog and Back
navigation passed. While disconnected, a fresh app process retained the
read/write folder grant matching saved pen profiles. After the owner attached
a pen, a separate process-start diagnostic automatically recognized it and
freshly read its identity and inventory without opening the picker. The wizard
showed Ready. Review folder access opened the actual Android picker at the
pen’s selectable USB root; confirming access returned to Ready and connected
pen details. No pen files were changed. Physical phone reboot and recognition
of a previously ungranted second pen remain separate acceptance checks.

A disposable Android 15 emulator used synthetic identity bytes in an ordinary
shared Documents folder, never a real pen image/audio file. The actual Android
picker granted that tree; an unrelated empty folder was rejected and recovery
to the synthetic pen reached Ready. Force-stop/start rediscovered the fixture.
All three languages passed waiting-screen, picker-cancellation and rotation
checks (with scrolling in landscape); French also rendered at 130% font size.
Restoring the fixture’s identity file advanced the waiting wizard to Ready
without another picker. A full emulator reboot also retained its grant and
automatically reconnected the synthetic fixture. These are storage-framework/lifecycle checks, not
proof of USB compatibility or a second physical pen.

All 26 Kotlin unit tests, debug lint, builds, 15 localization-tool regression
tests and 427-resource German/French localization checks passed. No all-files
permission or additional runtime storage permission was added.

| Check | Evidence |
| --- | --- |
| Local build | Debug APK assembled with JDK 17, AGP 9.4.1 and Gradle 9.8.1 |
| Content checks | JVM tests exercise GME checksum/size/ID failures, short reads, CSV quoting, shared IDs and download URL restrictions |
| Android lint | Passed; platform/version warnings are not compatibility acceptance |
| Physical deployment | App installed and launched on a Pixel 7a |
| Folder permission | Android's document-tree picker exposed the pen and granted persistent access |
| Inventory | Real GME headers, content totals, distinct product IDs and free space matched a prior host inventory |
| Catalog/download | Physical instrumentation invoked the app's catalog refresh and downloaded ID 248; GME size, ID and checksum passed |
| Write/read-back | The app installed selected ID 248; the runner independently reopened the final GME and matched SHA-256 against the cached download |
| Prior content | Before/after filenames, sizes and header IDs matched for every pre-existing GME; no overwrite was attempted |
| Inventory after restart | A second, read-only instrumentation run rediscovered the installed title and local catalog |
| CI publication | Unit tests, lint, signed APK and automatic GitHub prerelease succeeded |
| Complete UI flow | Original picker/inventory observed; the navigation revision below additionally exercises browsing and a download through the real UI. UI installation of an absent title remains separate. |
| Playback | Requires a person to disconnect the pen and tap the physical book |
| Second pen | Not tested |

## Navigation revision

The owner requested a hamburger menu, distinct sections, shorter copy and one
task per screen. The revision adds My pen, Browse books, Downloads, Transfers
and Help & about, with child screens for installed books, storage and book details.

Physical Pixel checks exercised the drawer, system Back to close it, toolbar
Back through child screens, the installed-file list, storage, catalog search,
book details and its separate file-information dialog. Returning from a book
retained the catalog query. Downloads showed the cached title. A deliberate
re-download of the previously selected title went through the real confirmation
dialog, Transfers and the completed state; View book returned to its offline
status. Existing pen content was not rewritten during these UI checks.

Unit tests, Android lint and app/test APK builds passed. Runtime license assets
were checked in the APK. Transfer presentation remains session-only state;
rotation, process-death restoration, an absent-title UI install and broad
accessibility/device compatibility are not established by these checks.

## Boundaries

Publisher metadata revision: JVM tests cover shared-ID/filename joins, retained
editions, unsafe URL rejection, matching publisher-page identity, ISBN checksum
validation and local-cache loading. Live Pixel requests matched audio ID 248
to article 49230, obtained a valid ISBN and decoded cover files. A second
cached-only device run passed without metadata requests. The UI exercised the
cover list, larger artwork, ISBN info dialog, description and Back/query
restoration. Broader title/edition coverage remains upstream-dependent.

The transfer-session fingerprint hashes the 64-byte metadata file. Persistent
profiles now separately hash its parsed serial field; the fingerprint remains
a stricter write guard. Recognition of both physical pens and a real firmware
update remain separate acceptance. Inventory scans check GME headers, not every installed
file's full checksum. Downloads check size, header product ID and the trailing
additive checksum. Transfers additionally compare a full read-back SHA-256
before renaming the temporary file to its final GME filename.

Existing destination filenames are refused. Provider rename support is required.
On a caught transfer error, the app attempts to remove only its own temporary
file. Power loss, process death or disconnect can leave a `.tiptoi-manager-*.part`
file. Automatic recovery is tracked in the engineering backlog.
[Interrupted staging files](milestones/backlog.md#engineering--hardware-compatibility)
No overwrite or firmware operation is implemented. Reviewed additive multi-pen
selections are covered separately below. Manual
removal and restoration are covered separately below.

The storage route follows Android's [document access API](https://developer.android.com/training/data-storage/shared/documents-files).
Physical browsing in another file manager alone is not app acceptance; the
inventory result above came from this app's own granted document tree.

## Manual removal, restoration and sorting

JVM checks cover oldest/newest ordering with missing dates last, equal-date/size
ordering, the installed-book action matrix, shared-support protection, strict
streaming integrity failures and backup reload with original dates and per-pen
preference. All 14 JVM tests and Android lint passed locally.

On the physical Pixel and pen, the opt-in runner created a uniquely named copy
of the already-cached, selected audio ID 248. It exercised the app's removal
operation, reloaded the durable verified backup, restored without download
requests, matched the full read-back SHA-256, and confirmed an existing filename
was refused. Cleanup removed only the generated copy and its test backup.
The original inventory's filenames, sizes and header IDs matched before and
after. This does not assert a full hash of every original book.

The provider reported file-modified dates, including old dates on existing
content; these establish availability, not installation or playback recency.
UI checks covered the sort picker, oldest/newest/largest views, the installed
book's Remove action and cancellation, the optional phone-download menu, the
file-date info dialog and Back/query restoration. No original book was selected
for deletion. Physical playback, sudden disconnect/power-loss recovery, and
other provider/pen compatibility remain separate checks.

## Phone cleanup and transfer-only downloads

All 19 JVM tests and Android lint passed. New checks exercise per-file and bulk
phone cleanup, preservation of metadata/artwork and other titles' backups,
backup revision deletion, success/failure temporary cleanup, preservation of
existing downloads after failed installs, and connection/space gating.

On the physical Pixel and pen, the cache fixture installed a uniquely named
copy of selected ID 248 from a disposable cached source in Transfer only mode.
Read-back succeeded and that cached source was deleted. A second test downloaded
and installed the same uniquely named fixture, verified its complete SHA-256,
and confirmed the temporary phone directory was empty afterward. Per-file and
bulk phone cleanup were also exercised in isolated fixture directories.
The original pen inventory and existing phone download/backup names matched
after cleanup; the selected original cached source's hash matched too. The
previous retention preference was restored.

Physical UI checks exercised both retention choices, the clear-downloads and
clear-all confirmations (canceled on real data), actual deletion of a small
uniquely keyed phone fixture, preservation of the original offline download,
and the per-book Manage phone copies/delete confirmation. No original audio
or backup was selected for deletion. Bulk deletion of real family data,
process-kill/power-loss staging recovery, and network/USB interruption on the
physical device remain untested. Temporary failure cleanup is covered by JVM
checks, not a deliberate cable pull.

## Named profiles and reviewed selections

All 26 JVM tests and Android lint pass. New tests cover serial identity across
synthetic firmware/language/padding changes, independent inventories on the same
tree URI, persistent names/selections/family membership, corrupt-store protection,
shared audio IDs, additive plans, filename conflicts, wrong/stale destination
rejection and stable/legacy backup attribution.

On the connected physical pen, the parser recognized a serial. Repeated scans
retained its local profile UUID, and a fresh store reloaded its actual inventory.
An opt-in fixture created a synthetic offline profile with the same document-tree
URI; install and selection sync through that profile were refused. A reviewed
plan then added one uniquely named disposable copy to the real pen, verified its
full read-back SHA-256 and retained the phone source for another pen. Cleanup
removed only the generated file/profile/selection. Original filenames, sizes and
header IDs matched afterward.

Pixel UI checks exercised rename, My pens, a synthetic second profile, saved
inventory/last-observed presentation, absence of a removal action for an offline
book, family selection, a review showing an already-installed title, removal
from the selection and forgetting the synthetic profile. The test nickname and
selections were restored afterward. No original book was selected for deletion.

Only one physical pen was exercised during these checks. Recognition of the
owner's second physical pen, physical cable-swap timing, recognition across a
real firmware/language update, cold-start while disconnected, batch interruption
recovery and simultaneous USB connections remain separate acceptance. Synthetic
profiles are not evidence of compatibility with a second physical pen model.

## Pen Library public-release preparation — 2026-11-01

- English source plus 401 German and 401 French resources pass coverage,
  positional-format, plural-category and protected-literal checks. Translation
  tooling's 15 regression tests pass. This campaign is single-session author
  checked; independent translation review is not claimed.
- All 26 Kotlin unit tests and debug/release Android lint pass. Signed release
  APK/AAB build successfully. Hardware transport behavior remains subject to
  the physical acceptance above; a signed build is not proof of playback.
- A dedicated Android 15 emulator rendered the actual production app in all
  three languages. Four store screenshots per locale cover pen profiles,
  connected-pen detail, installed books and book detail. Only visibly labeled
  original sample data and original sample cover vectors appear in those media.
- Opt-in `demoReadOnly=true` instrumentation passed on the emulator: two sample
  profiles/three sample books, navigation, attempts at cache deletion, changing
  retention, renaming, selection edits, download/install/sync all blocked;
  original profile bytes, local audio fixture and previous selection preserved.
  The disposable audio marker was removed afterward. No physical pen writes.
- Publisher-page parsing deliberately retains German HTML field names as
  protocol data; they are not localized. Saved file-read problems use a stable
  code and display localized text rather than persisting translated messages.
- Additional release checks: Android 9's app-language selection persisted after
  process restart and rendered the French demo correctly. The actual CI-built
  code-101 APK installed on the screenshot emulator and passed demo navigation;
  its AAB/APK hashes and upload certificate were independently verified against
  the exact-source release receipt. Subsequent polish adds native singular/plural
  forms, app-locale date formatting on older Android, and a static download
  User-Agent so ordinary downloads do not send Android's default device-build
  User-Agent.
- Updated Pixel development app in place with its existing signing identity;
  cached metadata/ISBN/covers for product 248 and demo mutation guards passed.
  The current USB folder was unavailable for a fresh hardware rescan. No pen
  writes or deletion tests were attempted during release preparation.

## Moon Base local book import — 2026-11-21

- tttool verified the GME checksum and scripts for one welcome and three taps.
  The four extracted clips decode as 22,050 Hz mono Vorbis. The A4 PDF preserves
  eight 1,200 dpi patterns, with two dot weights for each action. The Brother
  laser print queue reported one completed sheet with scaling disabled.
- On Android 16, the system picker opened in Downloads. Pen Library installed
  the selected file onto an emulator's removable FAT volume. Independent
  SHA-256 checks matched the original phone file and finalized copy and confirmed
  the prior fixture was preserved. A renamed copy with the same book code and a
  file with a damaged checksum were both refused. Private staging was empty
  after the tests.
- On a physical Pixel 9 with the pen connected directly over USB, the app
  received access to the pen's top-level folder through Android's picker.
  Pen Library installed `Moon_Base.gme` from Downloads and reported successful
  read-back. A separate read-only check reopened the finalized file, confirmed
  book code 927 and matched its GME checksum and full SHA-256. Optical scanning
  and playback from the original sheet's Fine column were confirmed by the
  owner.

## Moon Base duplex story — 2026-11-21

- The four-page story reuses the successful Fine pattern. The Brother printer
  reported four impressions on two sheets, long-edge duplex at actual size.
- All 11 GME tracks decoded as 22,050 Hz mono Vorbis. tttool simulation played
  the four chapter tracks and exercised the alternating rover, antenna and
  rocket actions. The rocket trace was launch sound, explanation, launch sound.
- The original GME was removed through Pen Library after creating a verified
  phone backup. The app installed the story from Downloads over USB on the
  Pixel 9. A separate check reopened the final GME, matched its full SHA-256 and
  confirmed it retained book code 927. All 65 other audio files matched the
  previous inventory by filename, size and product ID. Physical scanning and
  playback of the new duplex story remain to be checked.


## 0.2.0 release checks — 26 November 2026

- Android unit tests and lint passed. The tagged release job passed the
  read-only demo instrumentation on a fresh Android 15 emulator, and captured
  the German setup, catalog, transfer action and profiles. The English, German
  and French store exports were also captured locally and visually reviewed.
- The tagged candidate (104) was checksum-verified, installed and launched on
  the disposable emulator. The same app code exercised the Android folder
  picker and installed an original standalone GME into a synthetic pen folder.
  The app showed verified completion, and a separate SHA-256 check matched
  the destination file to the source.
- The exact CI bundle reached Play internal testing and was submitted for
  production with the localized screenshots and descriptions. See
  [publication evidence](topics/play-publication.md#usb-setup-and-listing-update--26-november-2026).
- These checks used an emulator, a synthetic folder and Play's API. Physical
  USB and playback were not retested for this release.
