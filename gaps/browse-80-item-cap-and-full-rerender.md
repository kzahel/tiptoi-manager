# Browse 80-item cap and full-tree re-renders

[`MainActivity.kt`](../android/app/src/main/java/io/github/kzahel/tiptoimanager/MainActivity.kt#L288-L291)
rebuilds the entire view tree via `root.removeAllViews()` on state updates and
renders book lists inside a plain `ScrollView` capped at `entries.take(80)`
([`MainActivity.kt`](../android/app/src/main/java/io/github/kzahel/tiptoimanager/MainActivity.kt#L703-L712)).
This resets scroll position on updates, prevents browsing the full catalog
without searching, and blocks visual cover grids and dark-mode polish.

Direction: migrate the UI layer to Jetpack Compose + Material 3 with
`LazyColumn`/`LazyVerticalGrid` in
[`m3-compose-ui-covers-and-i18n.md`](../docs/milestones/m3-compose-ui-covers-and-i18n.md).

**Progress (M3 Slice 4, 2026-12-05).** The Compose `LibraryScreen` renders every
catalog entry in a 2-column `LazyVerticalGrid` or a `LazyColumn` with no cap
(`LibraryScreenModelTest`, `LibraryScreensTest` scroll past 80 items). The shipped
`MainActivity` still uses the capped list until the Slice 5 cutover.

Found 2026-12-04 while auditing `MainActivity.kt` for UI modernization.
