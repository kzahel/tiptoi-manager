# Single-pen flow complexity

The `v0.3.0` UI exposed 13 screens behind a hamburger drawer
([`navigation.md`](../docs/topics/navigation.md)) and made the common single-pen parent walk through a two-step Download →
Install flow by default (`AudioRetention.KEEP`). Starting a book transfer opened
Transfers.

Direction: streamline the primary single-pen flow to "plug in, tap OK, done"
with direct one-tap install when connected, progressive disclosure for
multi-pen controls, and non-blocking transfer progress in
[`m2-ux-mocks-and-baseline.md`](../docs/milestones/m2-ux-mocks-and-baseline.md)
and [`m3-compose-ui-covers-and-i18n.md`](../docs/milestones/m3-compose-ui-covers-and-i18n.md).

As of M3 Slice 7 (2026-12-05), Compose has three tabs, one-tap **Put on pen**
with inline progress, a non-blocking transfer pill and multi-pen controls
when at least two pens are known. Emulator checks cover the first-run Allow
screen, the read-only demo action, four UI languages and 150% font at 320dp.
A household re-test of plug in → Allow → Put on pen → playback remains
pending. [M3 acceptance](../docs/acceptance.md#m3-final-compose-audit--2026-12-05)

Found 2026-12-04 while reviewing user feedback and planning post-launch UX improvements.
