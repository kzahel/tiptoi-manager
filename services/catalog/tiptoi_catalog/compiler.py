"""Parse publisher sources and build deterministic v1 catalogs."""

import csv
from dataclasses import dataclass
from datetime import datetime, timezone
from hashlib import sha256
from html.parser import HTMLParser
import io
import json
import re

from .allowlist import (
    CDN_HOST, LOCALES, allowed_gme_url, allowed_image_url, allowed_shop_url,
    gme_basename, safe_filename,
)
from .prober import is_gone

CATALOG_LIMIT = 20 * 1024 * 1024
CSV_LIMIT = 4 * 1024 * 1024
SUPPORT_ID = 14_999
SUPPORT_FILENAME = "wissenmanage.gme"
ARTICLE = re.compile(r"[0-9]{1,8}")
INTEGER = re.compile(r"[+-]?[0-9]{1,10}")
PARSE_ERRORS = (ValueError, RecursionError, csv.Error, AssertionError)
BLOCK_TAGS = frozenset("""
    address article aside blockquote br caption center dd details dialog div dl dt fieldset
    figcaption figure footer form h1 h2 h3 h4 h5 h6 header hgroup hr li main nav ol p pre
    section summary table tbody td tfoot th thead tr ul
""".split())


def json_bytes(value):
    return json.dumps(value, ensure_ascii=False, allow_nan=False, sort_keys=True,
                      separators=(",", ":")).encode("utf-8")


def iso_utc(timestamp):
    return datetime.fromtimestamp(timestamp, timezone.utc).isoformat().replace("+00:00", "Z")


def text(item, key):
    value = item.get(key)
    if value is None or isinstance(value, (list, dict)):
        return None
    result = str(value).lower() if isinstance(value, bool) else str(value)
    return result if result.strip() and result != "null" else None


def array(item, key):
    value = item.get(key)
    return value if isinstance(value, list) else ()


def objects(item, key):
    return (entry for entry in array(item, key) if isinstance(entry, dict))


class PlainText(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.parts = []
        self.hidden = None

    def handle_starttag(self, tag, attrs):
        if tag in ("script", "style"):
            self.hidden = tag
        elif tag in BLOCK_TAGS:
            self.parts.append(" ")

    def handle_startendtag(self, tag, attrs):
        self.handle_starttag(tag, attrs)
        self.handle_endtag(tag)

    def handle_endtag(self, tag):
        if tag == self.hidden:
            self.hidden = None
        elif tag in BLOCK_TAGS:
            self.parts.append(" ")

    def handle_data(self, data):
        if self.hidden is None:
            self.parts.append(data)


def plain(value):
    parser = PlainText()
    # HTMLParser treats unknown marked declarations as an assertion. Jsoup ignores them.
    markup = re.sub(r"<!\[(?!(?:CDATA|IGNORE|INCLUDE|TEMP|RCDATA)\b)[^>]*>", "", value or "",
                    flags=re.IGNORECASE)
    parser.feed(markup)
    parser.close()
    return " ".join("".join(parser.parts).replace("\u200b", "").replace("\u00ad", "").split())


def positive_int(value):
    if type(value) is float and 0 < value <= 0x7fffffff:
        value = int(value)
    number = str(value)
    if INTEGER.fullmatch(number):
        value = int(number)
        if 0 < value <= 0x7fffffff:
            return value
    return None


def read_limited(source, limit):
    raw = source.read(limit + 1)
    if len(raw) > limit:
        raise ValueError("publisher response exceeds size limit")
    return raw


def catalog_document(raw):
    if len(raw) > CATALOG_LIMIT:
        raise ValueError("catalog exceeds size limit")
    document = json.loads(raw.decode("utf-8-sig"))
    products = document.get("products") if isinstance(document, dict) else None
    if not isinstance(products, list) or not 1 <= len(products) <= 10_000:
        raise ValueError("expected 1–10,000 products")
    valid = []
    for product in products:
        if (
            not isinstance(product, dict)
            or not ARTICLE.fullmatch(text(product, "id") or "")
            or not isinstance(product.get("name"), str)
            or not plain(text(product, "name"))
            or not any(file_reference(file) is not None for file in objects(product, "gameFiles"))
        ):
            continue
        try:
            json_bytes(product)
        except ValueError:
            # Non-finite numbers and unpaired surrogates cannot enter the compiled JSON.
            continue
        valid.append(product)
    return {**document, "products": valid}


def parse_catalog(raw):
    document = catalog_document(raw)
    for product in document["products"]:
        for file in objects(product, "gameFiles"):
            ref = file_reference(file)
            if ref is not None and allowed_gme_url(ref[1]):
                return document
    raise ValueError("catalog has no products with usable allowlisted GME URLs")


def comparable_catalog(document):
    products = [
        {**product, "gameFiles": sorted(objects(product, "gameFiles"), key=json_bytes),
         "images": sorted(objects(product, "images"), key=_image_dimension)}
        for product in document["products"]
    ]
    return {"products": sorted(products, key=lambda product: (article_key(product["id"]), json_bytes(product)))}


def normalized_sha256(document):
    return sha256(json_bytes(comparable_catalog(document))).hexdigest()


def article_key(article):
    return int(article), str(article)


@dataclass(frozen=True)
class FileSource:
    filename: str
    url: str
    version: str | None
    modified_at: str | None = None
    csv_audio_id: int | None = None
    csv_size: int | None = None

    @property
    def revision(self):
        return self.version or "", self.modified_at or ""


def parse_csv(raw):
    if len(raw) > CSV_LIMIT:
        raise ValueError("CSV exceeds size limit")
    entries = []
    with io.StringIO(raw.decode("latin-1"), newline="") as source:
        for row in csv.reader(source, strict=True):
            if len(row) != 5:
                continue
            audio_id = positive_int(row[0].strip())
            size = positive_int(row[4].strip())
            url = row[2].strip()
            name = row[3]
            if not name.lower().endswith(".gme"):
                name += ".gme"
            if (
                audio_id is not None and size is not None and 28 <= size <= 2_000_000_000
                and allowed_gme_url(url) and url.startswith((f"https://{CDN_HOST}/", f"https://{CDN_HOST}:443/"))
                and safe_filename(name)
            ):
                entries.append(FileSource(name, url, row[1].strip() or None,
                                          csv_audio_id=audio_id, csv_size=size))
    if not entries:
        raise ValueError("CSV has no valid GME rows")
    return sorted(set(entries), key=source_key)


def source_key(source):
    return (source.filename.lower(), source.filename, source.url, source.revision,
            source.csv_audio_id or 0, source.csv_size or 0)


def file_reference(file):
    url = text(file, "url")
    name = text(file, "fileName") or (gme_basename(url) if url else None)
    if not safe_filename(name):
        return None
    return name, url, (text(file, "id") or "")[:64] or None


def file_sources(locale, document, csv_entries):
    candidates = []
    names = set()
    for product in document["products"] if document else ():
        for file in objects(product, "gameFiles"):
            ref = file_reference(file)
            if ref is None:
                continue
            name, url, _ = ref
            names.add(name.lower())
            if allowed_gme_url(url):
                candidates.append(FileSource(name, url, text(file, "version"),
                                             text(file, "modifiedAt") or text(file, "lastModified")))
    if locale == "de_DE":
        candidates.extend(entry for entry in csv_entries if entry.filename.lower() not in names)
    return sorted(set(candidates), key=source_key)


def probe_sources(candidates):
    """Pick one publisher revision per exact URL, even when several locales list it."""
    sources = {}
    for source in candidates:
        previous = sources.get(source.url)
        if previous is None or (source.revision, source_key(source)) > (previous.revision, source_key(previous)):
            sources[source.url] = source
    return sources


def _download(source, probe):
    if probe and probe["status"] == "ok":
        audio_id, size = probe["audio_id"], probe["size_bytes"]
    elif source.csv_audio_id is not None and (probe is None or probe["status"] == "transient" or (
        # Older databases also recorded transient failures as unavailable.
        probe["status"] == "unavailable" and not is_gone(probe.get("error"))
    )):
        audio_id, size = source.csv_audio_id, source.csv_size
    else:
        return None
    return {
        "filename": source.filename, "audioId": audio_id, "version": source.version,
        "url": source.url, "sizeBytes": size, "support": audio_id == SUPPORT_ID,
    }


def _image_dimension(item):
    value = text(item, "dimension") or ""
    if INTEGER.fullmatch(value):
        number = int(value)
        if -0x80000000 <= number <= 0x7fffffff:
            return number
    return 0


def _covers(product):
    images = [(_image_dimension(item), url) for item in objects(product, "images")
              if allowed_image_url(url := text(item, "url"))]
    if not images:
        return None, None
    images.sort(key=lambda image: image[0])
    cover = images[-1][1]
    thumb = next((url for dimension, url in images if dimension >= 210), cover)
    return thumb, cover


def _product(product, locale, downloads, by_name):
    article = text(product, "id")
    title = plain(text(product, "name"))
    if not title:
        return None
    references = {}
    for file in sorted(objects(product, "gameFiles"), key=json_bytes):
        ref = file_reference(file)
        if ref is None:
            continue
        name, url, record_id = ref
        key = name.lower()
        if key == SUPPORT_FILENAME or any(entry["support"] for entry in downloads.get((key, url), ())):
            continue
        playable = downloads.get((key, url), ()) if url else by_name.get(key, ())
        if any(not entry["support"] for entry in playable):
            references.setdefault(key, {"filename": name, "catalogFileId": record_id})
    if not references:
        return None
    categories = [plain(label)[:64] for label in array(product, "categories") if isinstance(label, str)]
    categories = list(dict.fromkeys(label for label in categories if label.strip()))[:16]
    thumb, cover = _covers(product)
    shop_urls = (text(product, key) for key in ("shopUrl", "productUrl", "url"))
    shop = next((url for url in shop_urls if allowed_shop_url(url)), None)
    if shop is None and locale == "de_DE":
        shop = f"https://www.ravensburger.de/de-DE/pdp/{article}"
    return {
        "article": article, "title": title, "series": plain(text(product, "series")) or None,
        "description": plain(text(product, "description")),
        "shortDescription": plain(text(product, "shortDescription")),
        "ageFrom": positive_int(product.get("ageFrom")), "ageTo": positive_int(product.get("ageTo")),
        "categories": categories, "thumbUrl": thumb, "coverUrl": cover, "shopUrl": shop,
        "files": [references[key] for key in sorted(references)],
    }


def compile_body(locale, document, candidates, probes):
    files, downloads, by_name = {}, {}, {}
    for source in sorted(candidates, key=lambda item: (item.revision, source_key(item)), reverse=True):
        download = _download(source, probes.get(source.url))
        if download is None:
            continue
        name = source.filename.lower()
        files.setdefault((name, download["audioId"]), download)
        downloads.setdefault((name, source.url), []).append(download)
        by_name.setdefault(name, []).append(download)
    products = []
    for item in document["products"] if document else ():
        product = _product(item, locale, downloads, by_name)
        if product is not None:
            products.append(product)
    products.sort(key=lambda item: (article_key(item["article"]), json_bytes(item)))
    return {
        "schemaVersion": 1, "locale": locale, "files": [files[key] for key in sorted(files)],
        "products": products,
    }


def content_sha256(body):
    return sha256(json_bytes({key: value for key, value in body.items()
                             if key not in ("updatedAt", "sourceUpdatedAt")})).hexdigest()


def weak_etag(digest):
    return f'W/"{digest}"'


def build_manifest(locales):
    entries = [
        {"locale": locale, "url": f"/v1/catalog/{locale}.json",
         "updatedAt": iso_utc(locales[locale]["last_changed_at"]),
         "fileCount": locales[locale]["file_count"], "productCount": locales[locale]["product_count"],
         "etag": weak_etag(locales[locale]["compiled_sha256"])}
        for locale in LOCALES if locale in locales and locales[locale]["file_count"] > 0
    ]
    updated = max((locales[item["locale"]]["last_changed_at"] for item in entries), default=0)
    return {"schemaVersion": 1, "updatedAt": iso_utc(updated), "locales": entries}
