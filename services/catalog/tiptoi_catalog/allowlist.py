"""Validate publisher URLs before using or publishing them."""

import re
from urllib.parse import unquote, urlsplit

LOCALES = ("de_DE", "fr_FR", "nl_NL", "it_IT", "ru_RU")
CATALOG_BASE = "https://api.tiptoi.ravensburger.com/api/v2/catalog/"
CSV_URL = "https://cdn.ravensburger.de/db/tiptoi2.csv"
CDN_HOST = "cdn.ravensburger.de"
GME_HOSTS = frozenset((CDN_HOST, "files.tiptoi.ravensburger.cloud"))
IMAGE_HOSTS = frozenset((CDN_HOST, "ravensburger.cloud"))
SHOP_HOSTS = frozenset("www.ravensburger." + country for country in ("de", "fr", "it", "nl"))
CONTROL = re.compile(r"[\x00-\x1f\x7f-\x9f]")
BAD_ESCAPE = re.compile(r"%(?![0-9a-f]{2})|%2f|%5c", re.IGNORECASE)
URI_PATH = re.compile(r"[A-Za-z0-9._~%!$&'()*+,;=:@/-]*")
URI_QUERY = re.compile(r"[A-Za-z0-9._~%!$&'()*+,;=:@/?-]*")
NESTED_ESCAPE = re.compile(r"%[0-9a-f]{2}", re.IGNORECASE)


def safe_filename(name: str) -> bool:
    if not isinstance(name, str) or not name.lower().endswith(".gme") or name.startswith("."):
        return False
    if any(token in name for token in ("/", "\\", "..")) or CONTROL.search(name):
        return False
    try:
        return len(name.encode("utf-16-le")) <= 400
    except UnicodeEncodeError:
        return False


def _publisher_url(url, hosts, *, query=False):
    # urlsplit silently discards some whitespace and controls.
    if not isinstance(url, str) or not url.startswith("https://"):
        return None
    if any(char.isspace() for char in url) or CONTROL.search(url) or any(char in url for char in "\\#"):
        return None
    if not query and "?" in url:
        return None
    try:
        parts = urlsplit(url)
        if parts.hostname not in hosts or parts.netloc not in (parts.hostname, parts.hostname + ":443"):
            return None
        if (not URI_PATH.fullmatch(parts.path) or not URI_QUERY.fullmatch(parts.query)
                or BAD_ESCAPE.search(parts.path)):
            return None
        path = unquote(parts.path, errors="strict")
    except (ValueError, UnicodeError):
        return None
    if CONTROL.search(path) or NESTED_ESCAPE.search(path) or any(
        segment in (".", "..") for segment in path.split("/")
    ):
        return None
    return parts, path


def allowed_catalog_url(url: str) -> bool:
    parsed = _publisher_url(url, {"api.tiptoi.ravensburger.com"})
    return bool(parsed and parsed[0].path in {"/api/v2/catalog/" + locale for locale in LOCALES})


def allowed_csv_url(url: str) -> bool:
    parsed = _publisher_url(url, {CDN_HOST})
    return bool(parsed and parsed[0].path == "/db/tiptoi2.csv")


def allowed_gme_url(url: str) -> bool:
    parsed = _publisher_url(url, GME_HOSTS)
    return bool(parsed and parsed[0].path.lower().endswith(".gme") and safe_filename(parsed[1].rsplit("/", 1)[-1]))


def allowed_image_url(url: str) -> bool:
    parsed = _publisher_url(url, IMAGE_HOSTS, query=True)
    return bool(parsed and parsed[0].path.startswith("/images/") and parsed[1].rstrip("/") != "/images")


def allowed_shop_url(url: str) -> bool:
    parsed = _publisher_url(url, SHOP_HOSTS, query=True)
    return bool(parsed and parsed[1].strip("/"))


def gme_basename(url: str) -> str | None:
    """Isolate the raw segment before decoding, as the mobile parsers do."""
    try:
        raw = urlsplit(url).path.rsplit("/", 1)[-1]
        if not BAD_ESCAPE.search(raw):
            return unquote(raw, errors="strict")
    except (ValueError, UnicodeError):
        pass
    return None
