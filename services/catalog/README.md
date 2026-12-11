# Local tiptoi catalog service

This optional service compiles the anonymous Ravensburger feeds into versioned
metadata JSON. It runs with the Python 3.11+ standard library, stores snapshots
in SQLite, and points clients directly to publisher downloads and covers.

From the repository root:

```sh
export PYTHONPATH="$PWD/services/catalog"
db="$PWD/.local/catalog-service/catalog.sqlite3"

python3 -m tiptoi_catalog import --db "$db" de_DE /path/to/de_DE.json
python3 -m tiptoi_catalog import-csv --db "$db" /path/to/tiptoi2.csv
python3 -m tiptoi_catalog poll-once --db "$db" --locales de_DE fr_FR --force
python3 -m tiptoi_catalog status --db "$db" --json
python3 -m tiptoi_catalog serve --db "$db"
```

Both imports are optional. Omit the CSV path to fetch it directly. Use
`--no-probe` on either import to use cached probes and eligible German CSV
entries. A catalog download without a usable probe is omitted. A German CSV
extra can supply its own CDN URL, audio ID and size if probing is disabled or
the URL is temporarily unavailable. A probe that shows an invalid GME
suppresses that fallback. Run imports before starting the service, or restart
it after external imports to load them immediately.

The server binds to `127.0.0.1:4895` by default and accepts `--host` and
`--port`. `--no-poller` serves the database snapshot offline. SIGINT and
SIGTERM stop scheduling work and let in-flight publisher requests finish. SQLite uses WAL,
so use SQLite's backup mechanism or stop the service before copying its data.

- `/v1/manifest.json` lists populated locales and their catalog paths.
- `/v1/catalog/<locale>.json` contains playable downloads and publisher
  metadata. A support download has `support: true` and is absent from product
  references.
- `/healthz` reports locale counts, freshness, misses, deadlines and CSV
  status. Its `ok` field reports that the service can serve its memory snapshot.

Catalog and manifest requests support GET, HEAD, gzip and conditional
`If-None-Match`. Catalog ETags identify the content revision and deliberately
ignore timestamps. An unchanged refresh can advance `sourceUpdatedAt` on an
unconditional response while a conditional client still receives 304. For
German, that timestamp reflects the most recent successful catalog or CSV
refresh. Use `/healthz` to check freshness independently of the content
revision.

The poller targets 24-hour freshness, backs off during anonymous feed misses,
and gives each stale locale one daytime burst per UTC day. It refreshes the CSV
daily and checks up to ten stale active GME probes per cycle, with an hourly
maintenance wake-up when locale polls are farther apart. Invalid catalog
payloads and HTTP failures preserve the last good source. `poll-once --force`
bypasses the selected locales' deadlines. CSV refresh and probe maintenance
keep their schedules. The command exits with status 1 if any attempted source
refresh fails.

Run the offline tests with:

```sh
PYTHONPATH=services/catalog python3 -m unittest discover -s services/catalog/tests -v
```
