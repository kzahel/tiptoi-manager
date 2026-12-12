# Regional catalogs and cover coverage

Android and iOS support five hosted catalogs. The German station CSV and
anonymous `de_DE` metadata endpoint remain the German fallback. The Compose
UI supports EN/DE/FR/IT. Unmatched titles show fallback art unless the user
adds a local cover photo.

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

On 2026-12-08, direct anonymous requests returned `de_DE` (340 products),
`fr_FR` (81), `nl_NL` (77) and `ru_RU` (12). `it_IT` and `en_GB` returned
HTTP 401. A previously saved Italian snapshot has 20 products. The local
snapshot script retains those files across failed refreshes.
[Snapshot workflow](../docs/topics/book-metadata.md#local-catalogue-snapshots)

Later that day, anonymous `fr_FR` and `ru_RU` requests also returned HTTP 401
with `CF-Cache-Status: BYPASS`. A fresh Manager 5.3 run in the Windows test VM
populated its Italian search index without a user sign-in. All 20 indexed
article IDs matched the saved snapshot. An anonymous request from the same VM
still returned 401 with `CF-Cache-Status: BYPASS`. The index stores article ID,
name and kind. The local files found during the run did not include an export
of the full catalogue with game-file metadata.

A follow-up checked the public station CSV aliases and a community deployment.
The German CDN aliases returned catalogue rows. The equivalent country paths
for FR, IT, NL and RU returned 404. All five JSON files in the community
deployment returned empty `products` arrays.
[Community deployment](https://github.com/tooreht/tiptoi-manager-static/tree/gh-pages/api)

Ravensburger’s public OAuth discovery advertises `client_credentials`, a
`tiptoi_read` scope and a registration endpoint. The endpoint advertises POST
and returned HTTP 500 to an unauthenticated request with malformed JSON. This
response did not establish whether self-service registration is available.
Third-party entitlement to the regional catalogue remains unverified. The
publisher’s download page still lists Manager 5.3 for Windows and macOS.
[OAuth discovery](https://sso.ravensburger.de/.well-known/openid-configuration) ·
[Manager downloads](https://www.ravensburger.de/de-DE/entdecken/tiptoi/tiptoi-manager)

As of 2026-12-05, the Catalog Languages setting is independent of the app
language, with endpoints, caches, and refresh keyed by `CatalogLanguage`.
Unusable upcoming catalogs (`fr_FR`, `it_IT`) are shown as disabled "Coming
soon" rows so users cannot accidentally hide the live German catalog, and
`PenSessionStore` clamps stored selections to live-supported feeds. Title
Details supports edition selection and app-private cover photos. The gap stays
open pending a reliable FR/IT catalog & GME-size/ID ingestion path.
[Book metadata](../docs/topics/book-metadata.md#network-and-local-caches)

**2026-12-11 update.** The live audit verified **506/506** GME files with
public Range probes across the five saved DE/FR/IT/NL/RU catalogs. Two German
files had the same audio ID across the JSON and CSV hosts, with different
byte sizes.

| File | Audio ID | JSON URL on `files.tiptoi.ravensburger.cloud` | CSV URL on `cdn.ravensburger.de` |
| --- | --- | --- | --- |
| `SMART_Kronjuwelen.gme` | 317 | 26,779,683 bytes | 26,735,899 bytes |
| `WWW_Quiz_Insekten.gme` | 326 | 25,606,686 bytes | 25,642,138 bytes |

A same-day spot check of 160 distinct URLs reproduced those differences and
found 46 audio IDs in both FR and NL, including 53, 68 and 248. Comparing
the live FR and NL probes with the German station CSV found 66 shared IDs
for DE/FR and 59 for DE/NL. Within FR, ID 53 covers 6 figurine files and
ID 68 covers 4 nature and quiz files. Within NL, ID 53 covers 5 figurine
files and ID 68 covers 5 quiz files. The exact URL owns the probed size and
ID, and filenames preserve distinct downloads within shared-ID groups.

The [D21](../docs/decisions.md) service in [`services/catalog/`](../services/catalog/README.md)
serves last-good v1 JSON for these locales at `tiptoi.graehlarts.com`. Android
and iOS use all five hosted feeds, with the original German endpoints as the
fallback. Unmatched titles use fallback artwork.

**2026-12-12 update.** All five hosted feeds (`de_DE`, `fr_FR`, `it_IT`,
`nl_NL`, `ru_RU`) are now verified live from `tiptoi.graehlarts.com` on both
Android 35 emulator (matching manifest counts/ETags + zero-network offline
cached reload) and physical iPhone SE (iOS 27.2.1, 511 combined titles cached
locally with Ravensburger covers). Remaining items in this gap are unmatched
publisher cover coverage and physical Android/iOS pen download + playback
confirmation. [2026-12-12 acceptance](../docs/acceptance.md#hosted-5-locale-catalog--cross-platform-verification--2026-12-12)

Found 2026-12-04 while reviewing Play country installs (DE/CH/AT/FR) and library cover coverage.
