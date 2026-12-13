"""Repository-level checks that every shipped UI locale is configured and passes i18n.py check."""

import contextlib
import io
from pathlib import Path
import unittest

import i18n
from localization_android import CONFIG, Workspace
from localization_common import read_json
from translation_terms import terminology

ROOT = Path(__file__).resolve().parents[1]
TARGETS = {
    "de": ["one", "other"],
    "fr": ["one", "many", "other"],
    "it": ["one", "many", "other"],
    "nl": ["one", "other"],
    "ru": ["one", "few", "many", "other"],
}


class ShippedLocalesTest(unittest.TestCase):
    def test_configured_locales_and_plural_categories(self):
        config = read_json(ROOT / CONFIG)["locales"]
        self.assertEqual(set(TARGETS), set(config))
        for locale, quantities in TARGETS.items():
            self.assertEqual(quantities, config[locale]["quantities"], locale)
            self.assertEqual(f"android/app/src/main/res/values-{locale}/strings.xml", config[locale]["catalog"])

    def test_terminology_shares_one_structure(self):
        identifiers = None
        for locale in TARGETS:
            data = terminology(ROOT, locale)
            self.assertIsNotNone(data, locale)
            self.assertIn("tiptoi", data["register"])
            if identifiers is None:
                identifiers = set(data["terms"])
            self.assertEqual(identifiers, set(data["terms"]), locale)

    def test_catalogs_are_complete_and_valid(self):
        for locale in TARGETS:
            report = Workspace(ROOT, locale).report()
            for key in ("missing", "obsolete", "invalid"):
                self.assertEqual([], report[key], f"{locale} {key}")

    def test_i18n_check_passes_for_every_target_locale(self):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            i18n.check(ROOT)
        checked = {line.split(":", 1)[0] for line in output.getvalue().splitlines()}
        self.assertEqual(set(TARGETS), checked)

    def test_android_locale_config_lists_every_ui_locale(self):
        config = (ROOT / "android/app/src/main/res/xml/locales_config.xml").read_text(encoding="utf-8")
        for locale in ["en", *TARGETS]:
            self.assertIn(f'android:name="{locale}"', config)


if __name__ == "__main__":
    unittest.main()
