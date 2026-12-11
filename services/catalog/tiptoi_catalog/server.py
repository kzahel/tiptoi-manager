"""Serve immutable catalog bytes without opening SQLite on request threads."""

from dataclasses import dataclass
from email.utils import formatdate
import gzip
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import re
from threading import Lock
from time import time
from types import MappingProxyType
from typing import Mapping
from urllib.parse import urlsplit

from .allowlist import LOCALES
from .compiler import build_manifest, content_sha256, iso_utc, json_bytes, weak_etag
from .db import CSV_NAME, rows_by

MANIFEST_PATH = "/v1/manifest.json"
CACHE_CONTROL = "public, max-age=3600"
HEARTBEAT_TIMEOUT = 600
ETAG_TOKEN = re.compile(r'(?:^|,)[ \t]*(\*|(?:W/)?"[^"]*")[ \t]*(?=,|$)')
HEALTH_COLUMNS = """
    locale, file_count, product_count, last_success_at,
    last_attempt_at, last_changed_at, next_poll_at, consecutive_misses, last_error IS NOT NULL AS has_error,
    last_http_status, source_kind
"""


def _utc(timestamp):
    return iso_utc(timestamp) if timestamp is not None else None


def _age(now, timestamp):
    return max(0, int(now - timestamp)) if timestamp is not None else None


def health_summary(locales, csv_row, now, poller=None):
    summary = {}
    for locale in LOCALES:
        row = locales.get(locale, {})
        success = row.get("last_success_at")
        summary[locale] = {
            "populated": row.get("file_count", 0) > 0,
            "fileCount": row.get("file_count", 0),
            "productCount": row.get("product_count", 0),
            "lastSuccessAt": _utc(success),
            "ageSeconds": _age(now, success),
            "lastAttemptAt": _utc(row.get("last_attempt_at")),
            "lastChangedAt": _utc(row.get("last_changed_at")),
            "nextPollAt": _utc(row.get("next_poll_at")),
            "consecutiveMisses": row.get("consecutive_misses", 0),
            "lastHttpStatus": row.get("last_http_status"),
            "lastAttemptFailed": bool(row.get("has_error")),
            "sourceKind": row.get("source_kind"),
        }
    fetched = csv_row.get("fetched_at")
    poller_alive = False
    last_loop_at = None
    if poller is not None:
        worker, thread = poller
        poller_alive = thread.is_alive()
        last_loop_at = worker.last_loop_at
    poller_ok = poller is None or (
        poller_alive and last_loop_at is not None and now - last_loop_at <= HEARTBEAT_TIMEOUT
    )
    return {
        "ok": poller_ok and any(row["populated"] for row in summary.values()),
        "pollerEnabled": poller is not None,
        "pollerAlive": poller_alive,
        "lastLoopAt": _utc(last_loop_at),
        "locales": summary,
        "csv": {
            "fetchedAt": _utc(fetched), "ageSeconds": _age(now, fetched),
            "lastAttemptAt": _utc(csv_row.get("last_attempt_at")), "lastAttemptFailed": bool(csv_row.get("has_error")),
        },
    }


@dataclass(frozen=True)
class Asset:
    raw: bytes
    gzipped: bytes
    etag: str
    last_modified: str

    @classmethod
    def build(cls, raw, etag, last_modified, previous=None):
        stamp = formatdate(last_modified, usegmt=True)
        if previous is not None and (previous.raw, previous.etag, previous.last_modified) == (raw, etag, stamp):
            return previous
        return cls(raw, gzip.compress(raw, compresslevel=6, mtime=0), etag, stamp)


@dataclass(frozen=True)
class Snapshot:
    assets: Mapping
    locales: Mapping
    csv: Mapping


class CatalogMemoryCache:
    def __init__(self, db, *, clock=time):
        self.db = db
        self.clock = clock
        self.poller = None
        self._reload_lock = Lock()
        self.snapshot = Snapshot(MappingProxyType({}), MappingProxyType({}), MappingProxyType({}))
        self.reload()

    def reload(self):
        with self._reload_lock:
            with self.db.connect() as connection:
                populated = rows_by(connection, """
                    SELECT locale, compiled_json, compiled_sha256, last_changed_at, file_count, product_count
                    FROM locales WHERE compiled_json IS NOT NULL AND file_count > 0
                """, "locale")
                locales = rows_by(connection, f"SELECT {HEALTH_COLUMNS} FROM locales", "locale")
                csv_row = rows_by(connection, """
                    SELECT name, fetched_at, last_attempt_at, last_error IS NOT NULL AS has_error FROM csv_sources
                """, "name").get(CSV_NAME, {})

            previous = self.snapshot.assets
            manifest = build_manifest(populated)
            manifest_time = max((row["last_changed_at"] for row in populated.values()), default=0)
            assets = {MANIFEST_PATH: Asset.build(
                json_bytes(manifest), weak_etag(content_sha256(manifest)), manifest_time, previous.get(MANIFEST_PATH)
            )}
            for locale in LOCALES:
                row = populated.get(locale)
                if row:
                    path = f"/v1/catalog/{locale}.json"
                    assets[path] = Asset.build(row["compiled_json"], weak_etag(row["compiled_sha256"]),
                                               row["last_changed_at"], previous.get(path))
            self.snapshot = Snapshot(MappingProxyType(assets), MappingProxyType({
                locale: MappingProxyType(row) for locale, row in locales.items()
            }), MappingProxyType(csv_row))

    def health(self):
        snapshot = self.snapshot
        return health_summary(snapshot.locales, snapshot.csv, self.clock(), self.poller)


def etag_matches(headers, etag):
    if not headers:
        return False
    return any(token.removeprefix("W/") in ("*", etag.removeprefix("W/"))
               for token in ETAG_TOKEN.findall(", ".join(headers)))


def accepts_gzip(headers):
    encodings = {}
    for item in ", ".join(headers or ()).lower().split(","):
        encoding, *parameters = item.split(";")
        quality = 1.0
        for parameter in parameters:
            key, _, value = parameter.partition("=")
            if key.strip() == "q":
                try:
                    quality = float(value)
                except ValueError:
                    quality = 0.0
        encodings[encoding.strip()] = quality
    return 0 < encodings.get("gzip", encodings.get("*", 0)) <= 1


class CatalogHandler(BaseHTTPRequestHandler):
    timeout = 30

    def __getattr__(self, name):
        if name.startswith("do_"):
            return self.method_not_allowed
        raise AttributeError(name)

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        try:
            path = urlsplit(self.path).path
        except ValueError:
            path = None
        if path == "/healthz":
            self.send_json(200, self.server.cache.health())
            return
        asset = self.server.cache.snapshot.assets.get(path)
        if asset is None:
            self.send_json(404, {"error": "not found"})
            return

        matched = etag_matches(self.headers.get_all("If-None-Match"), asset.etag)
        self.send_response(304 if matched else 200)
        self.send_header("ETag", asset.etag)
        self.send_header("Last-Modified", asset.last_modified)
        self.send_header("Vary", "Accept-Encoding")
        self.send_header("Cache-Control", CACHE_CONTROL)
        self.send_header("X-Content-Type-Options", "nosniff")
        if matched:
            self.end_headers()
            return
        compressed = accepts_gzip(self.headers.get_all("Accept-Encoding"))
        body = asset.gzipped if compressed else asset.raw
        if compressed:
            self.send_header("Content-Encoding", "gzip")
        self.send_body(body)

    def method_not_allowed(self):
        self.send_json(405, {"error": "method not allowed"}, allow="GET, HEAD")

    def send_response(self, code, message=None):
        super().send_response(code, message)
        if code >= 400:
            self.send_header("Cache-Control", "no-store")

    def send_json(self, status, content, *, allow=None):
        self.send_response(status)
        if status < 400:
            self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        if allow:
            self.send_header("Allow", allow)
        self.send_body(json_bytes(content))

    def send_body(self, body):
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            try:
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                pass

    def log_request(self, code="-", size="-"):
        # Avoid logging arbitrary request paths from clients.
        pass


class CatalogHTTPServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, cache, host="127.0.0.1", port=4895):
        self.cache = cache
        super().__init__((host, port), CatalogHandler)
