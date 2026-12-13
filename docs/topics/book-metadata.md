# Publisher metadata and covers

Android and iOS load five locales from the D21 public catalog index. The German
station CSV and anonymous publisher catalog ([D17](../decisions.md)) remain
the German fallback.

When provided, product category labels take priority over title, series and
filename clues in the M3 product-kind decision. Older metadata without
categories still uses those clues.

## Matching and editions

A publisher product is identified by an article number. Its `gameFiles` list
filenames (with a URL-basename fallback when `fileName` is blank, validated by
`Catalog.safeFilename`). On `api.tiptoi.ravensburger.com`, `gameFiles[].id`
is an opaque backend record ID, not the pen's GME audio product ID. The app
keeps it only as `AudioReference.catalogFileId` and never compares it with
audio IDs. Metadata joins CSV entries, pen files and backups to publisher
products by **case-insensitive filename**. The hosted index gets audio IDs
from GME headers, with the German CSV supplying verified upstream records for
its own URLs. Transfers still verify the GME header and checksum. Legacy replacement-character pen filenames are repaired to
their catalog spelling before lookup. The support file (`WissenManage.gme`,
ID `14999`) is excluded from metadata.

For an installed pen file or phone backup, the observed header ID takes
precedence over the CSV entry's ID. A file with an unreadable header gets no
publisher metadata or cover. A file whose observed ID differs from the CSV
entry for the same filename is treated as a conflict and also gets none. For
example, a custom file can reuse a known book's filename, or a file with
header ID `14999` can use a book filename. It keeps its filename-derived
title.

Multiple publisher editions may share one file and the app retains each
matching product. Ordering is deterministic by numeric article number.

- **One distinct title.** Title, series, description, age and the on-demand
  ISBN lookup use the first image-bearing edition, or the first edition if
  none has an image.
- **Disagreeing titles.** `LibraryStore.book` returns nothing, so the app
  shows the filename-derived title and no invented description.
  `LibraryStore.coverBook` still supplies the first image-bearing edition as
  representative artwork for Browse, Installed, Downloads, Selection, Plan and
  Details. The cover's accessibility label uses the visible filename-derived
  title, not the representative edition's title. The info button lists every
  matching edition with the multiple-editions notice. Publisher-page details
  are requested on demand for the first five editions.

The info button lists publisher article numbers separately from audio IDs and
versions. ISBNs and page counts are fetched on demand from the matching
publisher product page. The structured Product `mpn` must match the article,
and the ISBN checksum must validate. Page counts recognize German, French,
Italian and Dutch labels. ISBNs are never derived from audio IDs,
article numbers or filename guesses. Some products have no ISBN or unavailable
pages; their audio remains usable. A multi-edition match is labeled explicitly.

## Network and local caches

On Android and iOS, startup loads cached catalogs entirely from disk. Browse
shows cached entries for the active language selection. Pen-file metadata uses
every cached locale, including inactive ones. `system/download.log` taps resolve
against the active languages only ([pen storage](pen-storage.md#tap-requests-and-pen-language)).
An audio ID shared by several candidate files remains ambiguous.

**Default catalog language (Android).** Until the user picks catalog
languages (Library pill or More, persisted as `catalogLanguages`), the
selection follows the device language: `CatalogLanguage.defaultForLocale`
maps `de`/`fr`/`it`/`nl`/`ru` to that live feed and anything else to German.
When a connected pen reports a known firmware language with a live feed
(`GERMAN`, `FRENCH`, `ITALIA`/`ITALIAN`, `DUTCH`, `RUSSIA`/`RUSSIAN`, through
`GmeLanguage` normalization), `PenSessionStore.adoptPenLanguageIfDefault`
selects that one language. The newly active feed then gets a background check
if it is missing or stale. The adopted language is stored only as the
automatic default (`autoCatalogLanguages`), so the next launch starts with it.
A manual choice is never overridden, by later pens or by the device language.
Demo mode never adopts a language.

**Background caching of inactive feeds (Android).** After each manual or
background refresh of the active languages, `LibraryStore` also checks the
other live feeds that are stale. All five together are about 124 KB, and the
checks use the same ETag/304 validators and 24-hour freshness. These checks
are silent and best effort: no German direct fallback, no new entry in
`unavailableCatalogs`, no change to the active selection, Browse or tap
resolution, and a failure keeps any cached copy until the next check. A
successful background check *removes* that language from
`unavailableCatalogs`, so re-enabling it later never shows a stale
"unavailable" banner for a freshly cached feed.
`LibraryState.cachedEntryLanguages` records the feed language of every cached
entry (first feed wins for a file listed twice), and
`LibraryState.cachedCatalogsByLanguage` keeps each feed's own list before that
deduplication. Together they drive 1-to-1 per-book language variants across
Library (unifying active, installed, and backed-up variants into one card while
keeping companions and custom files separate), Title Details, and settling
already-satisfied 1-to-1 tap requests ([pen storage](pen-storage.md#per-book-language-switch-android-and-ios)),
so a user browsing one language can switch a book to another without creating
duplicate Library rows or stale tap prompts. Demo mode makes no request.

- The hosted index accepts only the five exact HTTPS locale paths. Each
  payload is capped at 20 MB and validated before replacing
  `catalog-v1-<locale>.json`. The companion `catalog-v1-meta-<locale>.json`
  ties the request URL, ETag, Last-Modified and last successful check time to
  the payload's SHA-256. The validator is removed before payload replacement.
- With a loaded cache, both apps schedule a silent background check after
  startup and on foreground entry when an active locale is due. A locale
  is fresh for 24 hours after its last successful check. Adding languages
  checks only newly selected locales whose caches are missing or stale.
  Removing a language makes no request. Automatic checks are skipped in
  demo mode and on an empty install. A fresh install begins catalog
  downloads when the user taps Refresh.
- Manual Refresh checks all selected locales. Both kinds of refresh run
  on a dedicated serial worker and send validators for intact cache files.
  HTTP 304 advances the check time and keeps the payload bytes.
  Background failures preserve cached data and leave user-facing status
  and errors alone.
- If the hosted German request or payload fails, both apps try
  `https://cdn.ravensburger.de/db/tiptoi2.csv` and the anonymous
  `https://api.tiptoi.ravensburger.com/api/v2/catalog/de_DE`. A successful
  fallback saves `catalog.csv` and `book-metadata/catalog.json` before
  removing the hosted German payload. A failed fallback keeps the hosted
  copy. Existing installs with only the legacy files load offline. For the
  other locales a failed refresh keeps any cached copy. After a manual
  refresh, the Library identifies any affected selected languages.
- Audio URLs use `cdn.ravensburger.de/db/applications/` or
  `files.tiptoi.ravensburger.cloud/applications/`. Images use HTTPS
  `/images/` URLs on `cdn.ravensburger.de` or `ravensburger.cloud`.
  Hosted filenames must match the decoded final segment of their audio URL.
  Publisher detail requests and links use the supplied, allowlisted German,
  French, Italian or Dutch shop URL without a query string. The direct
  German fallback constructs the German PDP URL from the article number.
  Hosted products without an allowlisted shop URL skip the page lookup and
  omit the publisher link.

Covers are fetched when their views are drawn, not for every offscreen row.
Image downloads have a byte limit, checked dimensions and sampled bitmap
loading. Stale view callbacks cannot put another book's artwork into a reused
view. Memory cache is bounded to 12 MiB; the app-owned disk cover cache to
64 MiB. Cache eviction affects covers only, never pen files or audio downloads.
Already cached images, catalog information and ISBNs remain usable offline.
Unvisited artwork may still need a connection. A successful catalog
refresh clears failed-image attempts so temporary failures can be retried.

**Local cover photos (M3 Slice 4, not yet wired into `MainActivity`).**
`CoverOverrides` stores a user-picked photo for a custom or unmatched title
under app-private `cover-overrides/`. The file name is the SHA-256 of the
trimmed, lowercased `.gme` filename, so no name becomes a path. Input is capped
at 40 MiB using an app-private temporary file. The codec samples by the
longer side, applies EXIF rotations and reflections, and flattens transparency
onto white. The resulting JPEG contains no source EXIF and is at most 720 px
and 512 KiB. A verified-size JPEG replaces the previous photo by atomic rename.
Interrupted writes are cleared at startup. Overrides never leave the
phone: they are not uploaded, never written to a pen, and live outside the
audio download, temporary-transfer and backup roots, so phone-audio cleanup and
override removal never touch each other. Precedence is local photo, then
publisher (or demo) artwork, then generic fallback art. Title Details offers
the photo action only when there is no publisher cover or a photo already
exists, so a publisher cover is replaced only by an explicit user choice. Demo
mode never shows or changes household photos.
Save and removal notify the Compose model adapters. Replacing one photo changes
its cover generation even if the filesystem modification time stays the same.

No household inventory, pen identity or playback data is sent in these requests.
The catalog request carries no credentials. `PublisherHttp` still refuses to
follow a redirect for any authorized or form request, and every redirect hop
must pass the same allowlist. Descriptions are parsed as plain text;
downloaded HTML is not executed.

## Local catalogue snapshots

Use the Python 3 script to fetch the five regions offered in Manager 5.3 or
refresh a specific locale. It saves the publisher JSON to the repository's
ignored `.local/catalog-sync/snapshots/<locale>.json` by default.

```sh
python3 scripts/fetch_catalogs.py fetch
python3 scripts/fetch_catalogs.py fetch fr_FR it_IT
python3 scripts/fetch_catalogs.py import it_IT /path/to/italian-catalog.json
```

The script uses direct anonymous HTTPS. A failed fetch, including HTTP 401,
keeps the last valid snapshot and returns a nonzero exit status after checking
the other requested locales. A change in product order alone keeps the saved
file. Local imports use the locale supplied on the command line and run the
same validation as a download. `--output-dir` before `fetch` or `import`
selects another directory. Pass `en_GB` explicitly to probe the English
endpoint. These snapshots are for local research.

For a local scheduled run, use `python3 scripts/fetch_catalogs.py fetch --json`
from the checkout or give the scheduler the absolute path to the script.
Each run produces one JSON line with a UTC completion time and one result per
requested locale. `saved` and `unchanged` indicate a valid publisher response.
`kept_snapshot` means an earlier file is still available after a failed refresh.
`unavailable` means there is no valid saved file. Check the exit status or
`all_refreshed` to tell whether every locale refreshed during that run.

## Read-only catalog service (D21)

The [D21](../decisions.md) public catalog index serves v1 JSON at
`tiptoi.graehlarts.com`. The Python service in [`services/catalog/`](../../services/catalog/README.md)
imports or polls DE, FR, IT, NL and RU snapshots and serves the latest good
compiled catalogs through upstream cache misses. Android and iOS use the
live endpoint ([client behavior](#network-and-local-caches)). Physical-device
verification remains open. [Catalog coverage gap](../../gaps/catalog-german-only-and-cover-coverage.md)

Direct Ravensburger URLs remain the source of audio, covers and on-demand
publisher page details. The index accepts no accounts or user/pen uploads
and has no analytics.

- `/v1/manifest.json` contains `schemaVersion: 1`, `updatedAt` and the list
  of populated locales with their catalog paths, update times, file and
  product counts, and ETags.
- `/v1/catalog/<locale>.json` contains `schemaVersion: 1`, `locale`,
  `updatedAt`, `sourceUpdatedAt`, `files` and `products`. Each file has
  `filename`, `audioId`, `version`, `url`, `sizeBytes` and `support`.
  Products have `article`, `title`, optional `series`, plain-text
  `description` and `shortDescription`, `ageFrom`, `ageTo`, `categories`,
  `thumbUrl`, `coverUrl`, `shopUrl`, and `files` references with
  `filename` and `catalogFileId`. Support files stay out of product references.
- A public Range request for the first 24 bytes verifies the GME header and
  reads the audio ID, with the total byte size taken from the response for
  that **exact URL**. File identity includes filename and audio ID. The
  publisher's `gameFiles[].id` stays a catalog record ID. German filenames
  missing from the JSON candidates are supplemented from `tiptoi2.csv`.
  These extra records use the CSV's own CDN URL and its probe when available.
  If the probe is missing or temporarily unavailable, only the exact CSV
  row can supply that URL's ID and size. Invalid or gone files suppress the
  CSV fallback.
- GET and HEAD use the same weak `W/"<digest>"` ETag for gzip and identity.
  `updatedAt` tracks compiled content changes. A successful unchanged
  refresh can advance `sourceUpdatedAt` while the weak ETag remains stable.
  `If-None-Match` can return HTTP 304.
- The poller targets 24-hour freshness. Stale locales get a fast burst during
  07:00–19:00 UTC at most once per day. After 12 misses with a 5-minute
  interval it backs off to 15 minutes for 8 misses, then 30 minutes for 8
  misses, and finally 60 minutes, with jitter. The German CSV refreshes
  daily and retries failures after 2 hours. Bounded weekly HEAD checks
  re-probe changed objects. Transient failures preserve prior verified
  probes. Confirmed HTTP 404/410 removes the affected exact URL.
- A proposed empty catalog or shrink of more than 40% leaves the last-good
  snapshot in place and records `publish_rejected`. Confirmed gone URLs
  can still be removed from that snapshot. `/healthz` reports population and
  freshness, and checks poller liveness and its 10-minute heartbeat when
  the poller is enabled.

## Build configuration

German metadata and covers need no build configuration. Play, preview, PR and
local developer builds fetch them directly and anonymously. The earlier
`ttapiv2.ravensburger.com` catalog required an application-client OAuth
registration and now returns empty arrays. Its plumbing is retained only for
compatibility: `TIPTOI_CATALOG_CLIENT_FILE`, the ignored `catalogClientFile`
entry in `android/local.properties`, the `CATALOG_CLIENT_ID` and
`CATALOG_CLIENT_SECRET` build fields and the CI secrets still build. The app
no longer reads them, and `BookMetadataStore` accepts them only as unused
defaulted constructor parameters. D21 uses public catalog snapshots without
requiring the official client's application OAuth credentials. The earlier
client flow was researched in the pinned MIT-licensed
[desktop manager](https://github.com/geeks-r-us/tiptoi-manager/blob/8c4abc1090f844934986198e821f6a6c4d7d353e/src/tiptoi_manager/infra/ravensburger_api.py);
no reference checkout is a runtime or build input.

## Evidence

On 2026-11-01 the live publisher catalog returned 343 products with images.
That is an upstream observation, not a promised count or complete mapping of
all CSV files. The Pixel matched audio ID 248 to article 49230, fetched its
publisher-confirmed ISBN and decoded both thumbnail and larger artwork. A
second cached-only instrumentation run read the stored metadata, ISBN and
images without making network requests. The UI exposed covers, description,
info fields and query restoration after Back. Raw responses and screenshots
remain ignored; publisher artwork and descriptions are not bundled in Git or
in the APK.

### M1 Slice 4 coverage audit (2026-12-04)

The app's `Catalog.parse` accepted 321 GME entries. The live `de_DE` response
contained zero products even after successful application OAuth.
`BookMetadataParser.parseCatalog` rejects an empty `products` array, so an
empty refresh preserves any previously cached metadata. A JVM replay of the
live response through the app's parser and `LibraryStore.book` with an empty
cache selected **0 of 321 catalog covers (0%)**, or **0 of 320** when the
`14999` support file is excluded. This measures the empty-feed fallback.
Coverage and the edition recovery rate for a populated catalog remain
unmeasured. [CSV and locale endpoint evidence](research.md#catalog-and-locale-audit-2026-12-04)

The denominator is parsed CSV entries. A hit means the app selects an
allowlisted catalog thumbnail URL, before any image request. A single
distinct title can span several editions. For that case the app at the time
took the first candidate, even if only a later candidate had an image.
On-demand publisher-page images are outside the audit.

| Coverage category | Observed result |
| --- | --- |
| Exact filename and audio ID, one distinct title, selected candidate has a cover | **0** in the empty-cache replay. |
| Multiple distinct titles, at least one candidate has a cover | **0** observed and **0** recoverable in the empty replay. Recovery with a populated feed is unknown. |
| Filename spelling or encoding | All **321** CSV names matched their decoded CDN URL basenames exactly. **8** names had corroborated legacy Latin-1 spellings. The metadata join already ignores case, and the pen-inventory path repairs the known legacy replacement-character form. Cross-feed punctuation, Unicode normalization and encoding misses could not be measured. |
| Shared ID or support file | **26** files across **4** shared-ID groups (9 figure files, 12 Wissen & Quizzen files and 5 police/fire base and companion files). Another **1** file uses support ID `14999` and is deliberately excluded by `LibraryStore.books`. These describe CSV file roles and may overlap other coverage categories in a populated audit. |
| Absent from publisher metadata | All **320** non-support entries had no candidate in the empty replay. The response gives no evidence of which titles a populated feed omits or which titles are discontinued. |

With a populated snapshot, record the current hit count first. For entries
with multiple distinct titles, count those with at least one allowlisted
thumbnail to measure the gain from a representative edition. Report
same-title cases where only a later candidate has an image separately.
For remaining entries, distinguish an exact match with no image, an ID present
only under other filenames, and an ID absent altogether. Confirm known
companion roles and claimed discontinuations against publisher evidence.

### Official Manager 5.3 follow-up (2026-12-04)

Inspection of Ravensburger's official tiptoi Manager 5.3 established that the
live production catalog moved from `ttapiv2.ravensburger.com` to
`https://api.tiptoi.ravensburger.com/api/v2/catalog/de_DE`, which serves **340
German products** (all 340 with 70/210/360px covers on `ravensburger.cloud`)
**anonymously without OAuth** and supports `If-Modified-Since` / `304 Not
Modified`.

Because `gameFiles[].id` on `api.tiptoi.ravensburger.com` is a backend file
record ID rather than the pen's embedded GME audio product ID (0/318 matched
by ID, whereas **318/318 distinct filenames matched `tiptoi2.csv`**
case-insensitively), German metadata matching must join on normalized filename
(preserving corroborated legacy Latin-1 spelling repair) while keeping
`tiptoi2.csv` and GME headers authoritative for audio product IDs and
companion-file safety. See
[official Manager 5.3 findings](research.md#official-tiptoi-manager-53-and-regional-catalogs-2026-12-04)
for FR (81), IT (20), and NL (77) regional observations.

### Anonymous catalog cover audit (2026-12-04)

Today's live `tiptoi2.csv` and the anonymous `de_DE` feed were replayed on the
JVM through the app's own `Catalog.parse`, `BookMetadataParser`,
`LibraryStore.book` and `LibraryStore.coverBook`. Raw responses stayed in
ignored `.local/`. The CSV parsed to **321** entries; the feed returned
**340** products, of which **332** had a usable game file. The response sent
`Last-Modified` and answered a conditional repeat with HTTP **304**.

| Coverage category | Entries |
| --- | --- |
| Support file `WissenManage.gme` (`14999`), excluded | 1 |
| One distinct title with an allowlisted thumbnail | **307** (1 of them, `Das_Geheimnis_der_Logik_Pyramide.gme`, spans 2 same-title editions) |
| Disagreeing titles, representative cover shown | **10** (ACTIVE sets, Leselauschabenteuer, figure sets and special editions) |
| Matched but no image | 0 |
| No publisher product for the filename | **3**: `Abenteuer_Supermarkt.gme`, `Weltkarte.gme`, `Puzzle_Entdecker_Bauernhof_RL.gme` |

That is **317 of 320** non-support entries (99.1%) with a catalog cover, up
from 0 in the empty-feed replay. The previous filename-plus-JSON-ID join
would have matched **0** entries. The `_RL` puzzle has only a differently
named non-`_RL` sibling in the feed; it is not fuzzy-matched. Audio ID 248
(`Suchen_und_Entdecken_Die_Jahreszeiten.gme`) resolves to the single article
49230 used by the instrumentation check. These counts are an upstream
observation, not a promised mapping. This JVM audit measured which allowlisted URL the app selects, while the
earlier 2026-11-01 Pixel decoding evidence predates this migration. On
2026-12-04, an isolated headless Android 35 emulator verified live anonymous
catalog refresh, cover downloading & decoding (`-e metadataProductId 248`),
cached-only offline reload (`-e metadataCachedOnly true`), and live Browse /
Book details / File details UI rendering (screenshots kept privately in
ignored `.local/`; see [acceptance](../acceptance.md#anonymous-de-catalog--live-cover-verification--2026-12-04)).

### M2 and M3 design

- **M2 prototype.** Use original fixtures for one cover, a representative
  cover with a visible **Multiple editions** label and edition selector,
  a generic or local-photo fallback, and an unavailable catalog language.
  Let users explore the catalog-language selector independently of the UI
  language, including English and Italian UI with no matching download feed.
- **M3 edition selector (Slice 4).** `buildTitleDetailModel` orders editions
  by article number and defaults to the representative edition. A user choice
  from `EditionSwitcherSheet` takes precedence for the cover, description,
  age, ISBN and page count; an edition without artwork shows fallback art
  rather than another edition's cover. When titles disagree, the
  filename-derived title stays and no description appears until the user picks
  an edition.
- **M3 cover selection.** Keep the filename join for publisher metadata and
  the CSV/GME audio ID for file identity, and preserve all exact matching
  articles. The current representative cover already takes the first
  image-bearing edition by article number. M3 adds an edition selector whose
  choice takes precedence, and per-locale catalogs. Keep the fallback
  title and multiple-editions label when titles disagree. Tie ISBN, page count
  and descriptions to the edition selected in Details. Preserve generic
  artwork or an optional app-private local photo if there is no usable cover.
  Limit filename repair to corroborated legacy spellings or an unambiguous
  same-ID normalized match backed by publisher evidence.
- **M3 locale rollout.** Keep the public CSV as the German download baseline.
  Cache metadata per requested locale and retain the last good snapshot on
  empty or failed refresh. Enable FR/IT downloads once a populated publisher
  source provides verifiable file identity, URL, size and version or a
  validated replacement for those fields. Check the download host and path,
  existing size and GME integrity gates, and locale-specific product-page
  allowlists before rollout. Make the scope of each available feed visible
  and preserve installed and cached content when the user switches
  languages. English UI can ship independently of an English audio catalog.
- **M3 Slice 6 plumbing (2026-12-05).** This slice keyed endpoints, caches
  and refresh by `CatalogLanguage`. At the time, only `de_DE` was live and
  the product-page allowlist was German-only. JVM tests covered endpoint
  routing, allowlists and the absence of catalog requests for a FR/IT-only
  selection. The UI ships in EN/DE/FR/IT/NL/RU independently of these feeds.
