"""Checks for reading the live version from the public Play listing."""

import unittest

import play_status


PAGE = ('<script>AF_initDataCallback({data:[[[["0.4.0"]]]]});</script>'
        '<div class="xg1aie">Updated on</div><div class="xg1aie">Dec 5, 2026</div>')


class PlayStatusTest(unittest.TestCase):
    def test_reads_version_and_update_date(self):
        self.assertEqual(play_status.parse_listing(PAGE), ('0.4.0', 'Dec 5, 2026'))

    def test_rejects_unrecognized_layout(self):
        with self.assertRaises(ValueError):
            play_status.parse_listing('<html>nothing here</html>')

    def test_rejects_ambiguous_versions(self):
        with self.assertRaises(ValueError):
            play_status.parse_listing(PAGE + '[[["0.4.1"]]')


if __name__ == '__main__':
    unittest.main()
