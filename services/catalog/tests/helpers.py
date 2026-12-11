from collections import deque
from email.message import Message
from datetime import datetime
import io
from pathlib import Path
import struct
from tempfile import TemporaryDirectory
from threading import Lock
import unittest
from urllib.error import HTTPError

from tiptoi_catalog.compiler import json_bytes
from tiptoi_catalog.db import Database

FILES = "https://files.tiptoi.ravensburger.cloud/applications/"
CDN = "https://cdn.ravensburger.de/db/applications/"
BOOK = FILES + "Book.gme"
EXTRA = CDN + "Extra.gme"


class Response(io.BytesIO):
    def __init__(self, status=200, body=b"", headers=None):
        super().__init__(body)
        self.status = status
        self.headers = Message()
        for name, value in (headers or {}).items():
            self.headers[name] = value


class Opener:
    def __init__(self):
        self.requests = []
        self.routes = {}
        self.lock = Lock()

    def queue(self, url, *responses, method="GET"):
        with self.lock:
            self.routes.setdefault((method, url), deque()).extend(responses)

    def open(self, request, timeout):
        with self.lock:
            endpoint = request.get_method(), request.full_url
            self.requests.append(request)
            if not self.routes.get(endpoint):
                raise AssertionError(f"unexpected request {endpoint}")
            response = self.routes[endpoint].popleft()
        if isinstance(response, Exception):
            raise response
        return response


class Clock:
    def __init__(self, stamp="2026-12-11T10:00:00+00:00"):
        self.now = datetime.fromisoformat(stamp).timestamp()

    def __call__(self):
        return self.now

    def advance(self, seconds):
        self.now += seconds


def no_jitter(low, high):
    return 0


def header(audio_id=248, magic=0x238B):
    return struct.pack("<6I", 0, 0, magic, 0, 0, audio_id)


def gme_response(audio_id=248, size=15_521_394, etag='"gme"', last_modified=None):
    headers = {"Content-Range": f"bytes 0-23/{size}", "ETag": etag}
    if last_modified:
        headers["Last-Modified"] = last_modified
    return Response(206, header(audio_id), headers)


def http_error(url, status, headers=None):
    return HTTPError(url, status, "test", Response(headers=headers).headers, io.BytesIO())


def game(filename="Book.gme", url=BOOK, version="20220512", **fields):
    return {"id": "459", "fileName": filename, "url": url, "version": version, **fields}


def product(article="49230", name="Book", games=None, **fields):
    return {"id": article, "name": name, "gameFiles": [game()] if games is None else games, **fields}


def catalog(*products, **fields):
    return json_bytes({"products": list(products) or [product()], **fields})


def csv_row(filename="Extra", audio_id=193, size=120, url=EXTRA):
    return f"{audio_id},20220512,{url},{filename},{size}\r\n".encode("latin-1")


class DatabaseCase(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory(dir=Path(__file__).resolve().parents[1])
        self.addCleanup(directory.cleanup)
        self.path = Path(directory.name)
        self.db = Database(self.path / "catalog.sqlite3")

    def row(self, query, *args):
        with self.db.connect() as connection:
            row = connection.execute(query, args).fetchone()
        return dict(row) if row else None

    def locale(self, locale="de_DE"):
        return self.row("SELECT * FROM locales WHERE locale = ?", locale)

    def probe(self, url=BOOK):
        return self.row("SELECT * FROM gme_probes WHERE url = ?", url)
