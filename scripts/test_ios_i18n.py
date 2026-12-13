"""Unit tests for scripts/ios_i18n.py."""

from __future__ import annotations

import json
import plistlib
from pathlib import Path
import tempfile
import unittest

import ios_i18n
from localization_common import Invalid


class IosI18nTest(unittest.TestCase):
    def test_android_to_apple_format_specifiers(self) -> None:
        self.assertEqual(ios_i18n.android_to_apple_format("Hello %1$s!"), "Hello %1$@!")
        self.assertEqual(ios_i18n.android_to_apple_format("Count: %1$d (%2$s)"), "Count: %1$ld (%2$@)")
        self.assertEqual(ios_i18n.android_to_apple_format("%1$d%% free"), "%1$ld%% free")
        self.assertEqual(ios_i18n.android_to_apple_format("%1$.2f GB"), "%1$.2f GB")
        self.assertEqual(ios_i18n.android_to_apple_format("Simple %s and %d"), "Simple %@ and %ld")

    def test_invalid_format_specifier_rejected(self) -> None:
        with self.assertRaises(Invalid):
            ios_i18n.android_to_apple_format("Broken %1$x format")
        # Java-only flags `,` (grouping separator) and `(` (negative parentheses) are unsupported by Foundation
        for bad in ("%,d", "%1$,d", "%(d", "%1$(d", "%,.2f", "%1$,.2f"):
            with self.assertRaises(Invalid, msg=f"Expected rejection for {bad}"):
                ios_i18n.android_to_apple_format(f"Value: {bad}")
            with self.assertRaises(Invalid, msg=f"Expected signature rejection for {bad}"):
                ios_i18n.extract_placeholder_signature(f"Value: {bad}")

    def test_escape_apple_strings(self) -> None:
        raw = 'Line 1 "quoted"\nLine 2 \\ slash\tTab'
        self.assertEqual(
            ios_i18n.escape_apple_strings(raw),
            'Line 1 \\"quoted\\"\\nLine 2 \\\\ slash\\tTab',
        )

    def test_render_stringsdict_plurals(self) -> None:
        plurals = {
            "pen_files_count": {"one": "%1$d file", "other": "%1$d files"},
            "pen_tap_ambiguous": {
                "one": "ID %1$d matches %2$d file.",
                "other": "ID %1$d matches %2$d files.",
            },
        }
        q_indices = {
            name: ios_i18n.plural_quantity_arg_index(name, branches)
            for name, branches in plurals.items()
        }
        self.assertEqual(q_indices["pen_files_count"], 1)
        self.assertEqual(q_indices["pen_tap_ambiguous"], 2)

        raw = ios_i18n.render_localizable_stringsdict(plurals, q_indices)
        parsed = plistlib.loads(raw)
        self.assertEqual(parsed["pen_files_count"]["NSStringLocalizedFormatKey"], "%1$#@plural@")
        self.assertEqual(parsed["pen_files_count"]["plural"]["one"], "%1$ld file")
        self.assertEqual(parsed["pen_files_count"]["plural"]["other"], "%1$ld files")
        self.assertEqual(parsed["pen_tap_ambiguous"]["NSStringLocalizedFormatKey"], "%2$#@plural@")
        self.assertEqual(parsed["pen_tap_ambiguous"]["plural"]["one"], "ID %1$ld matches %2$ld file.")

    def test_sync_and_check_detects_drift(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            res = root / "android/app/src/main/res"
            for loc_dir, greeting, one_f, other_f in [
                ("values", "Hello %1$s", "%1$d file", "%1$d files"),
                ("values-de", "Hallo %1$s", "%1$d Datei", "%1$d Dateien"),
                ("values-fr", "Bonjour %1$s", "%1$d fichier", "%1$d fichiers"),
                ("values-it", "Ciao %1$s", "%1$d file", "%1$d file"),
                ("values-nl", "Hallo %1$s", "%1$d bestand", "%1$d bestanden"),
                ("values-ru", "Привет, %1$s", "%1$d файл", "%1$d файлов"),
            ]:
                p = res / loc_dir
                p.mkdir(parents=True, exist_ok=True)
                extra = '\n    <string name="app_name" translatable="false">"Pen Library"</string>' if loc_dir == "values" else ""
                (p / "strings.xml").write_text(
                    '<?xml version="1.0" encoding="utf-8"?>\n'
                    "<resources>"
                    f"{extra}\n"
                    f'    <string name="hello">"{greeting}"</string>\n'
                    '    <plurals name="files">\n'
                    f'        <item quantity="one">"{one_f}"</item>\n'
                    f'        <item quantity="other">"{other_f}"</item>\n'
                    "    </plurals>\n"
                    "</resources>\n",
                    encoding="utf-8",
                )

            ios_res = root / "ios/PenLibraryApp/Resources"
            ios_res.mkdir(parents=True, exist_ok=True)
            (ios_res / "ios_strings.json").write_text(
                json.dumps(
                    {
                        "schemaVersion": 1,
                        "strings": {
                            "ios_only": {
                                "en": "Open %1$s",
                                "de": "%1$s öffnen",
                                "fr": "Ouvrir %1$s",
                                "it": "Apri %1$s",
                                "nl": "Open %1$s",
                                "ru": "Открыть %1$s",
                            }
                        },
                    }
                ),
                encoding="utf-8",
            )

            # Before sync, check must fail
            with self.assertRaises(Invalid):
                ios_i18n.check(root)

            # After sync, check must pass and non-translatable app_name must be present in all locales
            ios_i18n.sync(root)
            ios_i18n.check(root)
            de_strings = (ios_res / "de.lproj/Localizable.strings").read_text(encoding="utf-8")
            self.assertIn('"app_name" = "Pen Library";', de_strings)
            self.assertIn('"hello" = "Hallo %1$@";', de_strings)
            self.assertIn('"ios_only" = "%1$@ öffnen";', de_strings)

            # Introduce drift -> check must fail
            (ios_res / "fr.lproj/Localizable.strings").write_text('"hello" = "stale";\n', encoding="utf-8")
            with self.assertRaises(Invalid):
                ios_i18n.check(root)

    def test_overlay_placeholder_mismatch_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "ios_strings.json"
            p.write_text(
                json.dumps(
                    {
                        "schemaVersion": 1,
                        "strings": {
                            "ios_bad": {
                                "en": "Hello %1$s",
                                "de": "Hallo %1$d",
                                "fr": "Bonjour %1$s",
                                "it": "Ciao %1$s",
                            }
                        },
                    }
                ),
                encoding="utf-8",
            )
            with self.assertRaises(Invalid):
                ios_i18n.load_ios_overlay(p)


if __name__ == "__main__":
    unittest.main()
