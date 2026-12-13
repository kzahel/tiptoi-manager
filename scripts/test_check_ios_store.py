import copy
import json
from pathlib import Path
import plistlib
import shutil
import struct
import tempfile
import unittest
import zlib

from check_ios_store import (
    BUNDLE_ID, DISPLAY_SIZES, ICON, LIMITS, LOCALES, PNG_SIGNATURE, PRIVACY, PROJECT_SPEC, ROOT,
    check_store, validate_listing, validate_png, validate_privacy, validate_project_bundle_ids, validate_review_notes,
)


def chunk(name, payload):
    return struct.pack(">I", len(payload)) + name + payload + struct.pack(">I", zlib.crc32(name + payload))


def png(size, *, depth=8, color=2, transparency=False):
    width, height = size
    header = chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, depth, color, 0, 0, 0))
    stride = width * {0: 1, 2: 3, 6: 4}[color] * depth // 8
    pixels = chunk(b"IDAT", zlib.compress(bytes((stride + 1) * height)))
    transparent = chunk(b"tRNS", bytes(6)) if transparency else b""
    return PNG_SIGNATURE + header + transparent + pixels + chunk(b"IEND", b"")


class IOSStoreValidationTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.path = self.root / "fixture"
        self.listing = json.loads((ROOT / "store/ios/en-US.json").read_text())
        self.manifest = plistlib.loads((ROOT / PRIVACY).read_bytes())

    def write_listing(self, **overrides):
        self.path.write_text(json.dumps(self.listing | overrides), encoding="utf-8")

    def test_listing_limits_including_unicode(self):
        for field, maximum in LIMITS.items():
            if field in {"name", "keywords"}:
                continue  # The fixed name and UTF-8 keyword limit have separate checks.
            with self.subTest(field=field):
                self.write_listing(**{field: "ё" * maximum})
                validate_listing(self.path, "en-US")
                self.write_listing(**{field: "ё" * (maximum + 1)})
                with self.assertRaisesRegex(ValueError, field):
                    validate_listing(self.path, "en-US")
        self.write_listing(name="x" * 31)
        with self.assertRaisesRegex(ValueError, "name"):
            validate_listing(self.path, "en-US")

    def test_keyword_byte_limit_including_unicode(self):
        for keywords in ("x" * 100, "ё" * 50):
            self.write_listing(keywords=keywords)
            validate_listing(self.path, "en-US")
            self.write_listing(keywords=keywords + "x")
            with self.assertRaisesRegex(ValueError, "keywords"):
                validate_listing(self.path, "en-US")

    def test_listing_rejects_wrong_locale_name_blank_fields_and_bad_keywords(self):
        for overrides in (
            {"locale": "en"}, {"name": "Other app"}, {"subtitle": 1}, {"description": "  "},
            {"keywords": "book, audio"}, {"keywords": "book,,audio"}, {"keywords": "book,audio,"}, {"keywords": "USB,au"},
        ):
            with self.subTest(overrides=overrides):
                self.write_listing(**overrides)
                with self.assertRaises(ValueError):
                    validate_listing(self.path, "en-US")

    def test_listing_rejects_invalid_urls(self):
        for field in ("privacyPolicyUrl", "marketingUrl", "supportUrl"):
            for url in ("http://example.test/", "https:///help", "https://user@example.test/",
                        "https://example.test/a b", "https://example.test:bad/", None):
                with self.subTest(field=field, url=url):
                    self.write_listing(**{field: url})
                    with self.assertRaisesRegex(ValueError, field):
                        validate_listing(self.path, "en-US")

    def test_review_notes_require_content_and_fit_limit(self):
        notes = (ROOT / "store/ios/app-review-notes.txt").read_text().strip()
        for value in ("", notes + "x" * 4000, notes.replace("Demo mode", "Sample library")):
            with self.subTest(length=len(value)):
                self.path.write_text(value, encoding="utf-8")
                with self.assertRaises(ValueError):
                    validate_review_notes(self.path)

    def test_manifest_rejects_tracking_collection_wrong_categories_and_missing_codes(self):
        for field, value in (
            ("NSPrivacyTracking", True), ("NSPrivacyTracking", 0),
            ("NSPrivacyTrackingDomains", ["example.test"]), ("NSPrivacyCollectedDataTypes", [{}]),
            ("NSPrivacyAccessedAPITypes", []),
        ):
            with self.subTest(field=field, value=value):
                self.path.write_bytes(plistlib.dumps(self.manifest | {field: value}))
                with self.assertRaises(ValueError):
                    validate_privacy(self.path)

        for index, entry in enumerate(self.manifest["NSPrivacyAccessedAPITypes"]):
            for reason in entry["NSPrivacyAccessedAPITypeReasons"]:
                with self.subTest(reason=reason):
                    modified = copy.deepcopy(self.manifest)
                    modified["NSPrivacyAccessedAPITypes"][index]["NSPrivacyAccessedAPITypeReasons"].remove(reason)
                    self.path.write_bytes(plistlib.dumps(modified))
                    with self.assertRaisesRegex(ValueError, "reason codes"):
                        validate_privacy(self.path)

        self.path.write_bytes(plistlib.dumps(self.manifest, fmt=plistlib.FMT_BINARY))
        with self.assertRaisesRegex(ValueError, "valid XML"):
            validate_privacy(self.path)

    def test_png_accepts_every_store_size(self):
        for sizes in [*DISPLAY_SIZES.values(), {(1024, 1024)}]:
            for size in sizes:
                with self.subTest(size=size):
                    self.path.write_bytes(png(size))
                    validate_png(self.path, sizes)

    def test_png_rejects_wrong_size_depth_color_alpha_and_corruption(self):
        size = (12, 16)
        good = png(size)
        for content in (
            png((16, 12)), png(size, depth=16), png(size, color=6), png(size, color=0),
            png(size, transparency=True), good[:33], good[:-1], good[:-1] + b"\x00", b"not a png",
        ):
            with self.subTest(content=content[:29]):
                self.path.write_bytes(content)
                with self.assertRaises(ValueError):
                    validate_png(self.path, {size})

    def test_project_rejects_incorrect_app_and_test_bundle_ids(self):
        spec = (ROOT / PROJECT_SPEC).read_text(encoding="utf-8")
        for suffix in ("", ".tests", ".uitests"):
            with self.subTest(suffix=suffix):
                changed = spec.replace(
                    f"PRODUCT_BUNDLE_IDENTIFIER: {BUNDLE_ID}{suffix}\n",
                    f"PRODUCT_BUNDLE_IDENTIFIER: com.example.other{suffix}\n",
                )
                self.path.write_text(changed, encoding="utf-8")
                with self.assertRaisesRegex(ValueError, "bundle identifiers"):
                    validate_project_bundle_ids(self.path)

    def test_repository_and_screenshot_tree(self):
        self.assertGreaterEqual(check_store(ROOT), 0)
        store = self.root / "store/ios"
        store.mkdir(parents=True)
        for name in ("app-review-notes.txt", *(f"{locale}.json" for locale in LOCALES)):
            shutil.copy(ROOT / "store/ios" / name, store)
        for path in (PROJECT_SPEC, PRIVACY, ICON):
            (self.root / path).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(ROOT / path, self.root / path)
        self.assertEqual(check_store(self.root), 0)
        with self.assertRaisesRegex(ValueError, "found 0"):
            check_store(self.root, require_screenshots=True)

        extra = store / "en-GB.json"
        extra.touch()
        with self.assertRaisesRegex(ValueError, "unexpected locale"):
            check_store(self.root)
        extra.unlink()

        screenshot = store / "screenshots/fr-FR/iphone-6.9/01-connect.png"
        screenshot.parent.mkdir(parents=True)
        screenshot.write_bytes(png((1290, 2796)))
        self.assertEqual(check_store(self.root), 1)
        screenshot.write_bytes(png((2048, 2732)))
        with self.assertRaisesRegex(ValueError, "01-connect.png.*got 2048x2732"):
            check_store(self.root)
        screenshot.rename(screenshot.parents[1] / screenshot.name)
        with self.assertRaisesRegex(ValueError, "expected screenshots/<locale>"):
            check_store(self.root)


if __name__ == "__main__":
    unittest.main()
