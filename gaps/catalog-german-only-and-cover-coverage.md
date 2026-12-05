# Catalog is German-only and cover coverage has gaps

The app uses the German-oriented station CSV and the anonymous `de_DE`
metadata endpoint. The Compose UI supports EN/DE/FR/IT. Unmatched titles
show fallback art unless the user adds a local cover photo.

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
product. That replay measured URL selection. A separate Android 35 check
decoded and displayed live covers and matched metadata for audio ID 248.
[Live cover verification](../docs/acceptance.md#anonymous-de-catalog--live-cover-verification--2026-12-04)
[Cover audit](../docs/topics/book-metadata.md#anonymous-catalog-cover-audit-2026-12-04) ·
[D17](../docs/decisions.md)

**Still open.** Regional `fr_FR` (81 products), `it_IT` (20) and `nl_NL`
(77) on the same host require `sso.ravensburger.de/token` application OAuth on
origin misses (a 2026-12-05 probe confirmed Cloudflare serves `200` anonymously
only while warm via `cache-control: public, max-age=3600` / `cf-cache-status:
HIT` — e.g. `de_DE` and warm `fr_FR`, while cold `it_IT`/`nl_NL` return `401`).
Sampled FR/IT `.gme` files and `/360/` JPEGs are publicly reachable on
Ravensburger CDNs, but neither `tiptoi2.csv` mirror lists FR/IT `.gme` files
(so regional downloads would need size/audio-ID discovery from the `.gme` header
rather than CSV). The 3 unmatched German files still show the generic icon.
[Manager 5.3 evidence](../docs/topics/research.md#official-tiptoi-manager-53-and-regional-catalogs-2026-12-04)

As of 2026-12-05, the Catalog Languages setting is independent of the app
language, with endpoints, caches, and refresh keyed by `CatalogLanguage`.
Unusable upcoming catalogs (`fr_FR`, `it_IT`) are shown as disabled "Coming
soon" rows so users cannot accidentally hide the live German catalog, and
`PenSessionStore` clamps stored selections to live-supported feeds. Title
Details supports edition selection and app-private cover photos. The gap stays
open pending a reliable FR/IT catalog & GME-size/ID ingestion path.
[Book metadata](../docs/topics/book-metadata.md#network-and-local-caches)

Found 2026-12-04 while reviewing Play country installs (DE/CH/AT/FR) and library cover coverage.
