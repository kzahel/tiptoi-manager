#!/usr/bin/env python3
"""Validate the iOS App Store listing and release resources without network access."""

import argparse
import json
from pathlib import Path
import plistlib
import re
import struct
import sys
from urllib.parse import urlsplit
from xml.parsers.expat import ExpatError
import zlib

ROOT = Path(__file__).resolve().parents[1]
BUNDLE_ID = "com.graehlarts.penlibrary"
PROJECT_SPEC = Path("ios/project.yml")
LOCALES = ("en-US", "de-DE", "fr-FR", "it", "nl-NL", "ru")
LIMITS = {
    "name": 30, "subtitle": 30, "promotionalText": 170,
    "keywords": 100, "description": 4000, "whatsNew": 4000,
}
DISPLAY_SIZES = {
    "iphone-6.9": {(1320, 2868), (1290, 2796)},
    "ipad-13": {(2064, 2752), (2048, 2732)},
}
RESOURCES = Path("ios/PenLibraryApp/Resources")
ICON = RESOURCES / "Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
PRIVACY = RESOURCES / "PrivacyInfo.xcprivacy"
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
API_REASONS = {
    "NSPrivacyAccessedAPICategoryUserDefaults": {"CA92.1"},
    "NSPrivacyAccessedAPICategoryFileTimestamp": {"C617.1", "3B52.1"},
    "NSPrivacyAccessedAPICategoryDiskSpace": {"E174.1", "85F4.1"},
}


def https_url(value):
    if not isinstance(value, str) or "\\" in value or any(c.isspace() or ord(c) < 32 for c in value):
        return False
    try:
        url = urlsplit(value)
        _ = url.port
        return url.scheme == "https" and bool(url.hostname) and url.username is None
    except ValueError:
        return False


def validate_project_bundle_ids(path):
    spec = path.read_text(encoding="utf-8")
    # The project declares these as literal settings for the app and its two test targets.
    identifiers = re.findall(r"^[ \t]+PRODUCT_BUNDLE_IDENTIFIER:[ \t]*([^#\r\n]+)", spec, re.MULTILINE)
    actual = sorted(value.strip(" \t\"'") for value in identifiers)
    expected = [BUNDLE_ID, f"{BUNDLE_ID}.tests", f"{BUNDLE_ID}.uitests"]
    if actual != expected:
        raise ValueError(f"expected bundle identifiers {', '.join(expected)}")


def validate_listing(path, locale):
    listing = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(listing, dict) or listing.get("locale") != locale:
        raise ValueError(f"expected locale {locale}")
    for field, maximum in LIMITS.items():
        value = listing.get(field)
        if not isinstance(value, str) or not value.strip() or len(value) > maximum:
            raise ValueError(f"{field} must contain 1–{maximum} characters")
    if listing["name"] != "Pen Library for tiptoi":
        raise ValueError("incorrect app name")
    keywords = listing["keywords"]
    if len(keywords.encode("utf-8")) > 100:
        raise ValueError("keywords must fit Apple’s 100-byte UTF-8 limit")
    if any(len(word) < 3 or word.strip() != word for word in keywords.split(",")):
        raise ValueError("keywords must be at least three characters and comma-separated without surrounding spaces")
    for field in ("supportUrl", "marketingUrl", "privacyPolicyUrl"):
        if not https_url(listing.get(field)):
            raise ValueError(f"{field} must be a valid HTTPS URL")


def validate_review_notes(path):
    notes = path.read_text(encoding="utf-8").strip()
    if not 1 <= len(notes) <= 4000:
        raise ValueError("review notes must contain 1–4000 characters")
    for phrase in ("no login", "demo mode", "read-only", "files", "tiptoi.graehlarts.com", "ravensburger"):
        if phrase not in notes.casefold():
            raise ValueError(f"review notes must mention {phrase!r}")


def validate_privacy(path):
    try:
        manifest = plistlib.loads(path.read_bytes(), fmt=plistlib.FMT_XML)
    except (ExpatError, plistlib.InvalidFileException) as exc:
        raise ValueError("expected a valid XML privacy property list") from exc
    if not isinstance(manifest, dict) or manifest.get("NSPrivacyTracking") is not False:
        raise ValueError("NSPrivacyTracking must be false")
    for field in ("NSPrivacyTrackingDomains", "NSPrivacyCollectedDataTypes"):
        if manifest.get(field) != []:
            raise ValueError(f"{field} must be an empty array")
    entries = manifest.get("NSPrivacyAccessedAPITypes")
    if not isinstance(entries, list) or len(entries) != len(API_REASONS):
        raise ValueError("expected all three required-reason API declarations")
    declared = {}
    for entry in entries:
        if not isinstance(entry, dict):
            raise ValueError("each required-reason API declaration must be a dictionary")
        category = entry.get("NSPrivacyAccessedAPIType")
        reasons = entry.get("NSPrivacyAccessedAPITypeReasons")
        if (not isinstance(category, str) or not isinstance(reasons, list)
                or not all(isinstance(reason, str) for reason in reasons)
                or len(reasons) != len(set(reasons))):
            raise ValueError("invalid required-reason API category or reason list")
        declared[category] = set(reasons)
    if declared != API_REASONS:
        raise ValueError("required-reason API categories or reason codes do not match")


def validate_png(path, sizes):
    data = path.read_bytes()
    if not data.startswith(PNG_SIGNATURE) or len(data) < 33 or data[8:16] != b"\0\0\0\rIHDR":
        raise ValueError("expected a PNG with a valid IHDR header")
    width, height, depth, color_type, compression, filtering, interlace = struct.unpack_from(">IIBBBBB", data, 16)
    if (width, height) not in sizes:
        expected = " or ".join(f"{w}x{h}" for w, h in sorted(sizes))
        raise ValueError(f"expected {expected}, got {width}x{height}")
    if (depth, color_type, compression, filtering) != (8, 2, 0, 0) or interlace not in (0, 1):
        raise ValueError("expected 8-bit RGB (PNG24) without alpha")

    offset = len(PNG_SIGNATURE)
    has_pixels = False
    while offset + 12 <= len(data):
        length, name = struct.unpack_from(">I4s", data, offset)
        end = offset + 8 + length
        if end + 4 > len(data) or zlib.crc32(data[offset + 4:end]) != struct.unpack_from(">I", data, end)[0]:
            raise ValueError("invalid PNG chunk length or checksum")
        if name == b"tRNS":
            raise ValueError("PNG must not contain transparency (tRNS)")
        if name == b"IDAT" and length:
            has_pixels = True
        offset = end + 4
        if name == b"IEND" and length == 0 and has_pixels and offset == len(data):
            return
    raise ValueError("PNG is missing image data or a valid end marker")


def check_store(root, *, require_screenshots=False):
    store = root / "store/ios"
    expected = {f"{locale}.json" for locale in LOCALES}
    extras = {path.name for path in store.glob("*.json")} - expected
    if extras:
        raise ValueError(f"unexpected locale files: {', '.join(sorted(extras))}")
    checks = [(store / f"{locale}.json", validate_listing, locale) for locale in LOCALES]
    checks += [
        (root / PROJECT_SPEC, validate_project_bundle_ids),
        (store / "app-review-notes.txt", validate_review_notes),
        (root / PRIVACY, validate_privacy),
        (root / ICON, validate_png, {(1024, 1024)}),
    ]

    screenshots = store / "screenshots"
    sets = {}
    for path in sorted(screenshots.rglob("*")):
        if not path.is_file() or path.suffix.lower() != ".png":
            continue
        parts = path.relative_to(screenshots).parts
        if len(parts) != 3 or parts[0] not in LOCALES or parts[1] not in DISPLAY_SIZES:
            raise ValueError(f"{path.relative_to(root)}: expected screenshots/<locale>/<display>/<file>.png")
        checks.append((path, validate_png, DISPLAY_SIZES[parts[1]]))
        key = (parts[0], parts[1])
        sets[key] = sets.get(key, 0) + 1
    for locale in LOCALES:
        for display in DISPLAY_SIZES:
            count = sets.get((locale, display), 0)
            if count > 10 or (require_screenshots and count == 0):
                raise ValueError(f"{locale}/{display}: expected 1–10 screenshots, found {count}")

    for path, validate, *args in checks:
        try:
            validate(path, *args)
        except (OSError, ValueError) as exc:
            raise ValueError(f"{path.relative_to(root)}: {exc}") from exc
    return sum(sets.values())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-screenshots", action="store_true", help="Require both display sets for every locale")
    args = parser.parse_args()
    try:
        count = check_store(ROOT, require_screenshots=args.require_screenshots)
    except ValueError as exc:
        print(f"iOS store validation failed: {exc}", file=sys.stderr)
        return 1
    print(f"iOS store OK: {BUNDLE_ID}, {len(LOCALES)} locales, review notes, privacy manifest, app icon, {count} screenshots")
    return 0


if __name__ == "__main__":
    sys.exit(main())
