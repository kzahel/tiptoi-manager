# Catalog is German-only and cover coverage has gaps

The app uses the German-oriented station CSV and the `de_DE` metadata
endpoint. The UI supports EN/DE/FR. When titles disagree across matched
editions, the library shows a generic icon. It also uses that icon for
unmatched titles and offers no local cover photo option.

On 2026-12-04, follow-up inspection of official tiptoi Manager 5.3 found that
live publisher metadata moved from `ttapiv2.ravensburger.com` (which now
returns empty arrays) to
`https://api.tiptoi.ravensburger.com/api/v2/catalog/{locale}`. Anonymous `GET`
for `de_DE` returns **340 products** (all 340 with 3 cover variants, supporting
`If-Modified-Since` / `304`), and **318/318 distinct filenames match
`tiptoi2.csv`** case-insensitively—however, JSON `gameFiles[].id` is a backend
catalog ID rather than the pen's GME audio ID (0/318 match on ID). Regional
`fr_FR` (81 products), `it_IT` (20 products), and `nl_NL` (77 products) return
HTTP 401 anonymously (official Manager uses `sso.ravensburger.de/token` app
OAuth), though sampled FR/IT `.gme` files and `/360/` JPEGs are publicly
reachable on Ravensburger CDNs.
[Cover evidence](../docs/topics/book-metadata.md#official-manager-53-follow-up-2026-12-04) ·
[Manager 5.3 evidence](../docs/topics/research.md#official-tiptoi-manager-53-and-regional-catalogs-2026-12-04)

Next steps: immediately migrate German metadata to anonymous
`api.tiptoi.ravensburger.com/api/v2/catalog/de_DE` with filename matching and
representative multi-edition cover selection so covers work across all builds.
In M3, add Italian UI independently of audio feeds, keep a separate catalog
language setting, offer generic and local-photo fallbacks, and gate FR/IT
catalog downloads on a verified publisher source or integration path.
[M3 plan](../docs/milestones/m3-compose-ui-covers-and-i18n.md)

Found 2026-12-04 while reviewing Play country installs (DE/CH/AT/FR) and library cover coverage.
