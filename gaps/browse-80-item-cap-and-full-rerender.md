# Browse 80-item cap and full-tree re-renders

[`MainActivity.kt`](../android/app/src/main/java/io/github/kzahel/tiptoimanager/MainActivity.kt#L258-L261)
rebuilds the entire view tree via `root.removeAllViews()` on state updates and
renders book lists inside a plain `ScrollView` capped at `entries.take(80)`
([`MainActivity.kt`](../android/app/src/main/java/io/github/kzahel/tiptoimanager/MainActivity.kt#L670-L679)).
This resets scroll position on updates, prevents browsing the full catalog
without searching, and blocks visual cover grids and dark-mode polish.

Direction: migrate the UI layer to Jetpack Compose + Material 3 with
`LazyColumn`/`LazyVerticalGrid` in
[`m3-compose-ui-covers-and-i18n.md`](../docs/milestones/m3-compose-ui-covers-and-i18n.md).

Found 2026-12-04 while auditing `MainActivity.kt` for UI modernization.
