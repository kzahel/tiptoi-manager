#!/usr/bin/env python3
"""Sync and validate iOS Localizable.strings / Localizable.stringsdict from Android + iOS resources."""

from __future__ import annotations

import argparse
import json
import plistlib
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT / "scripts") not in sys.path:
    sys.path.insert(0, str(ROOT / "scripts"))

from localization_android import android_decode  # noqa: E402
from localization_common import Invalid, atomic_write  # noqa: E402

LOCALES = ("en", "de", "fr", "it", "nl", "ru")
ANDROID_RES_DIR = Path("android/app/src/main/res")
IOS_RESOURCES_DIR = Path("ios/PenLibraryApp/Resources")
IOS_STRINGS_JSON = IOS_RESOURCES_DIR / "ios_strings.json"

# Plurals with more than one integer placeholder must name which positional index drives the plural rule.
PLURAL_QUANTITY_INDEX = {
    "pen_tap_ambiguous": 2,
}

QUANTITIES = ("zero", "one", "two", "few", "many", "other")

# Matches %% or printf-style format specifiers supported by Apple Foundation String(format:):
# %[index$][flags][width][.precision]type. Java-only flags like `,` and `(` are explicitly rejected.
FORMAT_TOKEN_RE = re.compile(
    r"%%|%(?:(?P<index>[1-9][0-9]*)\$)?(?P<flags>[-#+ 0]*)(?P<width>[0-9]*)(?P<prec>\.[0-9]+)?(?P<type>[sdf])"
)


def android_to_apple_format(text: str) -> str:
    """Convert Android/Java format specifiers into Foundation String(format:) specifiers.

    - `%%` is preserved verbatim.
    - `%s` / `%1$s` -> `%@` / `%1$@`
    - `%d` / `%1$d` -> `%ld` / `%1$ld` (matches 64-bit Swift `Int` / `NSInteger`)
    - `%f` / `%1$.2f` -> preserved as `%f` / `%1$.2f`
    """
    out: list[str] = []
    pos = 0
    length = len(text)
    while pos < length:
        idx = text.find("%", pos)
        if idx == -1:
            out.append(text[pos:])
            break
        out.append(text[pos:idx])
        match = FORMAT_TOKEN_RE.match(text, idx)
        if match is None:
            raise Invalid(f"Unsupported format specifier near {text[idx:idx + 16]!r}")
        raw = match.group(0)
        if raw == "%%":
            out.append("%%")
        else:
            arg_idx = match.group("index")
            flags = match.group("flags") or ""
            width = match.group("width") or ""
            prec = match.group("prec") or ""
            kind = match.group("type")
            prefix = f"%{arg_idx}$" if arg_idx else "%"
            if kind == "s":
                out.append(f"{prefix}@")
            elif kind == "d":
                out.append(f"{prefix}{flags}{width}ld")
            else:  # 'f'
                out.append(f"{prefix}{flags}{width}{prec}f")
        pos = match.end()
    return "".join(out)


def extract_placeholder_signature(text: str) -> dict[str, str]:
    """Return a mapping of positional index (or sequential index) -> normalized specifier type."""
    sig: dict[str, str] = {}
    auto_idx = 0
    pos = 0
    while pos < len(text):
        idx = text.find("%", pos)
        if idx == -1:
            break
        match = FORMAT_TOKEN_RE.match(text, idx)
        if match is None:
            raise Invalid(f"Unsupported format specifier near {text[idx:idx + 16]!r}")
        raw = match.group(0)
        if raw != "%%":
            arg_idx = match.group("index")
            if arg_idx is None:
                auto_idx += 1
                key = str(auto_idx)
            else:
                key = arg_idx
            spec = f"{match.group('prec') or ''}{match.group('type')}"
            if key in sig and sig[key] != spec:
                raise Invalid(f"Inconsistent format specifier for argument {key} in {text!r}")
            sig[key] = spec
        pos = match.end()
    return sig


def escape_apple_strings(value: str) -> str:
    """Escape a decoded string for an Apple `.strings` double-quoted literal."""
    return (
        value.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\n", "\\n")
        .replace("\r", "\\r")
        .replace("\t", "\\t")
    )


def parse_android_xml(path: Path) -> tuple[dict[str, tuple[str, bool]], dict[str, dict[str, str]]]:
    """Parse Android `strings.xml` into (strings_map, plurals_map).

    `strings_map` maps key -> (decoded_text, translatable).
    `plurals_map` maps key -> {quantity: decoded_text}.
    """
    tree = ET.fromstring(path.read_text(encoding="utf-8"))
    if tree.tag != "resources":
        raise Invalid(f"Expected <resources> in {path}")
    strings: dict[str, tuple[str, bool]] = {}
    plurals: dict[str, dict[str, str]] = {}
    for elem in tree:
        if elem.tag == "string":
            name = elem.get("name", "")
            if not name or name in strings:
                raise Invalid(f"Invalid or duplicate string name {name!r} in {path}")
            if len(elem):
                raise Invalid(f"Inline XML markup unsupported for {name!r} in {path}")
            translatable = elem.get("translatable") != "false"
            strings[name] = (android_decode(elem.text or ""), translatable)
        elif elem.tag == "plurals":
            name = elem.get("name", "")
            if not name or name in plurals:
                raise Invalid(f"Invalid or duplicate plurals name {name!r} in {path}")
            items: dict[str, str] = {}
            for item in elem:
                qty = item.get("quantity")
                if item.tag != "item" or qty not in QUANTITIES or qty in items:
                    raise Invalid(f"Invalid plural item {name}/{qty} in {path}")
                if len(item):
                    raise Invalid(f"Inline XML markup unsupported for plural {name}/{qty} in {path}")
                items[qty] = android_decode(item.text or "")
            if "other" not in items:
                raise Invalid(f"Plural {name} missing 'other' quantity in {path}")
            plurals[name] = items
        else:
            raise Invalid(f"Unsupported XML element <{elem.tag}> in {path}")
    return strings, plurals


def load_ios_overlay(path: Path) -> dict[str, dict[str, str]]:
    """Load and validate `ios_strings.json`."""
    data = json.loads(path.read_text(encoding="utf-8"))
    if data.get("schemaVersion") != 1 or not isinstance(data.get("strings"), dict):
        raise Invalid(f"Invalid ios_strings.json schema in {path}")
    overlay: dict[str, dict[str, str]] = {}
    for key, translations in data["strings"].items():
        if not re.fullmatch(r"[a-z][a-z0-9_]*", key):
            raise Invalid(f"Invalid iOS string key: {key!r}")
        if not isinstance(translations, dict):
            raise Invalid(f"iOS string {key!r} must map locale -> string")
        missing = [loc for loc in LOCALES if loc not in translations]
        extra = [loc for loc in translations if loc not in LOCALES]
        if missing or extra:
            raise Invalid(f"iOS string {key!r} locale mismatch: missing={missing}, extra={extra}")
        en_text = translations["en"]
        if not isinstance(en_text, str) or not en_text.strip():
            raise Invalid(f"iOS string {key!r} has empty 'en' value")
        en_sig = extract_placeholder_signature(en_text)
        cleaned: dict[str, str] = {}
        for loc in LOCALES:
            val = translations[loc]
            if not isinstance(val, str) or not val.strip():
                raise Invalid(f"iOS string {key!r} has empty {loc!r} value")
            loc_sig = extract_placeholder_signature(val)
            if loc_sig != en_sig:
                raise Invalid(f"iOS string {key!r} ({loc}) placeholder mismatch: expected {en_sig}, got {loc_sig}")
            cleaned[loc] = val
        overlay[key] = cleaned
    return overlay


def plural_quantity_arg_index(name: str, quantities: dict[str, str]) -> int:
    """Determine which 1-based positional `%N$d` argument drives the plural rule."""
    if name in PLURAL_QUANTITY_INDEX:
        return PLURAL_QUANTITY_INDEX[name]
    int_indices: set[int] = set()
    for text in quantities.values():
        sig = extract_placeholder_signature(text)
        for idx_str, spec in sig.items():
            if spec == "d":
                int_indices.add(int(idx_str))
    if len(int_indices) == 1:
        return next(iter(int_indices))
    raise Invalid(
        f"Plural {name!r} has {len(int_indices)} integer placeholders ({sorted(int_indices)}); "
        "add an explicit entry to PLURAL_QUANTITY_INDEX."
    )


def render_localizable_strings(entries: dict[str, str]) -> str:
    """Render deterministic Apple `.strings` file content."""
    lines = [
        "/* Generated by scripts/ios_i18n.py — do not edit by hand. */",
        "",
    ]
    for key in sorted(entries):
        apple_val = android_to_apple_format(entries[key])
        lines.append(f'"{escape_apple_strings(key)}" = "{escape_apple_strings(apple_val)}";')
    lines.append("")
    return "\n".join(lines)


def render_localizable_stringsdict(plurals: dict[str, dict[str, str]], quantity_indices: dict[str, int]) -> bytes:
    """Render deterministic Apple `.stringsdict` XML plist bytes."""
    root_dict: dict[str, dict[str, object]] = {}
    for key in sorted(plurals):
        q_idx = quantity_indices[key]
        rule: dict[str, str] = {
            "NSStringFormatSpecTypeKey": "NSStringPluralRuleType",
            "NSStringFormatValueTypeKey": "ld",
        }
        for qty in QUANTITIES:
            if qty in plurals[key]:
                rule[qty] = android_to_apple_format(plurals[key][qty])
        root_dict[key] = {
            "NSStringLocalizedFormatKey": f"%{q_idx}$#@plural@",
            "plural": rule,
        }
    return plistlib.dumps(root_dict, fmt=plistlib.FMT_XML, sort_keys=True)


def build_ios_localization_files(root: Path = ROOT) -> dict[Path, bytes]:
    """Build the expected map of relative output path -> file bytes for all locales."""
    android_res = root / ANDROID_RES_DIR
    en_strings, en_plurals = parse_android_xml(android_res / "values/strings.xml")
    ios_overlay = load_ios_overlay(root / IOS_STRINGS_JSON)

    collisions = set(ios_overlay).intersection(set(en_strings) | set(en_plurals))
    if collisions:
        raise Invalid(f"iOS overlay keys collide with Android strings.xml: {sorted(collisions)}")

    quantity_indices = {
        name: plural_quantity_arg_index(name, branches)
        for name, branches in en_plurals.items()
    }

    outputs: dict[Path, bytes] = {}
    for locale in LOCALES:
        if locale == "en":
            loc_strings = {k: v for k, (v, _) in en_strings.items()}
            loc_plurals = dict(en_plurals)
        else:
            xml_path = android_res / f"values-{locale}/strings.xml"
            parsed_strings, parsed_plurals = parse_android_xml(xml_path)
            loc_strings = {}
            for k, (en_val, translatable) in en_strings.items():
                if not translatable:
                    loc_strings[k] = en_val
                else:
                    if k not in parsed_strings:
                        raise Invalid(f"Locale {locale!r} missing Android string {k!r}")
                    loc_strings[k] = parsed_strings[k][0]
            loc_plurals = {}
            for k in en_plurals:
                if k not in parsed_plurals:
                    raise Invalid(f"Locale {locale!r} missing Android plural {k!r}")
                loc_plurals[k] = parsed_plurals[k]

        for key, translations in ios_overlay.items():
            loc_strings[key] = translations[locale]

        lproj = IOS_RESOURCES_DIR / f"{locale}.lproj"
        outputs[lproj / "Localizable.strings"] = render_localizable_strings(loc_strings).encode("utf-8")
        outputs[lproj / "Localizable.stringsdict"] = render_localizable_stringsdict(loc_plurals, quantity_indices)

    return outputs


def sync(root: Path = ROOT) -> None:
    outputs = build_ios_localization_files(root)
    for rel_path, content in sorted(outputs.items()):
        dest = root / rel_path
        atomic_write(dest, content.decode("utf-8"))
    print(f"Synced {len(outputs)} iOS localization files for locales: {', '.join(LOCALES)}")


def check(root: Path = ROOT) -> None:
    expected = build_ios_localization_files(root)
    drifted: list[str] = []
    for rel_path, expected_bytes in sorted(expected.items()):
        dest = root / rel_path
        if not dest.exists():
            drifted.append(f"missing: {rel_path}")
        elif dest.read_bytes() != expected_bytes:
            drifted.append(f"out of sync: {rel_path}")
    if drifted:
        raise Invalid("iOS localization drift detected (run `python3 scripts/ios_i18n.py sync`):\n  " + "\n  ".join(drifted))
    print(f"iOS localization OK: {len(expected)} files verified across {', '.join(LOCALES)}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["sync", "check"])
    args = parser.parse_args(argv)
    try:
        if args.command == "sync":
            sync()
        else:
            check()
    except (Invalid, ValueError, OSError) as exc:
        parser.exit(1, f"ios_i18n: {exc}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
