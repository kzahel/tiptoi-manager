# Catalog is German-only and cover coverage has gaps

The app uses the German-oriented station CSV and the anonymous `de_DE`
metadata endpoint. The UI supports EN/DE/FR/IT. Unmatched titles show a generic
icon, and there is no local cover photo option.

**German covers restored (2026-12-04).** German metadata now comes from
`https://api.tiptoi.ravensburger.com/api/v2/catalog/de_DE` without OAuth, so
Play, preview, PR and local builds all receive it. The legacy
`ttapiv2.ravensburger.com` feed returns empty arrays. Refresh uses
`If-Modified-Since`, keeps the cache on `304`, and keeps the last good
snapshot on an empty or failed response. The feed's `gameFiles[].id` is a
backend catalog ID rather than the pen's GME audio ID, so metadata joins by
case-insensitive filename. `tiptoi2.csv` and GME headers stay authoritative
for audio IDs. A pen file or backup whose header is unreadable, or whose
observed ID contradicts the CSV entry for that filename, gets no publisher
metadata. When editions sharing a file disagree on title, rows and
Details show a representative image-bearing edition's cover. They keep the
filename-derived title and the multiple-editions disclosure. A JVM replay of
today's live CSV (321 entries) and feed (340 products) through the app's code
found a cover for **317 of 320** non-support entries: 307 single-title and 10
representative multi-edition covers. Three filenames have no publisher
product. That replay measured URL selection only; emulator decoding and
screenshots against the new catalog are still to be recorded.
[Cover audit](../docs/topics/book-metadata.md#anonymous-catalog-cover-audit-2026-12-04) ·
[D17](../docs/decisions.md)

**Still open.** Regional `fr_FR` (81 products), `it_IT` (20) and `nl_NL`
(77) on the same host return HTTP 401 anonymously. The official Manager
uses `sso.ravensburger.de/token` application OAuth. Sampled FR/IT `.gme` files
and `/360/` JPEGs are publicly reachable on Ravensburger CDNs. The 3 unmatched
German files still show the generic icon.
[Manager 5.3 evidence](../docs/topics/research.md#official-tiptoi-manager-53-and-regional-catalogs-2026-12-04)

Next steps (M3): add Italian UI independently of audio feeds, keep a separate
catalog-language setting, add an edition selector, offer generic and
local-photo fallbacks, and gate FR/IT catalog downloads on a verified
publisher source or integration path.
[M3 plan](../docs/milestones/m3-compose-ui-covers-and-i18n.md)

**Progress (M3 Slice 4, 2026-12-05).** Compose screens add a Catalog
Languages sheet (DE live; FR/IT labeled *publisher feed pending* with an
in-Library notice instead of silently hiding titles), an edition selector,
and app-private local cover photos for custom or unmatched titles
([local cover photos](../docs/topics/book-metadata.md#network-and-local-caches)).
They reach users with the Slice 5 `MainActivity` cutover; FR/IT downloads
remain gated as above.

**Progress (M3 Slice 6, 2026-12-05).** Italian UI shipped, and all Compose
copy is now localized in EN/DE/FR/IT. Catalog endpoints, caches and refresh
are keyed by `CatalogLanguage`. A refresh with FR/IT selected fetches only
`de_DE`, never requests the 401 regional feeds, and reports them as not yet
available. The gap stays open until a usable FR/IT publisher source exists.

Found 2026-12-04 while reviewing Play country installs (DE/CH/AT/FR) and library cover coverage.
