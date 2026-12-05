# Research baseline

Initial investigation: 2026-11-01. Findings below distinguish source claims,
sanitized local observations, and questions for the next phase. Private device
inventories and raw captures are not committed.

## Established starting points

### USB and downloads

The fourth-generation pen's Wi-Fi functionality is in the optional charging
station. The pen exposes USB mass storage for direct content management.
Ravensburger documents downloading standard book files manually and copying
them onto the pen. A public standard-book URL was checked without credentials
and returned HTTP 200 with the expected content length.

The station catalog is available at:

```text
https://cdn.ravensburger.de/db/tiptoi2.csv
```

The catalog mixes item records with firmware/header/special records. Do not
interpret every numeric first column as an ordinary book ID. Repeated product
IDs also occur. A parser needs to preserve grouped files and distinguish their
roles. Catalog availability and schema are upstream behavior, not a supported
API stability promise.

The richer catalog endpoint is:

```text
https://ttapiv2.ravensburger.com/api/v2/catalog/de_DE
```

An unauthenticated request returned HTTP 403 during the investigation. The
geeks-r-us manager documents application OAuth for this endpoint. That is
different from a personal account or book-ownership entitlement. The public
CSV/direct-file route is sufficient to investigate an account-free first spike.

### Catalog and locale audit (2026-12-04)

The public station CSV returned HTTP 200. Running Android's `Catalog.rows`
and `Catalog.parse` on the 38,932-byte response counted **326 logical rows**
and **321 supported GME entries**. Five version, header, firmware or blank
records were excluded. The supported entries had **299 distinct audio IDs**
and **321 distinct filename-plus-ID pairs**. Four IDs covered **26 files** in
groups of 2, 3, 9 and 12. Another entry was the `14999` support file.
[Public station CSV](https://cdn.ravensburger.de/db/tiptoi2.csv)

The CSV uses Latin-1 and has five fields per supported row (audio ID, version,
download URL, filename and size in bytes). There is no language column.
The filenames are predominantly German and none had an explicit DE, FR, IT,
NL or EN language suffix or locale marker. Filenames alone leave the actual
audio language undetermined, including for language-learning products.
Eight filenames have non-ASCII characters and all 321 exactly match the
decoded basenames of their CDN URLs.

The pinned MIT desktop manager uses
`https://ttapiv2.ravensburger.com/api/v2/catalog/<locale>`, defaults to
`de_DE`, documents `en_GB` as a CLI example and accepts a caller-supplied
locale. Its other catalog mode scrapes the German publisher audio HTML index
and linked product pages. The reference and reviewed publisher material
provided no locale-specific CSV URLs to test. The public station CSV
was the only CSV URL probed.
[Pinned desktop manager](https://github.com/geeks-r-us/tiptoi-manager/tree/8c4abc1090f844934986198e821f6a6c4d7d353e)

The desktop reference documents application OAuth. Posting
`grant_type=client_credentials` with HTTP Basic application credentials to
`https://oauth.ravensburger.com/oauth/token` returned HTTP 200 and an access
token. Catalog checks sent it as a bearer token with redirects disabled.
The checks covered DE, FR and IT, the documented EN example and NL for
comparison. The anonymous and authenticated response bodies were identical
for each locale.

| Locale | Anonymous HTTP | Application OAuth HTTP | Observed response |
| --- | --- | --- | --- |
| `de_DE` | 200 | 200 | 0 products, 0 audios, 0 marketing tiles |
| `fr_FR` | 200 | 200 | 0 products, 0 audios, 0 marketing tiles |
| `it_IT` | 200 | 200 | 0 products, 0 audios, 0 marketing tiles |
| `nl_NL` | 200 | 200 | 0 products, 0 audios, 0 marketing tiles |
| `en_GB` | 404 | 404 | Unknown locale |

The four HTTP 200 bodies were identical and contained `modifiedAt`,
`products`, `audios` and `marketingTiles`. The upstream `modifiedAt` claimed
2026-12-30, later than the check date. Populated regional catalogs remain
unverified.

The pinned API client reads product article `id`, `name`, images and
`gameFiles[]` with audio `id`, `fileName` and direct download `url`. It
can fall back to a URL basename for a missing filename. The empty live FR/IT
responses exposed no file records to verify whether either feed supplies
those fields or uses `cdn.ravensburger.de/db/applications/`. Separately,
Ravensburger's indexed French manual lists audio links on
`cdn.ravensburger.de` and `ravensburger.cloud`. Its Italian support
documents website or Manager downloads. Direct requests from the research
host to the French and Italian support pages received HTTP 403, so these
pages provide leads for a follow-up download-source check.
[French audio listings](https://www.ravensburger.fr/fr-FR/fichiers-audios-des-livres) ·
[Italian support](https://www.ravensburger.it/it-IT/common_/service_/faqs)

The parser replay and M2/M3 design are recorded in the
[cover audit](book-metadata.md#m1-slice-4-coverage-audit-2026-12-04).

### Official tiptoi Manager 5.3 and regional catalogs (2026-12-04)

Follow-up inspection of Ravensburger's official tiptoi Manager 5.3 installers
and live Windows 11 VM runs explained why `ttapiv2.ravensburger.com` returned
empty payloads and established how regional catalogs work today:

- **Production host change:** Official Manager 5.3 uses
  `https://api.tiptoi.ravensburger.com/api/v2` instead of
  `ttapiv2.ravensburger.com`. On 2026-12-04, an **anonymous** `GET` to
  `https://api.tiptoi.ravensburger.com/api/v2/catalog/de_DE` returned **HTTP 200
  with 340 products** (158 book-category entries, 186 separate audiobook/song
  entries, 332 products with at least one GME, and 345 GME references across
  **318 distinct filenames**), with three image variants (dimensions 70, 210,
  360) for all 340 products on `ravensburger.cloud/images/produktseiten/`. It
  also returned `Last-Modified` and `Cache-Control: public, max-age=3600`, and
  honored `If-Modified-Since` with **HTTP 304**.
- **Platforms & account requirement:** Ravensburger distributes tiptoi Manager
  5.3 for Windows 10 (21H1+/x64, Authenticode-signed) and macOS Big Sur 11+
  (universal Intel/Apple Silicon). Standard book browsing and GME downloads are
  **account-free** (verified in fresh Windows runs for FR and IT with no user
  login and no pen attached). Accounts are documented only for legacy paid
  2nd-generation audiobooks/songs.
- **Regional catalog coverage & OAuth:** The official 5.3 client fetches
  application OAuth tokens from `https://sso.ravensburger.de/token`
  (`grant_type=client_credentials`, separate client ID from the legacy
  `oauth.ravensburger.com` flow) and requests `/api/v2/catalog/{locale}` and
  `/api/v2/config/{locale}/{WIN|MAC}` on `api.tiptoi.ravensburger.com`.

| Locale | Legacy `ttapiv2` anonymous | Current `api.tiptoi` anonymous | Official 5.3 client evidence |
| --- | --- | --- | --- |
| `de_DE` | 200, empty | **200** | **340 products**, all 340 with 3 cover variants (1,020 image URLs total). |
| `fr_FR` | 200, empty | 401 (200 on CF cache HIT) | **81 products** indexed; all 81 article IDs had public `/360/` JPEGs; standard GME downloaded account-free. |
| `it_IT` | 200, empty | 401 | **20 products** indexed (legacy assortment); all 20 article IDs had public `/360/` JPEGs; standard GME downloaded account-free. |
| `nl_NL` | 200, empty | 401 | **77 products** indexed; all 77 article IDs had public `/360/` JPEGs. |
| `en_GB` | 404 | 401 | Mapped in binary; first-run picker offers DE, FR, IT, NL, RU (Ravensburger states there is no English-only assortment). |

- **Cloudflare edge-cache behavior (2026-12-05 follow-up):** Inspecting response
  headers on `api.tiptoi.ravensburger.com/api/v2/catalog/{de_DE,fr_FR}` showed
  `cache-control: public, max-age=3600` and `cf-cache-status: HIT` (both returned
  HTTP 200 anonymously when warm, including all 81 `fr_FR` products, while cold
  `it_IT` and `nl_NL` returned HTTP 401). Neither `cdn.ravensburger.de/db/tiptoi2.csv`
  nor `files.tiptoi.ravensburger.cloud/tiptoi2.csv` contains French/Italian `.gme`
  entries, so regional downloads without a CSV would also need `HEAD` + range `GET`
  header inspection (or post-download GME header validation) rather than relying on
  JSON `gameFiles[].id`. Because cold regional PoPs return 401 anonymously, upcoming
  regional catalogs are shown as disabled "Coming soon" entries until a reliable
  source/flow is implemented.

- **Critical migration pitfall (`gameFiles[].id` ≠ GME audio ID):** On
  `api.tiptoi.ravensburger.com`, `gameFiles[].id` is a backend catalog record
  ID rather than the pen's embedded GME audio product ID (for example, article
  `49230` reports JSON file ID `459`, whereas both CDN `.gme` headers and
  `tiptoi2.csv` identify audio ID `248`; four independent header probes
  confirmed the mismatch). Across all 318 distinct DE filenames in the new JSON,
  **318/318 matched `tiptoi2.csv` by case-insensitive filename** (316 by
  filename + version), while **0 matched** on filename + JSON file ID. Pen
  Library must join `api.tiptoi.ravensburger.com` metadata by filename while
  keeping `tiptoi2.csv` and verified GME headers authoritative for playable
  audio product IDs.
- **Audio CDN mirrors:** Sampled DE, FR, and IT `.gme` files were publicly
  available (`HEAD 200`, valid GME headers via range `GET 206`) on both
  `files.tiptoi.ravensburger.cloud/applications/` and
  `cdn.ravensburger.de/db/applications/`. Direct HTML scraping of
  `ravensburger.fr` / `ravensburger.it` hit Cloudflare HTTP 403 challenges.
- **Desktop Manager UX notes for M2:** Cover grid, category tabs, age filter,
  and search make browsing straightforward, while a startup pen-connect modal
  unnecessarily interrupts offline browsing, long titles truncate, and PC cache
  vs. pen removal boundaries are easy to confuse.
- **Optional private metadata index:** A lightweight static index job (e.g.,
  generating versioned JSON pointing only to direct allowlisted Ravensburger
  CDN URLs, never mirroring `.gme` audio or cover bytes) is feasible for DE
  using conditional GET; FR/IT/NL unattended refreshes would require a
  publisher-supported feed or integration permission.

### GME headers and product groups

The reverse-engineered format documents a little-endian product ID at offset
`0x14` and the magic value `0x238b` at offset `0x08`. A local pen's headers were
read successfully without modifying them. Its ordinary content included groups
where **multiple distinct GME files intentionally shared one product ID**,
notably figures and Wissen & Quizzen. `WissenManage.gme` used special ID 14999.

A seasons file matched its catalog size and additive checksum. This checks one
file for obvious corruption; it is not playback acceptance, proof of the latest
version, or proof that a similarly named book uses that file.

Inventory should retain both file identity and product identity. Do not remove
all but one file with a repeated ID, and do not assume every GME is a standalone
book. Companion-file relationships need explicit handling.

### Pen identity

The community documents `.tiptoi.log` as a small binary metadata file containing
the pen serial, firmware version, language and processor identifier. A 64-byte
file with that name was observed. The current parser recognized the connected
pen's serial field; repeated scanning and local profile reload passed. Synthetic
checks cover firmware/language changes. A comparison of both physical pens and
recognition across a real firmware update remain unverified. Do not log or publish raw
serials, rewrite that file, or copy it to another pen.

### Missing-book requests

Ravensburger documents tapping a missing book's start symbol, waiting for the
missing-audio announcement to finish, and docking the pen.
[Station workflow](https://service.ravensburger.de/tiptoi%C2%AE/Produkte_FAQs/tiptoi%C2%AE_Ladestation)

An earlier inspection found an empty `system/download.log`. On 2026-12-04,
after a reported tap on a mini-book from the 2022 *Mein großer Adventskalender*,
Android's External Storage DocumentsProvider returned two bytes from that file
over ADB. `d1 00` decodes as little-endian audio ID `209`, which matches both the
public catalog and the publisher file's GME header. The catalog filename for
that edition was absent from the pen. The inspection was read-only.
[Publisher audio downloads](https://service.ravensburger.de/tiptoi%C2%AE/tiptoi%C2%AE_Audiodateien/Audiodateien_tiptoi%C2%AE_Adventskalender/Mein_gro%C3%9Fer_Adventskalender_49232)

On 2026-12-05, a controlled remove → unplug → tap → reconnect → install →
playback test on a physical Pixel 9 (Android 17) and fourth-generation pen
confirmed end-to-end behavior for two books (*Wir entdecken die Musik*, audio ID
`274`, and *Unsere Jahreszeiten*, audio ID `77`). Each missing-book tap updated
`system/download.log` to the newly tapped book (replacing the prior entry on
reconnect), the app recognized completion via pen inventory without ever
modifying `system/download.log`, and both 1-tap and hands-free auto-install
produced verified `.gme` files that played normally after unplugging. Tapping
multiple different missing titles back-to-back before connecting and full
power-off persistence remain unverified; do not assume a multi-item queue or
modify `system/download.log`.

The app's display scan now reads this file strictly read-only through
`PenVolume.readSystemFile`. That read uses only child queries and an `"r"`
open, and accepts at most 512 bytes. `PendingTapRequests.parseDownloadLog`
decodes little-endian 16-bit IDs in order without duplicates, ignoring `0`,
`0xFFFF` and `14999`. Odd-length or oversized payloads yield nothing.
`resolveTapRequests` only reports a title as ready when exactly one non-support
catalog entry has that ID. Shared IDs and multiple versions stay ambiguous.
A uniquely matched request disappears from the list once its filename and
audio ID are both present on the pen, including recognized legacy spellings.
JVM tests cover parsing and matching. The Android virtual-provider suite covers
the read-only SAF path, size limit and unavailable `system/` folder.
Physical-pen confirmation of the scan path is still pending.

### Playback history and cleanup

Ravensburger's privacy statement says the pen does not store which codes are
read. No documented last-played field was found. Some observed file timestamps
were old content/default dates; they do not establish when a child used a book.
App inventory scans can also make filesystem access timestamps misleading.

Use app-known install/request/sync times and explicit pins for cleanup. Any
claim of true least-recently-played eviction needs separate evidence.

### Hardware friction

Power and data connectivity are separate observations. The pen charged on a
connection where the computer saw no USB device. A different cable alone did
not establish enumeration; using a hub port known to carry data exposed the
pen's volume. This narrowed the fault to the connection path but did not isolate
an exact bad component. Do not label every detection failure as a cable fault.

## Android spike evidence

The native Kotlin spike subsequently received persistent document-tree access
through Android's picker and read the pen's actual GME inventory and free space.
The same application code refreshed the public CSV, downloaded a selected
standalone title and installed it with final-file read-back verification.
Direct libaums access was unnecessary for this observed phone/pen combination.
It remains a fallback, not an adopted dependency or a compatibility claim.

See the [acceptance record](../acceptance.md) and [opt-in physical runner](device-smoke.md)
for evidence and limits. Playback, a complete tap-driven UI test, another pen,
and interruption/reconnect recovery still need separate checks.

## Remaining questions

1. Which other Android phones/providers expose a usable document tree, and
   which need direct USB host access through libaums?
2. Can both physical pens be identified reliably without a writable marker?
3. Which filenames, versions and companion dependencies distinguish content
   sharing one ID?
4. Does a missing-book tap change `download.log`, another file, or internal
   state? Does the request survive power-off or multiple taps?
5. What happens on cable removal, insufficient space and interrupted overwrite?
6. Which Android/cable/pen combinations can the project actually claim to have
   validated?

## Primary references

- [Fourth-generation pen](https://service.ravensburger.de/tiptoi%C2%AE/Produkte_FAQs/tiptoi%C2%AE_Stift_der_4.Generation)
- [Station workflow and indicators](https://service.ravensburger.de/tiptoi%C2%AE/Produkte_FAQs/tiptoi%C2%AE_Ladestation)
- [Manual content transfer](https://service.ravensburger.de/tiptoi%C2%AE/tiptoi_Manager/Haendischer_Download_einer_tiptoi_Audiodatei)
- [Android/mobile manual transfer](https://service.ravensburger.de/tiptoi%C2%AE/Produkte_FAQs/Download_von_tiptoi_Audiodateien_mit_Smartphone_oder_Tablet)
- [Account and legacy paid content](https://service.ravensburger.de/tiptoi%C2%AE/tiptoi_Manager/Registrierung_tiptoi%C2%AE_Stift)
- [Usage-data statement, section 7.7.3](https://www.ravensburger.ie/en-IE/ravensburger/common/start/privacy-policy)
- [GME format](https://github.com/entropia/tip-toi-reveng/blob/master/GME-Format.md)
- [Pen metadata](https://github.com/entropia/tip-toi-reveng/wiki/PEN-Firmware#tiptoilog)
- [OID concepts](https://tttool.readthedocs.io/de/latest/konzepte.html)
- [Android USB host APIs](https://developer.android.com/develop/connectivity/usb/host)

Pinned source checkouts are listed in [references](references.md).
