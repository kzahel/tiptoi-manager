"""SQLite persistence. Each transaction owns its connection."""

from contextlib import closing, contextmanager
from pathlib import Path
import sqlite3

EVENT_LIMIT = 2_000
CSV_NAME = "tiptoi2.csv"
SCHEMA = """
CREATE TABLE IF NOT EXISTS locales (
    locale TEXT PRIMARY KEY,
    raw_json BLOB,
    normalized_sha256 TEXT,
    compiled_json BLOB,
    compiled_sha256 TEXT,
    etag TEXT,
    product_count INTEGER NOT NULL DEFAULT 0,
    file_count INTEGER NOT NULL DEFAULT 0,
    last_success_at REAL,
    last_attempt_at REAL,
    last_changed_at REAL,
    next_poll_at REAL,
    consecutive_misses INTEGER NOT NULL DEFAULT 0,
    burst_day_utc TEXT,
    last_error TEXT,
    last_http_status INTEGER,
    source_kind TEXT
);
CREATE TABLE IF NOT EXISTS gme_probes (
    url TEXT PRIMARY KEY,
    filename TEXT NOT NULL,
    audio_id INTEGER,
    size_bytes INTEGER,
    etag TEXT,
    last_modified TEXT,
    catalog_version TEXT,
    catalog_modified_at TEXT,
    probed_at REAL NOT NULL,
    last_checked_at REAL NOT NULL,
    status TEXT NOT NULL,
    error TEXT
);
CREATE TABLE IF NOT EXISTS csv_sources (
    name TEXT PRIMARY KEY,
    raw_csv BLOB,
    etag TEXT,
    last_modified TEXT,
    sha256 TEXT,
    fetched_at REAL,
    last_attempt_at REAL,
    last_error TEXT
);
CREATE TABLE IF NOT EXISTS poll_events (
    id INTEGER PRIMARY KEY,
    ts REAL NOT NULL,
    locale TEXT,
    event TEXT NOT NULL,
    http_status INTEGER,
    cf_cache_status TEXT,
    detail TEXT
);
"""


class Database:
    def __init__(self, path):
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with closing(sqlite3.connect(self.path, timeout=30)) as connection:
            connection.execute("PRAGMA journal_mode=WAL")
            connection.executescript(SCHEMA)

    @contextmanager
    def connect(self, *, write=False):
        connection = sqlite3.connect(self.path, timeout=30)
        connection.row_factory = sqlite3.Row
        try:
            connection.execute("PRAGMA synchronous=NORMAL")
            connection.execute("BEGIN IMMEDIATE" if write else "BEGIN")
            with connection:
                yield connection
        finally:
            connection.close()


def rows_by(connection, query, key, parameters=()):
    return {row[key]: dict(row) for row in connection.execute(query, parameters)}


def upsert(connection, table, **values):
    """Update only supplied columns. Table and column names come from this package."""
    columns = ", ".join(values)
    placeholders = ", ".join("?" for _ in values)
    key, *fields = values
    updates = ", ".join(f"{field} = excluded.{field}" for field in fields)
    connection.execute(
        f"INSERT INTO {table} ({columns}) VALUES ({placeholders}) ON CONFLICT ({key}) DO UPDATE SET {updates}",
        tuple(values.values()),
    )


def record_event(connection, ts, locale, event, http_status=None, cf_cache_status=None, detail=None):
    connection.execute(
        "INSERT INTO poll_events (ts, locale, event, http_status, cf_cache_status, detail) VALUES (?, ?, ?, ?, ?, ?)",
        (ts, locale, event, http_status, cf_cache_status, detail),
    )
    connection.execute(
        "DELETE FROM poll_events WHERE id <= (SELECT id FROM poll_events ORDER BY id DESC LIMIT 1 OFFSET ?)",
        (EVENT_LIMIT,),
    )
