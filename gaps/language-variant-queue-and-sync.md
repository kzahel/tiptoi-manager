# Queued and synced language variants can sit beside another language

- Both Android and iOS implement per-book 1-to-1 audio language switching on Title
  Details ([contract](../docs/topics/pen-storage.md#per-book-language-switch-android-and-ios)).
  iOS enforces the collision guard across Title Details, Phone Storage restore,
  queued/auto-installs, sync planning, and pre-rename staging in `PenLibraryCore`.
- On Android, Title Details replaces **Put on pen** with a confirmed **Switch to
  <language>** and the Library card hides its `+`, while some secondary Android
  write paths still key only on filename:
  - **Queue for next connect** (unplugged pen), the Sync Review plan
    (`PenPlan`) and opt-in automatic loading of queued titles can add a second
    language next to the one already on the pen. Tapped `system/download.log`
    requests are not affected: they settle by pen language.
  - More → Phone copies & backups still restores a backup by filename. Title
    Details disables Restore backup beside another language, but the More list
    does not check language variants yet.
- The combined switch flow has JVM / SwiftPM / virtual-pen evidence only
  (`LanguageSwitchTest`, `TransferQueueTests`). No physical-pen run of
  backup → remove → adapted install is recorded in the
  [acceptance ledger](../docs/acceptance.md) yet.

Direction: bring Android's `PenPlan` / More backup-restore collision guards to
parity with iOS core (`CatalogLanguageVariants`), and record one physical
switch run on a 4th-gen pen.

Found 2026-12-13 while adding the Android per-book language switcher.
