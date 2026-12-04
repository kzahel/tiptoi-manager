# Catalog is German-only and cover coverage has gaps

The app uses the German-oriented station CSV and the `de_DE` metadata
endpoint. The UI supports EN/DE/FR. When titles disagree across matched
editions, the library shows a generic icon. It also uses that icon for
unmatched titles and offers no local cover photo option.

On 2026-12-04, the CSV returned **326 rows, 321 supported GME entries and
299 audio IDs**. Four IDs covered **26 files** and there was **1** separate
`14999` support file. No explicit locale suffixes were found. DE, FR, IT
and NL returned HTTP 200 with **0 products** each, and `en_GB` returned
HTTP 404. The empty-cache replay selected **0/321** covers (**0/320**
excluding support), with **0** recoveries from choosing a representative
edition. All **321** CSV filenames matched their decoded CDN basenames,
including **8** with corroborated legacy Latin-1 spellings. Cover
coverage, edition recovery, filename mismatches against metadata and
discontinued titles still need a populated snapshot.
[Cover evidence](../docs/topics/book-metadata.md#m1-slice-4-coverage-audit-2026-12-04) ·
[Locale evidence](../docs/topics/research.md#catalog-and-locale-audit-2026-12-04)

In M3, add Italian UI independently of audio feeds. Keep a separate catalog
language setting, last-good metadata per locale and the German CSV default.
Gate FR/IT downloads on verified publisher feeds with file identity and
download validation. Use an exact-match edition for representative artwork
while keeping edition choice and article-specific details visible. Offer
generic and local-photo fallbacks. Rerun the cover audit on populated data
before expanding filename normalization.
[M3 plan](../docs/milestones/m3-compose-ui-covers-and-i18n.md)

Found 2026-12-04 while reviewing Play country installs (DE/CH/AT/FR) and library cover coverage.
