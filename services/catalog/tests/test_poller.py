import json
from threading import Event, Thread
import unittest
from unittest.mock import Mock, patch
from urllib.error import URLError

from tiptoi_catalog.allowlist import CATALOG_BASE, CSV_URL
from tiptoi_catalog.compiler import plain
from tiptoi_catalog.db import EVENT_LIMIT, record_event, upsert
from tiptoi_catalog.poller import CSV_RETRY_INTERVAL, DAY, HEAD_BATCH, WEEK, Poller, begin_attempt, next_poll_at

from helpers import (
    BOOK, EXTRA, FILES, Clock, DatabaseCase, Opener, Response, catalog, csv_row, game,
    gme_response, http_error, no_jitter, product,
)

DE = CATALOG_BASE + "de_DE"
LM = "Fri, 11 Dec 2026 08:00:00 GMT"


class ScheduleTest(unittest.TestCase):
    def test_fresh_schedule_and_backoff_boundaries(self):
        now = Clock()()
        self.assertEqual(next_poll_at(now, now - 100, 100, lambda a, b: b), now - 100 + DAY + 300)
        for misses, delay in ((0, 300), (12, 300), (13, 900), (20, 900), (21, 1800), (28, 1800),
                              (29, 3600), (99, 3600)):
            with self.subTest(misses=misses):
                self.assertEqual(next_poll_at(now, now - DAY, misses, no_jitter), now + delay)
                self.assertEqual(next_poll_at(now, None, misses, lambda a, b: a), now + delay - 30)
                self.assertEqual(next_poll_at(now, None, misses, lambda a, b: b), now + delay + 30)

    def test_burst_daytime_boundaries_and_once_per_day(self):
        for hour, burst in ((6, False), (7, True), (18, True), (19, False)):
            now = Clock(f"2026-12-11T{hour:02}:00:00+00:00")()
            row = {"consecutive_misses": 40, "last_success_at": now - 2 * DAY}
            self.assertEqual(begin_attempt(row, now), (0, "2026-12-11") if burst else (40, None))
            self.assertEqual(begin_attempt({**row, "burst_day_utc": "2026-12-11"}, now), (40, "2026-12-11"))
            self.assertEqual(begin_attempt({**row, "last_success_at": now - 1}, now), (40, None))
        noon = Clock()()
        self.assertEqual(begin_attempt({"consecutive_misses": 11}, noon), (11, "2026-12-11"))
        self.assertEqual(begin_attempt({"consecutive_misses": 12, "burst_day_utc": "2026-12-10"}, noon),
                         (0, "2026-12-11"))


class PollerTest(DatabaseCase):
    def setUp(self):
        super().setUp()
        self.clock = Clock()
        self.opener = Opener()
        self.updates = []
        self.poller = Poller(self.db, opener=self.opener, clock=self.clock, jitter=no_jitter,
                             on_update=lambda: self.updates.append(self.locale()))

    def seed(self):
        self.opener.queue(BOOK, gme_response(last_modified=LM))
        self.assertTrue(self.poller.import_catalog("de_DE", catalog()))
        return self.locale()

    def test_good_fetch_then_misses_keep_all_last_good_values(self):
        raw = catalog()
        self.opener.queue(DE, Response(200, raw, {"CF-Cache-Status": "HIT"}))
        self.opener.queue(BOOK, gme_response())
        self.assertTrue(self.poller.poll_locale("de_DE"))
        first = self.locale()
        self.assertEqual(first["source_kind"], "upstream")
        self.assertEqual(first["next_poll_at"], self.clock() + DAY)
        self.assertEqual(first["compiled_json"], self.updates[-1]["compiled_json"])
        self.clock.advance(DAY)
        for count, response in enumerate((
            http_error(DE, 401, {"CF-Cache-Status": "MISS"}),
            Response(200, b'{"products":[]}'),
            Response(200, b""),
            Response(200, catalog(product(games=[]))),
            Response(200, b'{"products":[{"id":"1","name":"broken\\ud800"}]}'),
            http_error(DE, 302),
        ), 1):
            self.opener.queue(DE, response)
            self.assertFalse(self.poller.poll_locale("de_DE"))
            latest = self.locale()
            self.assertEqual({key: first[key] for key in
                              ("raw_json", "compiled_json", "normalized_sha256", "etag", "last_success_at",
                               "last_changed_at", "product_count", "file_count")},
                             {key: latest[key] for key in
                              ("raw_json", "compiled_json", "normalized_sha256", "etag", "last_success_at",
                               "last_changed_at", "product_count", "file_count")})
            self.assertEqual(latest["consecutive_misses"], count)
            self.assertEqual(latest["next_poll_at"], self.clock() + 300)
            self.clock.advance(300)
        first_event = self.row("SELECT * FROM poll_events ORDER BY id LIMIT 1")
        miss_event = self.row("SELECT * FROM poll_events WHERE http_status=401")
        self.assertEqual(first_event["cf_cache_status"], "HIT")
        self.assertEqual(miss_event["cf_cache_status"], "MISS")
        self.assertEqual(len(self.updates), 7)

    def test_html_parser_assertion_is_a_miss(self):
        first = self.seed()
        self.clock.advance(DAY)
        self.opener.queue(DE, Response(200, catalog(product(description="Publisher description"))))

        def parse_text(value):
            if value == "Publisher description":
                raise AssertionError("older HTML parser rejected a declaration")
            return plain(value)

        with patch("tiptoi_catalog.compiler.plain", side_effect=parse_text):
            self.assertFalse(self.poller.poll_locale("de_DE"))
        latest = self.locale()
        self.assertEqual(latest["last_error"], "invalid publisher catalog")
        self.assertEqual(latest["compiled_json"], first["compiled_json"])
        self.assertEqual(latest["raw_json"], first["raw_json"])

    def test_daily_burst_is_saved_after_failure(self):
        locale = "ru_RU"
        address = CATALOG_BASE + locale
        with self.db.connect(write=True) as connection:
            upsert(connection, "locales", locale=locale, consecutive_misses=40, burst_day_utc="2026-12-10")
        self.opener.queue(address, http_error(address, 401), http_error(address, 401))
        self.poller.poll_locale(locale)
        row = self.locale(locale)
        self.assertEqual((row["consecutive_misses"], row["burst_day_utc"], row["next_poll_at"]),
                         (1, "2026-12-11", self.clock() + 300))
        with self.db.connect(write=True) as connection:
            upsert(connection, "locales", locale=locale, consecutive_misses=40)
        self.poller.poll_locale(locale)
        self.assertEqual(self.locale(locale)["next_poll_at"], self.clock() + 3600)

    def test_volatile_churn_refreshes_source_timestamp_without_recompile_or_probe(self):
        first = self.seed()
        self.clock.advance(DAY)
        self.opener.queue(DE, Response(200, catalog(modifiedAt="new", marketingTiles=[{"id": 99}])))
        with patch("tiptoi_catalog.poller.compile_body", side_effect=AssertionError("unexpected recompile")):
            self.assertTrue(self.poller.poll_locale("de_DE"))
        fresh = self.locale()
        self.assertEqual(fresh["etag"], first["etag"])
        self.assertEqual(fresh["last_changed_at"], first["last_changed_at"])
        self.assertEqual(fresh["last_success_at"], self.clock())
        self.assertNotEqual(json.loads(fresh["compiled_json"])["sourceUpdatedAt"],
                            json.loads(first["compiled_json"])["sourceUpdatedAt"])
        self.assertEqual(len(self.opener.requests), 2)

    def test_catalog_version_and_file_modified_at_trigger_range(self):
        first = self.seed()
        for version, modified, size in (("20260301", None, 50), ("20260301", "2026-03-03", 60)):
            self.clock.advance(DAY)
            data = catalog(product(games=[game(version=version, modifiedAt=modified)]))
            self.opener.queue(DE, Response(200, data))
            self.opener.queue(BOOK, gme_response(size=size))
            self.assertTrue(self.poller.poll_locale("de_DE"))
            row = self.probe()
            self.assertEqual((row["catalog_version"], row["catalog_modified_at"], row["size_bytes"]),
                             (version, modified, size))
            fresh = self.locale()
            self.assertNotEqual(first["etag"], fresh["etag"])
            self.assertEqual(json.loads(fresh["compiled_json"])["files"][0]["sizeBytes"], size)
            first = fresh

    def test_csv_conditional_refresh_and_failure_use_last_good(self):
        self.seed()
        self.opener.queue(CSV_URL, Response(200, csv_row(), {"ETag": '"csv"', "Last-Modified": LM}))
        self.opener.queue(EXTRA, gme_response(289, 700))
        self.assertTrue(self.poller.fetch_csv())
        first = self.locale()
        self.clock.advance(DAY)
        self.opener.queue(CSV_URL, http_error(CSV_URL, 304))
        self.assertTrue(self.poller.fetch_csv())
        req = self.opener.requests[-1]
        self.assertEqual(req.get_header("If-none-match"), '"csv"')
        self.assertEqual(req.get_header("If-modified-since"), LM)
        row = self.row("SELECT * FROM csv_sources")
        self.assertEqual((row["fetched_at"], row["etag"], row["raw_csv"]), (self.clock(), '"csv"', csv_row()))
        self.assertEqual(first["etag"], self.locale()["etag"])
        self.assertEqual(row["fetched_at"], self.clock())
        self.assertEqual(len(json.loads(self.locale()["compiled_json"])["files"]), 2)
        self.clock.advance(DAY)
        self.opener.queue(CSV_URL, Response(200, b"junk"))
        self.assertFalse(self.poller.fetch_csv())
        self.assertEqual(self.row("SELECT fetched_at FROM csv_sources")["fetched_at"], row["fetched_at"])
        self.clock.advance(CSV_RETRY_INTERVAL - 1)
        self.assertEqual(self.poller.poll_once(()), {})
        self.clock.advance(1)
        self.opener.queue(CSV_URL, http_error(CSV_URL, 304))
        self.assertEqual(self.poller.poll_once(()), {"tiptoi2.csv": True})
        self.assertEqual(self.poller._due()[1], self.clock() + DAY)

    def test_stale_head_unchanged_then_reprobe_and_recompile(self):
        first = self.seed()
        self.clock.advance(WEEK - 1)
        self.poller.check_stale_probes()
        self.assertEqual(len(self.opener.requests), 1)
        self.clock.advance(1)
        self.opener.queue(BOOK, http_error(BOOK, 304), method="HEAD")
        self.poller.check_stale_probes()
        self.assertEqual(first["compiled_json"], self.locale()["compiled_json"])
        self.assertEqual(self.probe()["last_checked_at"], self.clock())
        self.clock.advance(WEEK)
        self.opener.queue(BOOK, Response(200, headers={"Content-Length": "777"}), method="HEAD")
        self.opener.queue(BOOK, gme_response(435, 777, '"new"'))
        self.poller.check_stale_probes()
        after = self.locale()
        self.assertNotEqual(first["etag"], after["etag"])
        self.assertEqual(self.probe()["probed_at"], self.clock())
        self.assertEqual(first["last_success_at"], after["last_success_at"])
        download = json.loads(after["compiled_json"])["files"][0]
        self.assertEqual((download["audioId"], download["sizeBytes"]), (435, 777))
        self.assertEqual(self.updates[-1]["etag"], after["etag"])

    def test_reject_empty_and_over_40_percent_shrink_until_explicitly_allowed(self):
        urls = [FILES + f"{i}.gme" for i in range(5)]
        games = [game(url.rsplit("/", 1)[-1], url) for url in urls]
        for url in urls:
            self.opener.queue(url, gme_response())
        self.assertTrue(self.poller.import_catalog("de_DE", catalog(product(games=games))))
        first = self.locale()
        for count, new_games in ((2, games[:2]), (2, games[:2]), (0, [game("New.gme", FILES + "New.gme")])):
            with self.subTest(file_count=count):
                self.clock.advance(DAY)
                self.assertTrue(self.poller.import_catalog("de_DE", catalog(product(games=new_games)), probe=False))
                latest = self.locale()
                for key in ("compiled_json", "compiled_sha256", "etag", "last_changed_at", "file_count", "product_count"):
                    self.assertEqual(latest[key], first[key])
                event = self.row("SELECT * FROM poll_events WHERE event='publish_rejected' ORDER BY id DESC")
                self.assertEqual((event["locale"], event["detail"], event["ts"]),
                                 ("de_DE", f"5 to {count} files", self.clock()))
        self.assertTrue(self.poller.import_catalog("de_DE", catalog(product(games=games[:3])), probe=False))
        self.assertEqual(self.locale()["file_count"], 3, "an exact 40% reduction is accepted")
        self.assertTrue(self.poller.import_catalog("de_DE", catalog(product(games=games[:1])), probe=False))
        with self.db.connect(write=True) as connection:
            self.poller._publish(connection, self.clock(), recompile=("de_DE",), allow_shrink=True)
        self.assertEqual(self.locale()["file_count"], 1)

    def test_transient_range_and_changed_head_range_preserve_a_good_probe(self):
        self.seed()
        first = self.probe()
        revised = catalog(product(games=[game(version="20261211")]))
        for failure in (http_error(BOOK, 503), TimeoutError(), http_error(BOOK, 403), URLError("network")):
            self.clock.advance(DAY)
            self.opener.queue(DE, Response(200, revised))
            self.opener.queue(BOOK, failure)
            self.assertTrue(self.poller.poll_locale("de_DE"))
            latest = self.probe()
            self.assertTrue(latest["error"])
            self.assertEqual(latest, {**first, "last_checked_at": self.clock(), "error": latest["error"]})
        self.clock.advance(WEEK)
        self.opener.queue(BOOK, Response(200, headers={"Content-Length": "700"}), method="HEAD")
        self.opener.queue(BOOK, http_error(BOOK, 502))
        self.poller.check_stale_probes()
        self.assertEqual(self.probe(), {**first, "last_checked_at": self.clock(), "error": "HTTP 502"})
        self.assertEqual(json.loads(self.locale()["compiled_json"])["files"][0]["sizeBytes"], first["size_bytes"])

    def test_weekly_gone_urls_are_removed_from_last_good_even_when_refresh_would_shrink(self):
        self.seed()
        self.opener.queue(EXTRA, gme_response(193, 300))
        self.assertTrue(self.poller.import_csv(csv_row()))
        first = self.locale()
        self.clock.advance(DAY)
        degraded = catalog(product(games=[game("New.gme", FILES + "New.gme")]))
        self.assertTrue(self.poller.import_catalog("de_DE", degraded, probe=False))
        self.assertEqual(self.locale()["compiled_json"], first["compiled_json"])

        self.clock.advance(WEEK)
        self.opener.queue(BOOK, http_error(BOOK, 404), method="HEAD")
        self.opener.queue(EXTRA, http_error(EXTRA, 410), method="HEAD")
        self.poller.check_stale_probes()
        for url, code in ((BOOK, 404), (EXTRA, 410)):
            row = self.probe(url)
            self.assertEqual((row["status"], row["audio_id"], row["size_bytes"], row["error"]),
                             ("unavailable", None, None, f"HTTP {code}"))
        self.assertEqual(self.locale()["file_count"], 0)
        self.assertEqual(json.loads(self.locale()["compiled_json"])["products"], [])
        self.assertEqual(self.updates[-1]["file_count"], 0)

    def test_pruning_only_removes_confirmed_urls_and_keeps_original_source_timestamp(self):
        other = FILES + "Other.gme"
        self.opener.queue(BOOK, gme_response())
        self.opener.queue(other, gme_response())
        original = catalog(product(games=[game(), game("Other.gme", other)]))
        self.assertTrue(self.poller.import_catalog("de_DE", original))
        first = json.loads(self.locale()["compiled_json"])
        self.clock.advance(DAY)
        replacement = catalog(product(name="Unverified", games=[game("New.gme", FILES + "New.gme")]))
        self.assertTrue(self.poller.import_catalog("de_DE", replacement, probe=False))
        self.clock.advance(WEEK)
        self.opener.queue(BOOK, http_error(BOOK, 404), method="HEAD")
        self.opener.queue(other, http_error(other, 304), method="HEAD")
        self.poller.check_stale_probes()
        latest = json.loads(self.locale()["compiled_json"])
        self.assertEqual(latest["files"], [entry for entry in first["files"] if entry["url"] == other])
        self.assertEqual(latest["products"][0]["title"], "Book")
        self.assertEqual(latest["products"][0]["files"], [{"filename": "Other.gme", "catalogFileId": "459"}])
        self.assertEqual(latest["sourceUpdatedAt"], first["sourceUpdatedAt"])

    def test_head_batch_is_bounded_and_head_failure_preserves_probe(self):
        urls = [FILES + f"{index:02}.gme" for index in range(HEAD_BATCH + 2)]
        data = catalog(product(games=[game(url.rsplit("/", 1)[-1], url) for url in urls]))
        for url in urls:
            self.opener.queue(url, gme_response())
        self.assertTrue(self.poller.import_catalog("fr_FR", data))
        before = self.locale("fr_FR")
        self.clock.advance(WEEK)
        for url in urls[:HEAD_BATCH]:
            self.opener.queue(url, http_error(url, 503), method="HEAD")
        self.poller.check_stale_probes()
        heads = [request.full_url for request in self.opener.requests if request.get_method() == "HEAD"]
        self.assertCountEqual(heads, urls[:HEAD_BATCH])
        self.assertEqual(self.probe(urls[0])["status"], "ok")
        self.assertEqual(self.probe(urls[-1])["last_checked_at"], self.clock() - WEEK)
        self.assertEqual(before["etag"], self.locale("fr_FR")["etag"])

    def test_poll_once_due_selection_and_stoppable_sleep(self):
        self.seed()
        self.assertTrue(self.poller.import_csv(csv_row(), probe=False))
        self.assertEqual(self.poller.poll_once(("de_DE",)), {})
        self.opener.queue(DE, Response(200, catalog()))
        self.opener.queue(EXTRA, gme_response())
        self.assertEqual(self.poller.poll_once(("de_DE", "de_DE"), force=True), {"de_DE": True})
        stop = Event()
        poller = Poller(self.db, opener=self.opener, clock=self.clock, stop=stop)
        for locale in ("fr_FR", "nl_NL", "it_IT", "ru_RU"):
            with self.db.connect(write=True) as connection:
                upsert(connection, "locales", locale=locale, next_poll_at=self.clock() + DAY)
        thread = Thread(target=poller.run)
        thread.start()
        stop.set()
        thread.join(2)
        self.assertFalse(thread.is_alive())

    def test_run_logs_unexpected_error_then_retries_only_selected_locales_with_heartbeat(self):
        stop = Mock()
        stop.is_set.return_value = False
        self.poller.stop = stop
        ticks = []

        def wait(seconds):
            ticks.append((seconds, self.poller.last_loop_at))
            self.clock.advance(seconds)
            return len(ticks) == 4

        stop.wait.side_effect = wait
        started = self.clock()
        with (
            patch.object(self.poller, "poll_once", side_effect=[RuntimeError("broken cycle"), {}]) as poll,
            patch.object(self.poller, "_due", return_value=({"de_DE": started + DAY, "fr_FR": 0}, started + DAY)),
            self.assertLogs("tiptoi_catalog.poller", level="ERROR") as logs,
        ):
            self.poller.run(("de_DE",))
        self.assertIn("RuntimeError: broken cycle", logs.output[0])
        self.assertEqual([call.args for call in poll.call_args_list], [(("de_DE",),)] * 2)
        self.assertEqual(ticks, [(300, started), (300, started + 300),
                                 (300, started + 600), (300, started + 900)])

    def test_atomic_transaction_rollback_and_bounded_events(self):
        with self.db.connect(write=True) as connection:
            for counter in range(EVENT_LIMIT + 5):
                record_event(connection, counter, "de_DE", "miss")
        self.assertEqual(self.row("SELECT count(*) AS count, min(ts) AS first FROM poll_events"),
                         {"count": EVENT_LIMIT, "first": 5})
        self.assertEqual(self.row("PRAGMA journal_mode")["journal_mode"], "wal")
        self.assertEqual(self.row("PRAGMA synchronous")["synchronous"], 1)
        with self.assertRaises(RuntimeError), self.db.connect(write=True) as connection:
            upsert(connection, "locales", locale="de_DE", consecutive_misses=5)
            raise RuntimeError("roll back")
        self.assertIsNone(self.locale())
