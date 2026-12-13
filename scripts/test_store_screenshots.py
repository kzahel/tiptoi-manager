#!/usr/bin/env python3
"""Offline checks for the Play screenshot walk: labels, captions and the safety guard."""

from pathlib import Path
import sys
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_store  # noqa: E402
import store_screenshots as shots  # noqa: E402


class StoreScreenshotTests(unittest.TestCase):
    def test_every_play_locale_and_review_locales_have_captions_for_each_scene(self):
        self.assertTrue(set(check_store.LOCALES) <= set(shots.LOCALES))
        for locale, folder in (('it-IT', 'values-it'), ('nl-NL', 'values-nl'), ('ru-RU', 'values-ru')):
            self.assertEqual(folder, shots.LOCALES[locale]['resources'], locale)
        for locale, config in shots.LOCALES.items():
            # Captions name the catalogs the app actually offers, not only the German one.
            self.assertNotRegex(config['captions'][1][1].lower(), r'german|allemand|tedesco', locale)
        for locale, config in shots.LOCALES.items():
            self.assertEqual(len(config['captions']), len(shots.SCENES), locale)
            for heading, supporting in config['captions']:
                self.assertTrue(heading.strip() and supporting.strip(), locale)
        self.assertTrue(all(screen in shots.SCREENS for _, screen, _ in shots.SCENES))
        self.assertEqual(5, len(shots.SCENES))

    def test_walk_labels_resolve_from_each_locales_own_resources(self):
        english = shots.labels('en-US')
        self.assertEqual('Library', english['app_tab_library'])
        self.assertEqual('Put on pen (', english['lib_put_on_pen_1_s'].split('%')[0])
        for locale in shots.LOCALES:
            values = shots.labels(locale)
            self.assertEqual(set(shots.LABELS), set(values), locale)
            self.assertTrue(all(value.strip() for value in values.values()), locale)
            if locale != 'en-US':
                # Tab names are translated, so a missing resource would show up as English here.
                self.assertNotEqual(english['app_tab_library'], values['app_tab_library'], locale)
        self.assertEqual('Altro', shots.labels('it-IT')['app_tab_more'])

        # The step label repeats the button label. Compose can expose the clickable
        # wrapper and its text as separate accessibility nodes.
        device = shots.Device('emulator-5554', shots.PACKAGE, 'en-US')
        tree = ET.fromstring("""
            <hierarchy>
              <node text="Allow access" clickable="false" />
              <node clickable="true" bounds="[0,100][100,150]">
                <node text="Allow access" clickable="false" />
              </node>
            </hierarchy>
        """)
        with patch.object(device, 'nodes', return_value=list(tree.iter('node'))):
            button = device.find('connect_allow_access', clickable=True)
        self.assertEqual((50, 125), device.center(button))

    def test_android_string_escapes_are_decoded(self):
        self.assertEqual('It\'s "ok"\n…', shots._unescape('"It\\\'s \\"ok\\"\\n\\u2026"'))
        self.assertEqual('100%', shots._unescape('100%'))

    def test_only_emulators_are_accepted(self):
        with self.assertRaises(ValueError):
            shots.Device('R5CX1234', shots.PACKAGE, 'en-US')


if __name__ == '__main__':
    unittest.main()
