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

Found 2026-12-04 while reviewing user feedback and planning post-launch UX improvements.

Progress 2026-12-05: the M3 Compose Pen tab screens (connect wizard with the
annotated Allow diagram, simplified Pen Home with hidden multi-pen controls,
1-tap waiting/tapped-title hero cards, and Storage) exist behind JVM and Compose
UI tests but are not shown until `MainActivity` cuts over in a later slice; the
shipped flow is unchanged.

Progress 2026-12-05 (M3 Slice 5): `MainActivity` now shows the Compose app: 3
tabs, one-tap **Put on pen** in either retention mode with inline progress and a
non-blocking transfer pill, multi-pen controls only with 2+ pens, and opt-in
per-pen automatic loading. Covered by JVM, Compose UI and emulator demo tests.
Remaining before closing: a household re-test of the plug-in → Allow → install
flow on a physical pen ([acceptance](../docs/acceptance.md)).
