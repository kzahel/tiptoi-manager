#!/usr/bin/env python3
"""Fetch tiptoi catalog JSON from Ravensburger or import a local snapshot."""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
from http.client import HTTPException
import json
from pathlib import Path
import re
import sys
from tempfile import NamedTemporaryFile
from urllib.error import HTTPError
from urllib.request import HTTPRedirectHandler, Request, build_opener


CATALOG_URL = "https://api.tiptoi.ravensburger.com/api/v2/catalog/"
USER_AGENT = "PenLibrary/0.1 (+https://github.com/kzahel/tiptoi-manager)"
DEFAULT_LOCALES = ("de_DE", "fr_FR", "it_IT", "nl_NL", "ru_RU")
LOCALES = (*DEFAULT_LOCALES, "en_GB")
DEFAULT_OUTPUT = Path(__file__).resolve().parents[1] / ".local/catalog-sync/snapshots"
MAX_BYTES = 20 * 1024 * 1024
ARTICLE_NUMBER = re.compile(r"[0-9]{1,8}")


class NoRedirects(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def read_catalog(source) -> tuple[bytes, dict]:
    raw = source.read(MAX_BYTES + 1)
    if len(raw) > MAX_BYTES:
        raise ValueError("catalog exceeds 20 MiB")
    document = json.loads(raw.decode("utf-8-sig"))
    products = document.get("products") if isinstance(document, dict) else None
    if not isinstance(products, list) or not 1 <= len(products) <= 10_000:
        raise ValueError("expected 1–10,000 products")
    for product in products:
        if (
            not isinstance(product, dict)
            or not ARTICLE_NUMBER.fullmatch(str(product.get("id")))
            or not isinstance(product.get("name"), str)
            or not product["name"].strip()
        ):
            raise ValueError("product is missing a valid article number or name")
    return raw, document


def read_snapshot(path: Path) -> tuple[bytes, dict]:
    with path.open("rb") as source:
        return read_catalog(source)


def comparable_catalog(document: dict) -> dict:
    # The publisher changes the order of otherwise identical product lists.
    return {**document, "products": sorted(document["products"], key=lambda product: str(product["id"]))}


def save_snapshot(path: Path, raw: bytes, document: dict) -> str:
    try:
        _, previous = read_snapshot(path)
    except (FileNotFoundError, ValueError, RecursionError):
        previous = None
    if previous is not None and comparable_catalog(previous) == comparable_catalog(document):
        return "unchanged"

    path.parent.mkdir(parents=True, exist_ok=True)
    pending = NamedTemporaryFile(dir=path.parent, prefix=f".{path.stem}-", delete=False)
    try:
        with pending:
            pending.write(raw)
        Path(pending.name).replace(path)
    finally:
        Path(pending.name).unlink(missing_ok=True)
    return "saved"


def fetch_catalog(opener, locale: str) -> tuple[bytes, dict]:
    request = Request(
        CATALOG_URL + locale,
        headers={"User-Agent": USER_AGENT, "Accept": "application/json"},
    )
    try:
        with opener.open(request, timeout=20) as response:
            if response.status != 200:
                raise ValueError(f"HTTP {response.status}")
            return read_catalog(response)
    except HTTPError as error:
        error.close()
        raise ValueError(f"HTTP {error.code}") from error


def saved_product_count(path: Path) -> int | None:
    try:
        _, document = read_snapshot(path)
    except (OSError, ValueError, RecursionError):
        return None
    return len(document["products"])


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output-dir", type=Path, default=DEFAULT_OUTPUT,
        help="snapshot directory (default: .local/catalog-sync/snapshots)",
    )
    commands = parser.add_subparsers(dest="command", required=True)
    fetch = commands.add_parser("fetch", help="fetch the selected locales, or all five Manager regions by default")
    fetch.add_argument("locales", nargs="*", metavar="LOCALE", help=f"one or more of {', '.join(LOCALES)}")
    fetch.add_argument("--json", action="store_true", help="emit a single timestamped JSON result for the run")
    restore = commands.add_parser("import", help="validate and save an existing catalogue JSON file")
    restore.add_argument("locale", choices=LOCALES)
    restore.add_argument("file", type=Path)
    args = parser.parse_args(argv)

    if args.command == "import":
        output = args.output_dir / f"{args.locale}.json"
        try:
            raw, document = read_snapshot(args.file)
            action = save_snapshot(output, raw, document)
        except (OSError, ValueError, RecursionError) as error:
            print(f"{args.locale} import failed ({error})", file=sys.stderr)
            return 1
        print(f"{args.locale} imported {len(document['products'])} products, {action} at {output}")
        return 0

    unsupported = set(args.locales) - set(LOCALES)
    if unsupported:
        fetch.error(f"unknown locale(s): {', '.join(sorted(unsupported))}")

    opener = build_opener(NoRedirects())
    exit_code = 0
    results = {}
    for locale in dict.fromkeys(args.locales or DEFAULT_LOCALES):
        output = args.output_dir / f"{locale}.json"
        try:
            raw, document = fetch_catalog(opener, locale)
            action = save_snapshot(output, raw, document)
        except (HTTPException, OSError, ValueError, RecursionError) as error:
            count = saved_product_count(output)
            results[locale] = {
                "status": "kept_snapshot" if count is not None else "unavailable",
                "products": count,
                "error": str(error),
            }
            if not args.json:
                fallback = (
                    f"kept saved snapshot ({count} products) at {output}"
                    if count is not None else "no valid saved snapshot"
                )
                print(f"{locale} refresh failed ({error}), {fallback}", file=sys.stderr, flush=True)
            exit_code = 1
        else:
            count = len(document["products"])
            results[locale] = {"status": action, "products": count}
            if not args.json:
                print(f"{locale} live {count} products, {action} at {output}", flush=True)
    if args.json:
        print(json.dumps({
            "completed_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
            "all_refreshed": exit_code == 0,
            "locales": results,
        }))
    return exit_code


if __name__ == "__main__":
    sys.exit(main())
