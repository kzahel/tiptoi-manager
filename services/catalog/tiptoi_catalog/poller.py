"""Fetch publisher feeds, enrich changed files, and commit complete snapshots."""

import csv
from dataclasses import dataclass
from datetime import datetime, timezone
from hashlib import sha256
from http.client import HTTPException
import json
import logging
import random
import sqlite3
from threading import Event
from time import time
from urllib.error import HTTPError

from .allowlist import CATALOG_BASE, CSV_URL, LOCALES
from .compiler import (
    CATALOG_LIMIT, CSV_LIMIT, compile_body, content_sha256, file_sources, iso_utc, json_bytes,
    normalized_sha256, parse_catalog, parse_csv, probe_sources, read_limited,
)
from .db import CSV_NAME, record_event, rows_by, upsert
from .prober import (
    GmeProber, ProbeResult, TIMEOUT, direct_opener, header_value, request, validators,
)

DAY = 86_400
WEEK = 7 * DAY
MAINTENANCE_INTERVAL = 3_600
HEAD_BATCH = 10
LOG = logging.getLogger(__name__)
PARSE_ERRORS = (ValueError, RecursionError, csv.Error)


def next_poll_at(now, last_success, misses, jitter=random.randint):
    if last_success is not None and now - last_success < DAY:
        return last_success + DAY + jitter(0, 300)
    if misses < 24:
        delay = 300
    elif misses < 32:
        delay = 900
    elif misses < 40:
        delay = 1_800
    else:
        delay = 3_600
    return now + delay + jitter(-30, 30)


def begin_attempt(row, now):
    misses = row.get("consecutive_misses", 0)
    burst_day = row.get("burst_day_utc")
    success = row.get("last_success_at")
    utc = datetime.fromtimestamp(now, timezone.utc)
    today = utc.date().isoformat()
    if (success is None or now - success >= DAY) and misses >= 24 and 7 <= utc.hour < 19 and burst_day != today:
        return 0, today
    return misses, burst_day


@dataclass(frozen=True)
class Response:
    status: int | None
    raw: bytes | None = None
    etag: str | None = None
    last_modified: str | None = None
    cf_cache_status: str | None = None
    error: str | None = None


class SourceState:
    """A consistent view of the source rows and their exact-URL probes."""

    def __init__(self, connection):
        self.locales = rows_by(connection, "SELECT * FROM locales", "locale")
        self.csv_row = rows_by(connection, "SELECT * FROM csv_sources", "name").get(CSV_NAME, {})
        self.probes = rows_by(connection, "SELECT * FROM gme_probes", "url")
        self.catalogs = {locale: json.loads(row["raw_json"].decode("utf-8-sig"))
                         for locale, row in self.locales.items() if row["raw_json"] is not None}
        self.csv_entries = parse_csv(self.csv_row["raw_csv"]) if self.csv_row.get("raw_csv") is not None else []

    def files(self, locale):
        return file_sources(locale, self.catalogs.get(locale), self.csv_entries)


class Poller:
    def __init__(self, db, *, opener=None, clock=time, jitter=random.randint, stop=None, on_update=None):
        self.db = db
        self.opener = opener if opener is not None else direct_opener()
        self.prober = GmeProber(self.opener)
        self.clock = clock
        self.jitter = jitter
        self.stop = stop if stop is not None else Event()
        self.on_update = on_update

    def _state(self):
        with self.db.connect() as connection:
            return SourceState(connection)

    def _notify(self):
        if self.on_update is not None:
            self.on_update()

    def _fetch(self, url, limit, headers):
        # The only callers construct exact allowlisted URLs from constants and LOCALES.
        try:
            with self.opener.open(request(url, headers=headers), timeout=TIMEOUT) as incoming:
                cf = header_value(incoming.headers, "CF-Cache-Status")
                try:
                    raw = read_limited(incoming, limit) if incoming.status == 200 else None
                except (HTTPException, OSError, ValueError):
                    return Response(incoming.status, cf_cache_status=cf, error="cannot read publisher response")
                return Response(incoming.status, raw, header_value(incoming.headers, "ETag"),
                                header_value(incoming.headers, "Last-Modified"), cf)
        except HTTPError as exc:
            with exc:
                return Response(exc.code, cf_cache_status=header_value(exc.headers, "CF-Cache-Status"))
        except (HTTPException, OSError, ValueError):
            return Response(None, error="publisher request failed")

    def _enrich(self, state, locales):
        # A URL shared by locales has a single probe. Use the newest known metadata for it.
        requested = {source.url for locale in locales for source in state.files(locale)}
        sources = probe_sources(source for locale in LOCALES for source in state.files(locale)
                                if source.url in requested)
        now = self.clock()
        pending = {}
        for url, source in sources.items():
            old = state.probes.get(url)
            if old is None or (old["catalog_version"] or "", old["catalog_modified_at"] or "") != source.revision:
                pending[url] = source
            elif old["status"] != "ok" and now - old["last_checked_at"] >= DAY:
                pending[url] = source
        return {url: (pending[url], outcome)
                for url, outcome in self.prober.probe_many(pending, self.stop).items()}

    @staticmethod
    def _save_probe(connection, url, now, outcome, *, source=None, previous=None):
        if source is not None:
            metadata = {"filename": source.filename, "catalog_version": source.version,
                        "catalog_modified_at": source.modified_at}
        else:
            metadata = {key: previous[key] for key in ("filename", "catalog_version", "catalog_modified_at")}
        status = outcome.status
        if (status == "unavailable" and previous and previous["status"] == "invalid"
                and (previous["catalog_version"], previous["catalog_modified_at"])
                == (metadata["catalog_version"], metadata["catalog_modified_at"])):
            status = "invalid"
        upsert(connection, "gme_probes", url=url, **metadata, audio_id=outcome.audio_id,
               size_bytes=outcome.size_bytes, etag=outcome.etag, last_modified=outcome.last_modified,
               probed_at=now, last_checked_at=now, status=status, error=outcome.error)
        key = status, outcome.audio_id, outcome.size_bytes
        return previous is None or key != (previous["status"], previous["audio_id"], previous["size_bytes"])

    def _save_enrichment(self, connection, state, outcomes, now):
        current = rows_by(connection, "SELECT * FROM gme_probes", "url")
        changed_urls = set()
        for url, (source, result) in outcomes.items():
            previous = state.probes.get(url)
            if current.get(url) == previous and self._save_probe(
                connection, url, now, result, source=source, previous=previous
            ):
                changed_urls.add(url)
        return changed_urls

    def _publish(self, connection, now, *, refresh=(), recompile=(), changed_urls=()):
        state = SourceState(connection)
        for locale in LOCALES:
            row = state.locales.get(locale, {})
            candidates = state.files(locale)
            needs_compile = (locale in recompile or (not row.get("compiled_json") and bool(candidates))
                             or any(source.url in changed_urls for source in candidates))
            if not needs_compile and locale not in refresh:
                continue
            success = [row.get("last_success_at")]
            if locale == "de_DE":
                success.append(state.csv_row.get("fetched_at"))
            source_updated = max(timestamp for timestamp in success if timestamp is not None)
            digest = row.get("compiled_sha256")
            if needs_compile or digest is None:
                body = compile_body(locale, state.catalogs.get(locale), candidates, state.probes)
                digest = content_sha256(body)
            else:
                body = json.loads(row["compiled_json"])
            changed_at = row["last_changed_at"] if digest == row.get("compiled_sha256") else now
            body.update(updatedAt=iso_utc(changed_at), sourceUpdatedAt=iso_utc(source_updated))
            upsert(connection, "locales", locale=locale, compiled_json=json_bytes(body), compiled_sha256=digest,
                   etag=f'"{digest}"', product_count=len(body["products"]), file_count=len(body["files"]),
                   last_changed_at=changed_at)

    def _accept_catalog(self, locale, raw, document, digest, started, response, *, probe, source_kind):
        state = self._state()
        state.catalogs[locale] = document
        outcomes = self._enrich(state, (locale,)) if probe else {}
        if self.stop.is_set():
            return False
        now = self.clock()
        with self.db.connect(write=True) as connection:
            row = connection.execute("SELECT * FROM locales WHERE locale = ?", (locale,)).fetchone()
            if row and row["last_attempt_at"] is not None and row["last_attempt_at"] > started:
                return False
            burst_day = row["burst_day_utc"] if row else None
            if source_kind == "upstream":
                _, burst_day = begin_attempt(dict(row) if row else {}, started)
            changed = row is None or row["normalized_sha256"] != digest
            urls = self._save_enrichment(connection, state, outcomes, now)
            upsert(connection, "locales", locale=locale, raw_json=raw, normalized_sha256=digest,
                   last_success_at=now, last_attempt_at=started, next_poll_at=next_poll_at(now, now, 0, self.jitter),
                   consecutive_misses=0, burst_day_utc=burst_day, last_error=None,
                   last_http_status=response.status, source_kind=source_kind)
            self._publish(connection, now, refresh=(locale,), recompile=(locale,) if changed else (),
                          changed_urls=urls)
            record_event(connection, now, locale, "imported" if source_kind == "import" else
                         ("updated" if changed else "unchanged"), response.status, response.cf_cache_status)
        self._notify()
        return True

    def import_catalog(self, locale, raw, *, probe=True):
        if locale not in LOCALES:
            raise ValueError("unknown locale")
        document = parse_catalog(raw)
        return self._accept_catalog(locale, raw, document, normalized_sha256(document), self.clock(),
                                    Response(None), probe=probe, source_kind="import")

    def poll_locale(self, locale):
        if locale not in LOCALES:
            raise ValueError("unknown locale")
        started = self.clock()
        response = self._fetch(CATALOG_BASE + locale, CATALOG_LIMIT, {"Accept": "application/json"})
        if response.status == 200 and response.raw is not None:
            try:
                document = parse_catalog(response.raw)
                digest = normalized_sha256(document)
            except PARSE_ERRORS:
                error = "invalid publisher catalog"
            else:
                return self._accept_catalog(locale, response.raw, document, digest, started, response,
                                            probe=True, source_kind="upstream")
        else:
            error = response.error or f"HTTP {response.status}"
        now = self.clock()
        with self.db.connect(write=True) as connection:
            row = connection.execute("SELECT * FROM locales WHERE locale = ?", (locale,)).fetchone()
            if row and row["last_attempt_at"] is not None and row["last_attempt_at"] > started:
                return False
            row = dict(row) if row else {}
            misses, burst_day = begin_attempt(row, started)
            misses += 1
            upsert(connection, "locales", locale=locale, last_attempt_at=started,
                   next_poll_at=next_poll_at(now, row.get("last_success_at"), misses, self.jitter),
                   consecutive_misses=misses, burst_day_utc=burst_day, last_error=error,
                   last_http_status=response.status)
            record_event(connection, now, locale, "miss", response.status, response.cf_cache_status, error)
        self._notify()
        return False

    def import_csv(self, raw, *, probe=True):
        return self._accept_csv(raw, parse_csv(raw), self.clock(), Response(None), probe=probe)

    def fetch_csv(self, *, probe=True):
        state = self._state()
        row = state.csv_row
        started = self.clock()
        headers = validators(row.get("etag"), row.get("last_modified")) if row.get("raw_csv") else {}
        response = self._fetch(CSV_URL, CSV_LIMIT, {"Accept": "text/csv", **headers})
        if response.status == 200 and response.raw is not None:
            try:
                entries = parse_csv(response.raw)
            except PARSE_ERRORS:
                error = "invalid publisher CSV"
            else:
                return self._accept_csv(response.raw, entries, started, response, probe=probe)
        elif response.status == 304 and headers:
            return self._accept_csv(row["raw_csv"], state.csv_entries, started, response, probe=probe)
        else:
            error = response.error or f"HTTP {response.status}"
        now = self.clock()
        with self.db.connect(write=True) as connection:
            previous = connection.execute("SELECT last_attempt_at FROM csv_sources WHERE name = ?", (CSV_NAME,)).fetchone()
            if previous and previous["last_attempt_at"] > started:
                return False
            upsert(connection, "csv_sources", name=CSV_NAME, last_attempt_at=started, last_error=error)
            record_event(connection, now, None, "csv_miss", response.status, response.cf_cache_status, error)
        self._notify()
        return False

    def _accept_csv(self, raw, entries, started, response, *, probe):
        state = self._state()
        state.csv_entries = entries
        outcomes = self._enrich(state, ("de_DE",)) if probe else {}
        if self.stop.is_set():
            return False
        now = self.clock()
        digest = sha256(raw).hexdigest()
        with self.db.connect(write=True) as connection:
            row = connection.execute("SELECT * FROM csv_sources WHERE name = ?", (CSV_NAME,)).fetchone()
            if row and row["last_attempt_at"] > started:
                return False
            if response.status == 304 and (row is None or digest != row["sha256"]):
                return False
            etag, last_modified = response.etag, response.last_modified
            if response.status == 304:
                etag = etag or row["etag"]
                last_modified = last_modified or row["last_modified"]
            changed = row is None or row["sha256"] != digest
            urls = self._save_enrichment(connection, state, outcomes, now)
            upsert(connection, "csv_sources", name=CSV_NAME, raw_csv=raw, etag=etag,
                   last_modified=last_modified, sha256=digest, fetched_at=now, last_attempt_at=started, last_error=None)
            self._publish(connection, now, refresh=("de_DE",), recompile=("de_DE",) if changed else (),
                          changed_urls=urls)
            record_event(connection, now, None, "csv_updated" if changed else "csv_unchanged",
                         response.status, response.cf_cache_status)
        self._notify()
        return True

    def check_stale_probes(self):
        state = self._state()
        cutoff = self.clock() - WEEK
        active = {source.url for locale in LOCALES for source in state.files(locale)}
        stale = [row for url, row in state.probes.items()
                 if url in active and row["status"] == "ok" and row["last_checked_at"] <= cutoff]
        stale.sort(key=lambda row: (row["last_checked_at"], row["url"]))
        previous = {row["url"]: row for row in stale[:HEAD_BATCH]}
        outcomes = self.prober.recheck_many(previous, self.stop)
        if not outcomes or self.stop.is_set():
            return
        now = self.clock()
        changed_urls = set()
        with self.db.connect(write=True) as connection:
            current = rows_by(connection, "SELECT * FROM gme_probes", "url")
            for url, result in outcomes.items():
                old = previous[url]
                if current.get(url) != old:
                    continue
                if isinstance(result, ProbeResult):
                    if self._save_probe(connection, url, now, result, previous=old):
                        changed_urls.add(url)
                else:
                    upsert(connection, "gme_probes", url=url, filename=old["filename"], probed_at=old["probed_at"],
                           last_checked_at=now, status=old["status"], error=result.error,
                           etag=result.etag or old["etag"], last_modified=result.last_modified or old["last_modified"])
            if changed_urls:
                self._publish(connection, now, changed_urls=changed_urls)
            record_event(connection, now, None, "probe_check", detail=f"checked {len(outcomes)} URLs")
        if changed_urls:
            self._notify()

    def _due(self):
        with self.db.connect() as connection:
            locales = rows_by(connection, "SELECT locale, next_poll_at FROM locales", "locale")
            csv_row = connection.execute("SELECT last_attempt_at FROM csv_sources WHERE name = ?", (CSV_NAME,)).fetchone()
        locale_due = {locale: locales.get(locale, {}).get("next_poll_at") or 0 for locale in LOCALES}
        csv_due = csv_row["last_attempt_at"] + DAY if csv_row else 0
        return locale_due, csv_due

    def poll_once(self, locales=LOCALES, *, force=False):
        due, csv_due = self._due()
        results = {}
        for locale in dict.fromkeys(locales):
            if self.stop.is_set():
                break
            if force or due[locale] <= self.clock():
                results[locale] = self.poll_locale(locale)
        if not self.stop.is_set() and csv_due <= self.clock():
            results[CSV_NAME] = self.fetch_csv()
        if not self.stop.is_set():
            self.check_stale_probes()
        return results

    def run(self):
        while not self.stop.is_set():
            try:
                self.poll_once()
                due, csv_due = self._due()
                delay = max(1, min(MAINTENANCE_INTERVAL, min(*due.values(), csv_due) - self.clock()))
            except sqlite3.Error:
                LOG.exception("Catalog polling database operation failed")
                delay = 30
            self.stop.wait(delay)
