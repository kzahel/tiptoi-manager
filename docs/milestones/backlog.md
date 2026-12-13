# Queued Feature & Engineering Backlog

Ideas and future tracks acknowledged by the owner, intentionally deferred until
M1–M3 stabilize the core everyday experience. Pull an item into its own
`docs/milestones/<slug>.md` plan when ready to build.

## Next Up (Near-Term)

- **Gentle Review, Share & Support Prompts (for users who succeed on a real pen):**
  Built on the local-only `LocalUsageStats` counters (`usage-stats.json`, zero
  telemetry), prompt satisfied parents—only after verified book installs onto a
  physical tiptoi pen with no recent failures, and never in Demo mode—to:
  - leave a Google Play review (Play In-App Review API),
  - share Pen Library with a partner or other tiptoi parents (native share sheet
    with localized copy), and
  - optionally support independent development (Play Billing tip jar in Play
    builds; regional options such as TWINT/PayPal/GitHub Sponsors on web and
    non-Play channels).
  Keep prompts dismissible, spaced across separate sessions, and strictly
  non-blocking.

## Product & Family Features

- **Guest / Birthday Party Quick-Load ("Bring your tiptoi"):**
  Plug in a visiting friend's pen and quick-load a chosen bundle of books or a
  custom party game without saving a permanent profile or touching any of the
  guest's existing files. Fits naturally on top of the non-overwriting
  `PenStorage` and `TransferQueue` seams.
- **Auto-prompt from missing-book taps on the pen:**
  Run a controlled physical-pen before/after experiment (tapping an uninstalled
  book's start symbol, then inspecting USB files including
  `system/download.log`) to see whether the pen persists pending requests. If
  hardware evidence proves a readable format, offer a one-tap *"Load the book
  your child just tapped"* prompt on plug-in.
  See [`../../gaps/missing-book-tap-detection-unproven.md`](../../gaps/missing-book-tap-detection-unproven.md).
- **Custom books, overrides & printable game kits:**
  Expand [`../topics/custom-books.md`](../topics/custom-books.md) and
  [`../../examples/moon-base/README.md`](../../examples/moon-base/README.md)
  into smoother workflows for parent/kid-created stories, read-aloud companion
  sheets, and printable tiptoi games (including in-app cover photos and easier
  custom `.gme` management).
- **Companion-file dependency graph:**
  Automatically surface companion files (e.g., figures, Wissen & Quizzen sets)
  when selecting a multi-file product so parents do not miss required audio.

## Engineering & Hardware Compatibility

- **GME header-fingerprint indexing & upstream update detection:**
  Record and publish a lightweight header fingerprint in the D21 catalog index
  (`services/catalog/`) from the first ~96–128 bytes already fetched during HTTP
  Range probes (`sizeBytes`, `audioId`, embedded `YYYYMMDD` build date, version
  string, header language, and a hash of the leading header/offset table with
  the language field masked out), and read the same prefix during pen scans.
  This enables instant, zero-full-read cross-referencing on USB 2.0 pens—both
  for detecting upstream Ravensburger audio updates and for identifying renamed
  or adapted official `.gme` files without hashing 50–150 MB payloads on attach.
- **Second physical pen & multi-device acceptance:**
  Verify sequential recognition of two distinct physical pens, firmware-update
  profile stability, and phone reboot grant persistence.
  See [`../../gaps/second-pen-and-other-hardware-unverified.md`](../../gaps/second-pen-and-other-hardware-unverified.md).
- **`libaums` direct USB mass-storage fallback:**
  Evaluate only if real users report Android phones/tablets whose SAF
  providers fail to expose the pen volume or lack rename support.
- **Interrupted `.part` file recovery:**
  Safely detect and offer cleanup for orphaned `.tiptoi-manager-*.part` files
  left behind by abrupt cable unplugs, process death or power loss. Cooperative
  cancellation while the pen is accessible removes the active transfer's
  staging file.
- **QEMU virtual USB mass-storage testing:**
  Optionally attach a virtual FAT32 disk image in CI emulator runs to test
  `UsbManager` / `StorageVolume` detection above the SAF `DocumentsProvider`
  layer.
