# Catalog is German-only and cover coverage has gaps

[`Catalog.URL`](../android/app/src/main/java/io/github/kzahel/tiptoimanager/Content.kt#L47)
and [`PublisherUrls.CATALOG`](../android/app/src/main/java/io/github/kzahel/tiptoimanager/BookMetadata.kt#L27)
are hardcoded to German (`tiptoi2.csv` and `de_DE`), and UI localization covers
EN/DE/FR without Italian (`it`). In addition, [`LibraryStore.book()`](../android/app/src/main/java/io/github/kzahel/tiptoimanager/LibraryStore.kt#L73-L77)
hides cover artwork whenever multiple publisher editions share an audio file
with slightly different titles (`distinct().size == 1`), and older/unmatched
titles fall back to a generic icon with no custom local cover option.

Direction: audit FR/IT Ravensburger catalog endpoints and cover miss categories
in [`m1-hardening-and-virtual-usb.md`](../docs/milestones/m1-hardening-and-virtual-usb.md)
Slice 4, then ship improved cover matching, local cover photos, Italian UI, and
multi-language catalogs in
[`m3-compose-ui-covers-and-i18n.md`](../docs/milestones/m3-compose-ui-covers-and-i18n.md).

Found 2026-12-04 while reviewing Play country installs (DE/CH/AT/FR) and library cover coverage.
