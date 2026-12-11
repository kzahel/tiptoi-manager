from contextlib import redirect_stderr, redirect_stdout
import gzip
from http.client import HTTPConnection
import io
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
from threading import Event, Thread
from unittest.mock import Mock, patch

from tiptoi_catalog.allowlist import CATALOG_BASE, CSV_URL, LOCALES
from tiptoi_catalog.cli import main
from tiptoi_catalog.db import upsert
from tiptoi_catalog.poller import Poller
from tiptoi_catalog.server import CatalogHandler, CatalogHTTPServer, CatalogMemoryCache, MANIFEST_PATH

from helpers import BOOK, EXTRA, Clock, DatabaseCase, Opener, Response, catalog, csv_row, gme_response, product

GERMAN = "/v1/catalog/de_DE.json"


class ServerTest(DatabaseCase):
    def setUp(self):
        super().setUp()
        self.clock = Clock()
        self.cache = CatalogMemoryCache(self.db, clock=self.clock)
        self.opener = Opener()
        self.poller = Poller(self.db, opener=self.opener, clock=self.clock, on_update=self.cache.reload)
        self.opener.queue(BOOK, gme_response())
        self.poller.import_catalog("de_DE", catalog())
        self.server = CatalogHTTPServer(self.cache, port=0)
        self.addCleanup(self.server.server_close)
        self.thread = Thread(target=self.server.serve_forever, kwargs={"poll_interval": 0.01})
        self.thread.start()
        self.addCleanup(self.thread.join, 2)
        self.addCleanup(self.server.shutdown)

    def request(self, route, method="GET", headers=None):
        connection = HTTPConnection("127.0.0.1", self.server.server_port, timeout=2)
        try:
            connection.request(method, route, headers={"Host": "localhost", **(headers or {})})
            reply = connection.getresponse()
            return reply.status, dict(reply.getheaders()), reply.read()
        finally:
            connection.close()

    def test_serves_in_memory_with_health_and_http_headers(self):
        self.clock.advance(60)
        with patch.object(self.db, "connect", side_effect=AssertionError("HTTP consulted SQLite")):
            code, headers, raw = self.request(GERMAN)
            self.assertEqual(code, 200)
            self.assertEqual(headers["Cache-Control"], "public, max-age=3600")
            self.assertEqual(headers["X-Content-Type-Options"], "nosniff")
            self.assertTrue(headers["Content-Type"].startswith("application/json"))
            self.assertEqual(headers["Vary"], "Accept-Encoding")
            self.assertEqual(headers["Last-Modified"], "Fri, 11 Dec 2026 10:00:00 GMT")
            self.assertEqual(headers["ETag"], self.cache.snapshot.assets[GERMAN].etag)
            self.assertEqual(json.loads(raw)["files"][0]["audioId"], 248)
            code, _, raw = self.request(MANIFEST_PATH)
            self.assertEqual(code, 200)
            self.assertEqual([item["locale"] for item in json.loads(raw)["locales"]], ["de_DE"])
            code, headers, raw = self.request("/healthz")
            self.assertEqual(code, 200)
            self.assertEqual(headers["Cache-Control"], "no-store")
            health = json.loads(raw)
            self.assertIs(health["ok"], True)
            self.assertFalse(health["pollerEnabled"])
            self.assertFalse(health["pollerAlive"])
            self.assertIsNone(health["lastLoopAt"])
            self.assertEqual(health["locales"]["de_DE"]["ageSeconds"], 60)
            self.assertEqual(health["locales"]["de_DE"]["fileCount"], 1)
            self.assertIsNotNone(health["locales"]["de_DE"]["nextPollAt"])
            self.assertIsNone(health["locales"]["fr_FR"]["ageSeconds"])

    def test_etag_weak_list_and_wildcard_returns_empty_304(self):
        _, original, _ = self.request(GERMAN)
        etag = original["ETag"]
        self.assertRegex(etag, r'^W/"[0-9a-f]{64}"$')
        bare = etag.removeprefix("W/")
        for candidate in (etag, "*", bare, f'"other,tag", {etag}, "last"'):
            status, reply, body = self.request(GERMAN, headers={"If-None-Match": candidate, "Accept-Encoding": "gzip"})
            self.assertEqual((status, body, reply["ETag"], reply["Vary"]), (304, b"", etag, "Accept-Encoding"))
        self.assertEqual(self.request(GERMAN, headers={"If-None-Match": '"different"'})[0], 200)

    def test_gzip_head_404_and_405(self):
        _, identity, raw = self.request(GERMAN)
        status, headers, body = self.request(GERMAN, headers={"Accept-Encoding": "br, GZip;q=0.6"})
        self.assertEqual((status, headers["Content-Encoding"], gzip.decompress(body)), (200, "gzip", raw))
        self.assertEqual(headers["ETag"], identity["ETag"])
        status, head, empty = self.request(GERMAN, "HEAD", {"Accept-Encoding": "gzip"})
        self.assertEqual((status, head["Content-Encoding"], head["Content-Length"], empty),
                         (200, "gzip", str(len(body)), b""))
        self.assertNotIn("Content-Encoding", self.request(GERMAN, headers={"Accept-Encoding": "*;q=1, gzip;q=0"})[1])
        for route in ("/v1/catalog/fr_FR.json", "/v1/catalog/en_GB.json", "http://[broken", "/missing"):
            status, error_headers, body = self.request(route)
            self.assertEqual((status, error_headers["Cache-Control"]), (404, "no-store"))
            self.assertEqual(json.loads(body), {"error": "not found"})
            self.assertEqual(self.request(route, "HEAD")[2], b"")
        for method in ("POST", "PATCH", "WHATEVER"):
            status, reply, body = self.request(GERMAN, method)
            self.assertEqual((status, reply["Allow"], reply["Cache-Control"]), (405, "GET, HEAD", "no-store"))
            self.assertEqual(json.loads(body), {"error": "method not allowed"})

    def test_query_strings_are_ignored_for_catalog_manifest_and_health(self):
        for route in (GERMAN, MANIFEST_PATH, "/healthz"):
            with self.subTest(route=route):
                status, headers, body = self.request(route + "?cache=1")
                self.assertEqual(status, 200)
                self.assertEqual(body, self.request(route)[2])
                self.assertIn("Cache-Control", headers)

    def test_5xx_responses_disallow_caching_and_handler_has_timeout(self):
        with patch.object(CatalogHandler, "do_GET", lambda handler: handler.send_json(503, {"error": "unavailable"})):
            status, headers, _ = self.request(GERMAN)
        self.assertEqual((status, headers["Cache-Control"]), (503, "no-store"))
        self.assertEqual(CatalogHandler.timeout, 30)

    def test_weak_etags_for_legacy_catalog_and_manifest(self):
        digest = self.locale()["compiled_sha256"]
        with self.db.connect(write=True) as connection:
            upsert(connection, "locales", locale="de_DE", etag=f'"{digest}"')
        self.cache.reload()
        _, headers, _ = self.request(GERMAN)
        self.assertEqual(headers["ETag"], f'W/"{digest}"')
        _, manifest_headers, manifest = self.request(MANIFEST_PATH)
        self.assertRegex(manifest_headers["ETag"], r'^W/"[0-9a-f]{64}"$')
        self.assertEqual(json.loads(manifest)["locales"][0]["etag"], headers["ETag"])

    def test_health_requires_populated_locale_and_live_fresh_enabled_poller(self):
        def health():
            return json.loads(self.request("/healthz")[2])

        stop = Event()
        thread = Thread(target=stop.wait)
        self.addCleanup(thread.join, 2)
        self.addCleanup(stop.set)
        self.cache.poller = self.poller, thread
        self.assertFalse(health()["ok"])
        thread.start()
        self.assertFalse(health()["ok"], "worker has not recorded a heartbeat")
        self.poller.last_loop_at = self.clock()
        self.clock.advance(600)
        self.assertTrue(health()["ok"])
        self.assertTrue(health()["pollerEnabled"])
        self.assertTrue(health()["pollerAlive"])
        self.assertEqual(health()["lastLoopAt"], "2026-12-11T10:00:00Z")
        self.clock.advance(1)
        self.assertFalse(health()["ok"])
        self.poller.last_loop_at = self.clock()
        stop.set()
        thread.join(2)
        self.assertFalse(health()["ok"])
        self.assertFalse(health()["pollerAlive"])
        self.cache.poller = None
        self.assertTrue(health()["ok"])
        with self.db.connect(write=True) as connection:
            connection.execute("DELETE FROM locales")
        self.cache.reload()
        self.assertFalse(health()["ok"])
        thread = Thread()  # A live worker alone cannot make an empty cache healthy.
        with patch.object(thread, "is_alive", return_value=True):
            self.cache.poller = self.poller, thread
            self.assertFalse(health()["ok"])

    def test_atomic_reload_after_update_keeps_previous_snapshot_valid(self):
        before = self.cache.snapshot
        self.clock.advance(61)
        self.opener.queue(CATALOG_BASE + "de_DE", Response(200, catalog(product(name="New title"))))
        self.assertTrue(self.poller.poll_locale("de_DE"))
        after = self.cache.snapshot
        self.assertIsNot(before, after)
        self.assertEqual(json.loads(before.assets[GERMAN].raw)["products"][0]["title"], "Book")
        self.assertEqual(json.loads(after.assets[GERMAN].raw)["products"][0]["title"], "New title")
        old_tag = before.assets[GERMAN].etag
        status, headers, body = self.request(GERMAN, headers={"If-None-Match": old_tag})
        self.assertEqual(status, 200)
        self.assertNotEqual(headers["ETag"], old_tag)
        _, _, manifest = self.request(MANIFEST_PATH)
        self.assertEqual(json.loads(manifest)["locales"][0]["etag"], headers["ETag"])
        self.assertEqual(json.loads(body)["products"][0]["title"], "New title")


class CliTest(DatabaseCase):
    def setUp(self):
        super().setUp()
        self.opener = Opener()
        opener_patch = patch("tiptoi_catalog.poller.direct_opener", return_value=self.opener)
        opener_patch.start()
        self.addCleanup(opener_patch.stop)

    def cli(self, command, *args):
        out = io.StringIO()
        err = io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            result = main([command, "--db", str(self.db.path), *args])
        return result, out.getvalue(), err.getvalue()

    def test_local_import_no_probe_and_status_json(self):
        source = self.path / "catalog.json"
        source.write_bytes(catalog())
        self.assertEqual(self.cli("import", "de_DE", str(source), "--no-probe")[0], 0)
        self.assertEqual(self.locale()["raw_json"], source.read_bytes())
        self.assertIsNone(self.probe())
        csv_source = self.path / "tiptoi2.csv"
        csv_source.write_bytes(csv_row())
        self.assertEqual(self.cli("import-csv", str(csv_source), "--no-probe")[0], 0)
        code, output, _ = self.cli("status", "--json")
        self.assertEqual(code, 0)
        summary = json.loads(output)
        self.assertEqual(summary["locales"]["de_DE"]["sourceKind"], "import")
        self.assertEqual(summary["locales"]["de_DE"]["fileCount"], 1)
        self.assertEqual(self.opener.requests, [])
        self.assertIn("de_DE", self.cli("status")[1])

    def test_import_with_probe_fetch_csv_and_poll_once(self):
        source = self.path / "catalog.json"
        source.write_bytes(catalog())
        self.opener.queue(BOOK, gme_response())
        self.assertEqual(self.cli("import", "de_DE", str(source))[0], 0)
        self.opener.queue(CSV_URL, Response(200, csv_row()))
        self.opener.queue(EXTRA, gme_response(193, 300))
        self.assertEqual(self.cli("import-csv")[0], 0)
        self.assertEqual(self.cli("poll-once", "--locales", "de_DE")[:2], (0, ""))
        self.opener.queue(CATALOG_BASE + "de_DE", Response(200, catalog(product(name="Updated"))))
        self.assertEqual(self.cli("poll-once", "--locales", "de_DE", "--force")[0], 0)
        self.assertEqual(json.loads(self.locale()["compiled_json"])["products"][0]["title"], "Updated")
        self.opener.queue(CATALOG_BASE + "de_DE", Response(401))
        self.assertEqual(self.cli("poll-once", "--locales", "de_DE", "--force")[0], 1)

    def test_invalid_import_keeps_existing_source(self):
        source = self.path / "catalog.json"
        source.write_bytes(catalog())
        self.assertEqual(self.cli("import", "it_IT", str(source), "--no-probe")[0], 0)
        first = self.locale("it_IT")
        source.write_bytes(b"{}")
        self.assertEqual(self.cli("import", "it_IT", str(source), "--no-probe")[0], 1)
        self.assertEqual(self.locale("it_IT"), first)

    def test_html_parser_assertion_is_handled_by_import(self):
        source = self.path / "catalog.json"
        source.write_bytes(catalog())
        with patch("tiptoi_catalog.compiler.PlainText.feed", side_effect=AssertionError("bad markup")):
            code, out, error = self.cli("import", "de_DE", str(source), "--no-probe")
        self.assertEqual((code, out, error), (1, "", "Catalog command failed: bad markup\n"))
        self.assertIsNone(self.locale())

    def test_serve_locale_selection(self):
        with patch("tiptoi_catalog.cli.serve", return_value=0) as serve:
            self.assertEqual(self.cli("serve")[0], 0)
            self.assertEqual(serve.call_args.kwargs["locales"], LOCALES)
            self.assertEqual(self.cli("serve", "--locales", "nl_NL", "ru_RU")[0], 0)
            self.assertEqual(serve.call_args.kwargs["locales"], ["nl_NL", "ru_RU"])

    def test_first_sigint_restores_system_default_before_graceful_shutdown(self):
        previous = signal.getsignal(signal.SIGINT)
        server = Mock(server_address=("127.0.0.1", 4895))

        def request():
            handler = signal.getsignal(signal.SIGINT)
            handler(signal.SIGINT, None)
            self.assertEqual(signal.getsignal(signal.SIGINT), signal.SIG_DFL)

        server.handle_request.side_effect = request
        with patch("tiptoi_catalog.cli.CatalogHTTPServer") as factory:
            factory.return_value.__enter__.return_value = server
            self.assertEqual(self.cli("serve", "--no-poller")[0], 0)
        server.handle_request.assert_called_once_with()
        self.assertEqual(signal.getsignal(signal.SIGINT), previous)

    def test_module_entry_point_and_graceful_serve_shutdown(self):
        catalog_dir = Path(__file__).resolve().parents[1]
        env = {**os.environ, "PYTHONPATH": str(catalog_dir)}
        command = [sys.executable, "-m", "tiptoi_catalog", "serve", "--db", str(self.db.path),
                   "--no-poller", "--port", "0"]
        with subprocess.Popen(command, cwd=self.path, env=env, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, text=True) as child:
            try:
                # A helper thread lets the test time out even if the process fails before binding.
                lines = []
                wait_for_listen = Thread(target=lambda: lines.append(child.stderr.readline()), daemon=True)
                wait_for_listen.start()
                wait_for_listen.join(5)
                self.assertTrue(lines and "listening on 127.0.0.1:" in lines[0], lines)
                port = int(lines[0].rsplit(":", 1)[1])
                client = HTTPConnection("127.0.0.1", port, timeout=2)
                try:
                    client.request("GET", "/healthz")
                    response = client.getresponse()
                    self.assertEqual(response.status, 200)
                    health = json.loads(response.read())
                    self.assertFalse(health["ok"])
                    self.assertFalse(health["pollerEnabled"])
                finally:
                    client.close()
                child.terminate()
                self.assertEqual(child.wait(5), 0)
            finally:
                if child.poll() is None:
                    child.kill()
