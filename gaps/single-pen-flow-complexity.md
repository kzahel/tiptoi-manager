# Single-pen flow complexity

The current UI exposes 13 screens behind a hamburger drawer
([`navigation.md`](../docs/topics/navigation.md),
[`MainActivity.kt`](../android/app/src/main/java/io/github/kzahel/tiptoimanager/MainActivity.kt#L45-L50))
and makes the common single-pen parent walk through a two-step Download →
Install flow by default (`AudioRetention.KEEP`). Starting a book transfer opens
Transfers. The drawer and other book transfer actions remain available while it
runs.

Direction: streamline the primary single-pen flow to "plug in, tap OK, done"
with direct one-tap install when connected, progressive disclosure for
multi-pen controls, and non-blocking transfer progress in
[`m2-ux-mocks-and-baseline.md`](../docs/milestones/m2-ux-mocks-and-baseline.md)
and [`m3-compose-ui-covers-and-i18n.md`](../docs/milestones/m3-compose-ui-covers-and-i18n.md).

Found 2026-12-04 while reviewing user feedback and planning post-launch UX improvements.
