# tiptoi catalog service

This service compiles public Ravensburger feeds into versioned metadata JSON.
It uses the Python 3.11+ standard library and SQLite, and points clients
directly to publisher downloads and covers. Under [D21](../../docs/decisions.md),
the service runs at `tiptoi.graehlarts.com` and serves v1 JSON to Android
and iOS. See the [v1 contract](../../docs/topics/book-metadata.md#read-only-catalog-service-d21).
Physical-device verification remains open and is tracked in the
[acceptance ledger](../../docs/acceptance.md) and the
[catalog coverage gap](../../gaps/catalog-german-only-and-cover-coverage.md).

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
the URL is temporarily unavailable. Invalid GME responses and HTTP 404/410
suppress that fallback. Run imports before starting the service, or restart
it after external imports to load them immediately.

The server binds to `127.0.0.1:4895` by default and accepts `--host` and
`--port`. By default it polls `de_DE fr_FR nl_NL it_IT ru_RU`. Pass
`--locales` followed by the desired locales to narrow publisher catalog polling.
CSV and GME probe maintenance keep their schedules. `--no-poller` serves the
database snapshot offline. SIGINT and SIGTERM let in-flight publisher requests
finish. A second Ctrl-C exits immediately. SQLite uses WAL, so use SQLite's
backup mechanism or stop the service before copying its data.

When packaging the service from macOS, set `COPYFILE_DISABLE=1` on the
archiving command to keep AppleDouble `._*` files out of server deployments.

- `/v1/manifest.json` lists populated locales and their catalog paths.
- `/v1/catalog/<locale>.json` contains playable downloads and publisher
  metadata. A support download has `support: true` and is absent from product
  references.
- `/healthz` reports locale counts, freshness, misses, deadlines and CSV
  status. Its `ok` field requires at least one populated locale. With the
  poller enabled, its thread must be alive and have a heartbeat within 10 minutes.

Catalog and manifest requests support GET, HEAD, gzip and conditional
`If-None-Match`. Weak ETags identify the content revision across gzip and
identity and exclude freshness timestamps. An unchanged refresh can advance `sourceUpdatedAt` on an
unconditional response while a conditional client still receives 304. For
German, that timestamp reflects the most recent successful catalog or CSV
refresh. Use `/healthz` to check freshness independently of the content
revision.

The poller targets 24-hour freshness, backs off during anonymous feed misses,
and gives each stale locale one daytime burst per UTC day. It refreshes the CSV
daily and retries failures after two hours. The poller checks up to ten
weekly-stale active GME probes per cycle and wakes hourly for maintenance
between locale polls. Invalid publisher feeds and excessive shrinkage preserve
the last-good catalog. Transient probe failures preserve good probe records,
and HTTP 404/410 removes the affected URL. `poll-once --force`
bypasses the selected locales' deadlines. CSV refresh and probe maintenance
keep their schedules. The command exits with status 1 if any attempted source
refresh fails.

Run the offline tests with:

```sh
PYTHONPATH=services/catalog python3 -m unittest discover -s services/catalog/tests -v
```
