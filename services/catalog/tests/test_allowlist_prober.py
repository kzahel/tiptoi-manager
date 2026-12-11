from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread
import unittest
from urllib.error import HTTPError, URLError

from tiptoi_catalog.allowlist import (
    CATALOG_BASE, CSV_URL, LOCALES, allowed_catalog_url, allowed_csv_url, allowed_gme_url,
    allowed_image_url, allowed_shop_url, safe_filename,
)
from tiptoi_catalog.prober import GmeProber, USER_AGENT, direct_opener

from helpers import BOOK, CDN, FILES, Opener, Response, gme_response, header, http_error


class AllowlistTest(unittest.TestCase):
    def test_exact_catalog_and_csv(self):
        for locale in LOCALES:
            self.assertTrue(allowed_catalog_url(CATALOG_BASE + locale))
        for url in (CATALOG_BASE, CATALOG_BASE + "en_GB", CATALOG_BASE + "de_DE/",
                    CATALOG_BASE + "%64e_DE", CATALOG_BASE + "de_DE?x=1", CATALOG_BASE + "de_DE#"):
            self.assertFalse(allowed_catalog_url(url), url)
        self.assertTrue(allowed_csv_url(CSV_URL))
        self.assertTrue(allowed_csv_url(CSV_URL.replace(".de/", ".de:443/")))
        for url in (CSV_URL + "?", CSV_URL.replace("/db/", "/other/"), CSV_URL.replace("https:", "http:"),
                    CSV_URL.replace(".de/", ".de:444/"), CSV_URL.replace("//", "//a:b@"),
                    CSV_URL.replace(".de/", ".de.evil.test/"), CSV_URL.replace(".de/", "%2Ede/"),
                    CSV_URL.replace("cdn.", "cdn.\n"), " " + CSV_URL):
            self.assertFalse(allowed_csv_url(url), url)

    def test_gme_paths_and_safe_filenames(self):
        self.assertTrue(allowed_gme_url(FILES + "Gro%C3%9F%20Hund.GME"))
        self.assertTrue(allowed_gme_url(CDN + "One.gme"))
        self.assertTrue(allowed_gme_url(FILES + "Dot..Dot.gme"))
        for path in ("Test.zip", "Test.gme?", "../Test.gme", "%2e%2e/Test.gme", "A/%2E/B.gme",
                     "A/%252e%252e/Test.gme", "Esc%2fTest.gme", "Esc%5CTest.gme", "Esc%00.gme",
                     "Esc%0a.gme", "Esc%7f.gme", "Broken%.gme", ".hidden.gme"):
            self.assertFalse(allowed_gme_url(FILES + path), path)
        self.assertFalse(allowed_gme_url("https://ravensburger.cloud/" + "Test.gme"))
        for name in ("Test.GME", "Mein großer Test.gme", "with space.gme", "bad..gme",
                     "a\x85.gme", "x\x7f.gme", "😀" * 98 + ".gme"):
            self.assertTrue(safe_filename(name))
        for name in ("Bad", ".bad.gme", "a/b.gme", "a\\b.gme", "x\0.gme", "x\t.gme",
                     "😀" * 99 + ".gme", "\ud800.gme"):
            self.assertFalse(safe_filename(name), repr(name))

    def test_images_and_shop(self):
        self.assertTrue(allowed_image_url("https://ravensburger.cloud/images/one.jpg?w=360"))
        self.assertTrue(allowed_image_url("https://cdn.ravensburger.de/images/one.jpg"))
        self.assertFalse(allowed_image_url("https://ravensburger.cloud/images/"))
        self.assertFalse(allowed_image_url("https://ravensburger.cloud/image/one.jpg"))
        self.assertFalse(allowed_image_url("https://ravensburger.cloud/images/%2e%2e/one.jpg"))
        for country in ("de", "fr", "it", "nl"):
            self.assertTrue(allowed_shop_url(f"https://www.ravensburger.{country}/pdp/1234"))
        self.assertFalse(allowed_shop_url("https://www.ravensburger.ru/pdp/1234"))
        self.assertFalse(allowed_shop_url("https://user@www.ravensburger.de/pdp/1234"))
        self.assertFalse(allowed_shop_url("https://www.ravensburger.de/pdp/1234#bad"))

    def test_direct_opener_refuses_even_same_host_redirect(self):
        seen = []

        class RedirectHandler(BaseHTTPRequestHandler):
            def do_GET(self):
                seen.append(self.path)
                self.send_response(302)
                self.send_header("Location", "/next")
                self.end_headers()

            def log_message(self, format, *args):
                pass

        with ThreadingHTTPServer(("127.0.0.1", 0), RedirectHandler) as server:
            thread = Thread(target=server.serve_forever, kwargs={"poll_interval": 0.01})
            thread.start()
            try:
                with self.assertRaises(HTTPError) as raised:
                    direct_opener().open(f"http://127.0.0.1:{server.server_port}/first", timeout=2)
                raised.exception.close()
                self.assertEqual(raised.exception.code, 302)
                self.assertEqual(seen, ["/first"])
            finally:
                server.shutdown()
                thread.join()


class ProberTest(unittest.TestCase):
    def setUp(self):
        self.opener = Opener()
        self.prober = GmeProber(self.opener, max_workers=2)

    def test_ranges_and_bounded_200_read(self):
        whole = Response(200, header() + b"unused", {"Content-Length": "123456"})
        self.opener.queue(BOOK, gme_response(audio_id=301, size=200000), whole)
        ranged, full = self.prober.probe(BOOK), self.prober.probe(BOOK)
        self.assertEqual((ranged.status, ranged.audio_id, ranged.size_bytes, ranged.etag),
                         ("ok", 301, 200000, '"gme"'))
        self.assertEqual((full.status, full.audio_id, full.size_bytes), ("ok", 248, 123456))
        self.assertTrue(whole.closed)
        req = self.opener.requests[0]
        self.assertEqual(req.get_header("Range"), "bytes=0-23")
        self.assertEqual(req.get_header("User-agent"), USER_AGENT)
        self.assertIsNone(req.get_header("Authorization"))

    def test_invalid_headers_and_sizes(self):
        for response in (
            Response(206, header(magic=0), {"Content-Range": "bytes 0-23/100"}),
            Response(206, header()[:23], {"Content-Range": "bytes 0-23/100"}),
            gme_response(audio_id=0), gme_response(audio_id=0x80000000),
            gme_response(size=23), gme_response(size=9223372036854775808),
            Response(206, header(), {"Content-Range": "bytes 1-24/100"}),
            Response(206, header(), {"Content-Range": "bytes 0-23/*", "Content-Length": "24"}),
            Response(200, header(), {}),
            Response(200, header(), {"Content-Length": "122", "Content-Encoding": "gzip"}),
        ):
            self.opener.queue(BOOK, response)
            self.assertEqual(self.prober.probe(BOOK).status, "invalid")
        count = len(self.opener.requests)
        self.assertEqual(self.prober.probe("https://evil.test/a.gme").status, "invalid")
        self.assertEqual(len(self.opener.requests), count)

    def test_head_validators_change_and_errors(self):
        lm = "Fri, 11 Dec 2026 08:00:00 GMT"
        self.opener.queue(BOOK, http_error(BOOK, 304),
                          Response(200, headers={"Content-Length": "53", "ETag": '"new"'}),
                          URLError("private value"), method="HEAD")
        self.opener.queue(BOOK, gme_response(20, 53))
        previous = {"etag": '"old"', "last_modified": lm, "size_bytes": 50}
        unchanged = self.prober.recheck_many({BOOK: previous})[BOOK]
        self.assertEqual(unchanged.status, "unchanged")
        req = self.opener.requests[0]
        self.assertEqual(req.get_header("If-none-match"), '"old"')
        self.assertEqual(req.get_header("If-modified-since"), lm)
        changed = self.prober.recheck_many({BOOK: previous})[BOOK]
        self.assertEqual((changed.audio_id, changed.size_bytes), (20, 53))
        failed = self.prober.head_check(BOOK)
        self.assertEqual((failed.status, failed.error), ("transient", "GME HEAD request failed"))
        self.assertEqual([r.get_method() for r in self.opener.requests], ["HEAD", "HEAD", "GET", "HEAD"])
