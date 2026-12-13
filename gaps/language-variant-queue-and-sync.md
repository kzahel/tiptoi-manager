# Queued and synced language variants can sit beside another language

On Android, Title Details replaces **Put on pen** with a confirmed **Switch to
<language>** when another language of the same 1-to-1 book is on the connected
pen ([contract](../docs/topics/pen-storage.md#per-book-language-switch-android)).
The Library card for that title also hides its `+`. Some other write paths still
key only on filename:

- **Queue for next connect** (unplugged pen), the Sync Review plan
  (`PenPlan`) and opt-in automatic loading of queued titles can add a second
  language next to the one already on the pen. Tapped `system/download.log`
  requests are not affected: they settle by pen language.
- More → Phone copies & backups still restores a backup by filename. Title
  Details disables Restore backup beside another language, but the More list
  does not check language variants yet.
- The switch has JVM/virtual-USB evidence only (`LanguageSwitchTest`). No
  physical-pen run of backup → remove → adapted install, or of the rollback
  after a failed install, is recorded in the [acceptance ledger](../docs/acceptance.md).
- iOS has no per-book language switcher yet.

Direction: let `PenPlan` flag an addition whose audio ID matches a different
language variant already on the pen (`CatalogLanguageVariants`), so Sync Review
offers the same backup-first switch. Then record one physical switch on a
4th-gen pen.

Found 2026-12-13 while adding the Android per-book language switcher.
