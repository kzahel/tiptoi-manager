"""Command-line entry points for the local catalog service."""

import argparse
import json
import logging
from pathlib import Path
import signal
import sqlite3
import sys
from threading import Event, Thread

from .allowlist import LOCALES
from .compiler import CATALOG_LIMIT, CSV_LIMIT, PARSE_ERRORS, read_limited
from .db import Database
from .poller import Poller
from .server import CatalogHTTPServer, CatalogMemoryCache


def serve(db, host, port, *, no_poller=False, locales=LOCALES):
    cache = CatalogMemoryCache(db)
    stop = Event()
    poller = None

    def stop_service(signum, frame):
        if signum == signal.SIGINT:
            signal.signal(signal.SIGINT, signal.SIG_DFL)
        stop.set()

    with CatalogHTTPServer(cache, host, port) as server:
        server.timeout = 0.25
        handlers = {sig: signal.getsignal(sig) for sig in (signal.SIGINT, signal.SIGTERM)}
        try:
            for sig in handlers:
                signal.signal(sig, stop_service)
            if not no_poller:
                worker = Poller(db, stop=stop, on_update=cache.reload)
                poller = Thread(target=worker.run, args=(locales,), name="catalog-poller")
                cache.poller = worker, poller
                poller.start()
            logging.info("Catalog service listening on %s:%d", *server.server_address)
            while not stop.is_set():
                server.handle_request()
        finally:
            stop.set()
            if poller is not None:
                poller.join()
            for sig, handler in handlers.items():
                signal.signal(sig, handler)
    return 0


def _file_bytes(path, limit):
    with path.open("rb") as source:
        return read_limited(source, limit)


def _status(db, as_json):
    summary = CatalogMemoryCache(db).health()
    if as_json:
        print(json.dumps(summary, indent=2))
    else:
        for locale, row in summary["locales"].items():
            print(f'{locale}  {row["fileCount"]} files  {row["productCount"]} products  '
                  f'{row["consecutiveMisses"]} misses  next {row["nextPollAt"] or "due"}')
        print(f'tiptoi2.csv  refreshed {summary["csv"]["fetchedAt"] or "never"}')
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(description="Build and serve a local tiptoi catalog.")
    commands = parser.add_subparsers(dest="command", required=True)

    def command(name, help_text):
        subparser = commands.add_parser(name, help=help_text)
        subparser.add_argument("--db", required=True, type=Path, help="SQLite database path")
        return subparser

    catalog_import = command("import", "import and enrich a local publisher catalog snapshot")
    catalog_import.add_argument("locale", choices=LOCALES)
    catalog_import.add_argument("json_file", type=Path)
    catalog_import.add_argument("--no-probe", action="store_true")

    csv_import = command("import-csv", "import a local CSV or refresh it from the publisher")
    csv_import.add_argument("csv_file", type=Path, nargs="?")
    csv_import.add_argument("--no-probe", action="store_true")

    poll = command("poll-once", "check the selected locales and perform due maintenance")
    poll.add_argument("--locales", nargs="+", choices=LOCALES, default=LOCALES)
    poll.add_argument("--force", action="store_true", help="ignore the selected locales' deadlines")

    status = command("status", "show local catalog state and deadlines")
    status.add_argument("--json", action="store_true")

    run = command("serve", "serve v1 catalogs from memory")
    run.add_argument("--host", default="127.0.0.1")
    run.add_argument("--port", default=4895, type=int)
    run.add_argument("--no-poller", action="store_true")
    run.add_argument("--locales", nargs="+", choices=LOCALES, default=LOCALES)

    args = parser.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    try:
        db = Database(args.db)
        if args.command == "status":
            return _status(db, args.json)
        if args.command == "serve":
            return serve(db, args.host, args.port, no_poller=args.no_poller, locales=args.locales)
        poller = Poller(db)
        if args.command == "import":
            raw = _file_bytes(args.json_file, CATALOG_LIMIT)
            success = poller.import_catalog(args.locale, raw, probe=not args.no_probe)
            print(f"{args.locale} {'imported' if success else 'import failed'}")
            return 0 if success else 1
        if args.command == "import-csv":
            if args.csv_file is None:
                success = poller.fetch_csv(probe=not args.no_probe)
            else:
                success = poller.import_csv(_file_bytes(args.csv_file, CSV_LIMIT), probe=not args.no_probe)
            print(f"tiptoi2.csv {'refreshed' if success else 'refresh failed'}")
            return 0 if success else 1
        results = poller.poll_once(args.locales, force=args.force)
        for name, success in results.items():
            print(f"{name} {'refreshed' if success else 'refresh failed'}")
        return 0 if all(results.values()) else 1
    except (OSError, sqlite3.Error, *PARSE_ERRORS) as error:
        print(f"Catalog command failed: {error}", file=sys.stderr)
        return 1
