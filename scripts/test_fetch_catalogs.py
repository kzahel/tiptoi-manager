from contextlib import redirect_stdout
from datetime import datetime, timedelta
from io import StringIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import patch

import fetch_catalogs


class FetchCatalogReportTest(TestCase):
    def test_partial_run_reports_saved_fallback_and_returns_failure(self):
        document = {"products": [{"id": "00042", "name": "Sample catalogue title"}]}
        raw = json.dumps(document).encode("utf-8")

        with TemporaryDirectory() as directory, redirect_stdout(StringIO()) as stdout:
            output = Path(directory)
            (output / "it_IT.json").write_bytes(raw)
            args = ["--output-dir", directory, "fetch", "--json", "de_DE", "it_IT", "ru_RU"]
            with patch.object(fetch_catalogs, "fetch_catalog", side_effect=[
                (raw, document), ValueError("HTTP 401"), ValueError("HTTP 401"),
            ]) as fetch:
                self.assertEqual(fetch_catalogs.main(args), 1)
            self.assertEqual([call.args[1] for call in fetch.call_args_list], ["de_DE", "it_IT", "ru_RU"])
            self.assertEqual((output / "de_DE.json").read_bytes(), raw)
            self.assertEqual((output / "it_IT.json").read_bytes(), raw)
            self.assertFalse((output / "ru_RU.json").exists())

        report = json.loads(stdout.getvalue())
        self.assertFalse(report["all_refreshed"])
        self.assertEqual(datetime.fromisoformat(report["completed_at"]).utcoffset(), timedelta(0))
        self.assertEqual(report["locales"], {
            "de_DE": {"status": "saved", "products": 1},
            "it_IT": {"status": "kept_snapshot", "products": 1, "error": "HTTP 401"},
            "ru_RU": {"status": "unavailable", "products": None, "error": "HTTP 401"},
        })

    def test_unchanged_response_counts_as_a_successful_refresh(self):
        document = {"products": [{"id": "00042", "name": "Sample catalogue title"}]}
        raw = json.dumps(document).encode("utf-8")

        with TemporaryDirectory() as directory, redirect_stdout(StringIO()) as stdout:
            (Path(directory) / "de_DE.json").write_bytes(raw)
            args = ["--output-dir", directory, "fetch", "--json", "de_DE"]
            with patch.object(fetch_catalogs, "fetch_catalog", return_value=(raw, document)):
                self.assertEqual(fetch_catalogs.main(args), 0)

        report = json.loads(stdout.getvalue())
        self.assertTrue(report["all_refreshed"])
        self.assertEqual(report["locales"]["de_DE"], {"status": "unchanged", "products": 1})
