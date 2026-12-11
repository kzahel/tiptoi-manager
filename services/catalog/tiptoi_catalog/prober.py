"""Read the GME identity and size from the same publisher URL."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from http.client import HTTPException
import re
import struct
from urllib.error import HTTPError
from urllib.request import HTTPRedirectHandler, ProxyHandler, Request, build_opener

from .allowlist import allowed_gme_url

USER_AGENT = "PenLibrary-Catalog/1.0 (+https://github.com/kzahel/tiptoi-manager)"
TIMEOUT = 20
HEADER_SIZE = 24
CONTENT_RANGE = re.compile(r"bytes 0-23/([0-9]{1,19})", re.IGNORECASE)
MAX_SQLITE_INT = (1 << 63) - 1
GONE_ERRORS = frozenset(("HTTP 404", "HTTP 410"))


def is_gone(error):
    return error in GONE_ERRORS


def http_failure(result_type, status):
    error = f"HTTP {status}"
    return result_type("unavailable" if is_gone(error) else "transient", error=error)


class NoRedirects(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def direct_opener():
    return build_opener(ProxyHandler({}), NoRedirects())


def header_value(headers, name):
    value = headers.get(name) if headers is not None else None
    if value and len(value) <= 512 and all(" " <= char <= "~" for char in value):
        return value.strip() or None
    return None


def validators(etag, last_modified):
    return {name: value for name, value in (
        ("If-None-Match", etag), ("If-Modified-Since", last_modified),
    ) if value}


def request(url, *, method="GET", headers=None):
    return Request(url, method=method, headers={
        "User-Agent": USER_AGENT, "Accept-Encoding": "identity", **(headers or {}),
    })


def size_value(value):
    if value and re.fullmatch(r"[0-9]{1,19}", value):
        size = int(value)
        if HEADER_SIZE <= size <= MAX_SQLITE_INT:
            return size
    return None


@dataclass(frozen=True)
class ProbeResult:
    status: str
    audio_id: int | None = None
    size_bytes: int | None = None
    etag: str | None = None
    last_modified: str | None = None
    error: str | None = None


@dataclass(frozen=True)
class HeadResult:
    status: str
    size_bytes: int | None = None
    etag: str | None = None
    last_modified: str | None = None
    error: str | None = None

    def changed(self, previous):
        return self.status == "ok" and any(
            current is not None and known is not None and current != known
            for current, known in (
                (self.size_bytes, previous["size_bytes"]),
                (self.etag, previous["etag"]),
                (self.last_modified, previous["last_modified"]),
            )
        )


class GmeProber:
    def __init__(self, opener=None, *, max_workers=8):
        if not 1 <= max_workers <= 8:
            raise ValueError("max_workers must be between 1 and 8")
        self.opener = opener if opener is not None else direct_opener()
        self.max_workers = max_workers

    def probe(self, url):
        if not allowed_gme_url(url):
            return ProbeResult("invalid", error="disallowed GME URL")
        req = request(url, headers={"Range": "bytes=0-23"})
        try:
            with self.opener.open(req, timeout=TIMEOUT) as response:
                if response.status not in (200, 206):
                    return http_failure(ProbeResult, response.status)
                headers = response.headers
                if response.status == 206:
                    match = CONTENT_RANGE.fullmatch(headers.get("Content-Range", "").strip())
                    size = size_value(match[1]) if match else None
                else:
                    size = size_value(headers.get("Content-Length", "").strip())
                if size is None:
                    return ProbeResult("invalid", error="missing or invalid GME size")
                if headers.get("Content-Encoding", "identity").lower() != "identity":
                    return ProbeResult("invalid", error="unexpected GME content encoding")
                prefix = response.read(HEADER_SIZE)
                if len(prefix) < HEADER_SIZE:
                    return ProbeResult("invalid", error="truncated GME header")
                if struct.unpack_from("<I", prefix, 8)[0] != 0x238B:
                    return ProbeResult("invalid", error="invalid GME magic")
                audio_id = struct.unpack_from("<I", prefix, 20)[0]
                if not 0 < audio_id <= 0x7fffffff:
                    return ProbeResult("invalid", error="invalid GME audio ID")
                return ProbeResult("ok", audio_id, size, header_value(headers, "ETag"),
                                   header_value(headers, "Last-Modified"))
        except HTTPError as exc:
            exc.close()
            return http_failure(ProbeResult, exc.code)
        except (HTTPException, OSError, ValueError):
            return ProbeResult("transient", error="GME request failed")

    def head_check(self, url, etag=None, last_modified=None):
        if not allowed_gme_url(url):
            return HeadResult("invalid", error="disallowed GME URL")
        headers = validators(etag, last_modified)
        try:
            with self.opener.open(request(url, method="HEAD", headers=headers), timeout=TIMEOUT) as response:
                if response.status == 304 and headers:
                    return HeadResult("unchanged")
                if response.status != 200:
                    return http_failure(HeadResult, response.status)
                return HeadResult("ok", size_value(response.headers.get("Content-Length", "").strip()),
                                  header_value(response.headers, "ETag"),
                                  header_value(response.headers, "Last-Modified"))
        except HTTPError as exc:
            exc.close()
            if exc.code == 304 and headers:
                return HeadResult("unchanged")
            return http_failure(HeadResult, exc.code)
        except (HTTPException, OSError, ValueError):
            return HeadResult("transient", error="GME HEAD request failed")

    def probe_many(self, urls, stop=None):
        return self._map(self.probe, urls, stop)

    def recheck_many(self, probes, stop=None):
        def recheck(url):
            row = probes[url]
            head = self.head_check(url, row["etag"], row["last_modified"])
            if head.changed(row):
                return self.probe(url)
            if head.status == "unavailable":
                return ProbeResult(head.status, error=head.error)
            return head

        return self._map(recheck, probes, stop)

    def _map(self, operation, urls, stop):
        urls = list(dict.fromkeys(urls))
        if not urls:
            return {}
        def run(url):
            if stop is None or not stop.is_set():
                return operation(url)
            return None

        with ThreadPoolExecutor(max_workers=self.max_workers) as pool:
            return {url: result for url, result in zip(urls, pool.map(run, urls), strict=True)
                    if result is not None}
