# Publisher metadata and covers

The download CSV remains authoritative for selectable audio URLs, filenames,
sizes and versions. A separate, optional publisher catalog enriches those
entries with proper titles, series, descriptions, ages and cover URLs. The
app connects directly to Ravensburger; it has no project-hosted metadata API.

## Matching and editions

A publisher product is identified by an article number. Its `gameFiles` refer
to audio IDs and filenames. Join on **both** filename and audio ID. An audio
ID alone is not a unique book or file key. Multiple publisher editions may
share audio and the app retains each matching product. When candidate titles
disagree, the current app shows the filename-derived title and a generic icon.
Shared support content is excluded from book metadata matching.

The info button lists publisher article numbers separately from audio IDs and
versions. ISBNs and page counts are fetched on demand from the matching
publisher product page. The structured Product `mpn` must match the article,
and the ISBN checksum must validate. ISBNs are never derived from audio IDs,
article numbers or filename guesses. Some products have no ISBN or unavailable
pages; their audio remains usable. A multi-edition match is labeled explicitly.

## Network and local caches

- Publisher catalog: `https://ttapiv2.ravensburger.com/api/v2/catalog/de_DE`.
- Application authorization: `https://oauth.ravensburger.com/oauth/token`.
- Product pages: `https://www.ravensburger.de/de-DE/pdp/ARTICLE`.
- Images: HTTPS `/images/` URLs on `cdn.ravensburger.de` or `ravensburger.cloud`.

Catalog refresh downloads the audio CSV and attempts metadata enrichment.
Failure preserves cached metadata and the basic audio catalog. On startup,
metadata loads from local disk without a catalog request. Opening a book may
fetch its missing or older-than-seven-days publisher-page details. A failed
request retains cached data and is not repeatedly retried during rendering.

Covers are fetched when their views are drawn, not for every offscreen row.
Image downloads have a byte limit, checked dimensions and sampled bitmap
loading. Stale view callbacks cannot put another book's artwork into a reused
view. Memory cache is bounded to 12 MiB; the app-owned disk cover cache to
64 MiB. Cache eviction affects covers only, never pen files or audio downloads.
Already cached images, catalog information and ISBNs remain usable offline.
Unvisited artwork may still need a connection. Refresh clears failed-image
attempts so a temporary network failure can be retried.

No household inventory, pen identity or playback data is sent in these requests.
OAuth tokens stay in memory. Authorization headers never follow redirects.
Descriptions are parsed as plain text; downloaded HTML is not executed.

## Build configuration

The catalog uses an application-client registration, not a personal account.
Released previews are configured in CI. App users do not register or sign in.
Client values are read from `TIPTOI_CATALOG_CLIENT_FILE`, or the ignored
`android/local.properties` entry `catalogClientFile`. That file has properties
`client.id` and `client.secret`; keep it outside Git. Publicly distributed
application-client values are not confidential once included in an APK.
They do not authorize book purchases, private accounts or pen inventories.

Trusted main builds receive `CATALOG_CLIENT_ID` and `CATALOG_CLIENT_SECRET`
through GitHub secrets. PRs receive neither. A developer build without that
configuration still supports the CSV catalog, cached data and USB operations.
The application-client flow was researched in the pinned MIT-licensed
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
distinct title can span several editions. For that case the current app
takes the first candidate, even if only a later candidate has an image.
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

### M2 and M3 design

- **M2 prototype.** Use original fixtures for one cover, a representative
  cover with a visible **Multiple editions** label and edition selector,
  a generic or local-photo fallback, and an unavailable catalog language.
  Let users explore the catalog-language selector independently of the UI
  language, including English and Italian UI with no matching download feed.
- **M3 cover selection.** Keep filename plus audio ID as the identity and
  preserve all exact matching articles. For artwork, prefer the selected
  edition's cover, then an image-bearing exact match in the requested
  catalog locale with a stable article-number tie-break. Keep the fallback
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
