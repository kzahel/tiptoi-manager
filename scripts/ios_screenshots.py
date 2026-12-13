#!/usr/bin/env python3
"""Capture and frame the built-in iOS demo on disposable simulators."""

import argparse
from contextlib import contextmanager
import json
import os
from pathlib import Path
import plistlib
import shutil
import signal
import struct
import subprocess
import sys
from tempfile import NamedTemporaryFile, TemporaryDirectory

from check_ios_store import BUNDLE_ID, DISPLAY_SIZES, LOCALES, ROOT, check_store, validate_png

PROJECT = ROOT / "ios/PenLibraryApp.xcodeproj"
DEVICES = {
    "iphone-6.9": ("iPhone-16-Pro-Max", 1320, 2868),
    "ipad-13": ("iPad-Pro-13-inch-M4", 2064, 2752),
}
LANGUAGES = dict(zip(LOCALES, ("en", "de", "fr", "it", "nl", "ru")))
TEST = "PenLibraryAppUITests/PenLibraryAppUITests/testCaptureAppStoreScreenshots"
FILES = ("01-connect.png", "02-library.png", "03-title.png", "04-pen.png", "05-dark.png")
CAPTIONS = {
    "en-US": ("Connect over USB", "Browse the library", "Explore each book", "See what’s on your pen", "Browse in dark mode"),
    "de-DE": ("Per USB verbinden", "Bibliothek entdecken", "Buchdetails ansehen", "Dein Stift im Überblick", "Im Dunkelmodus stöbern"),
    "fr-FR": ("Connexion par USB", "Parcourez la bibliothèque", "Découvrez chaque livre", "Le contenu de votre stylet", "Parcourez en mode sombre"),
    "it": ("Collega via USB", "Sfoglia la libreria", "Scopri ogni libro", "Cosa c’è sulla tua penna", "Sfoglia in modalità scura"),
    "nl-NL": ("Verbind via USB", "Blader door de bibliotheek", "Ontdek elk boek", "Bekijk wat er op je pen staat", "Blader in donkere modus"),
    "ru": ("Подключение по USB", "Просмотр библиотеки", "Подробнее о каждой книге", "Что записано на ручке", "Просмотр в тёмном режиме"),
}


def run(*args, capture=False, check=True, timeout=600):
    return subprocess.run(
        args, cwd=ROOT, text=True, check=check, timeout=timeout,
        stdout=subprocess.PIPE if capture else None,
    ).stdout


def simctl(*args, **options):
    return run("xcrun", "simctl", *args, **options)


def newest_runtime():
    runtimes = json.loads(simctl("list", "runtimes", "-j", capture=True))["runtimes"]
    ios = [row for row in runtimes if row["isAvailable"] and row["platform"] == "iOS"]
    if not ios:
        raise ValueError("Install an iOS Simulator runtime in Xcode first")
    return max(ios, key=lambda row: tuple(map(int, row["version"].split("."))))["identifier"]


def device_type(display):
    model = DEVICES[display][0]
    base = f"com.apple.CoreSimulator.SimDeviceType.{model}"
    types = json.loads(simctl("list", "devicetypes", "-j", capture=True))["devicetypes"]
    identifiers = {row["identifier"] for row in types}
    # Recent Xcode versions expose separate RAM configurations for the M4 iPad.
    for candidate in (base, f"{base}-8GB", f"{base}-16GB"):
        if candidate in identifiers:
            return candidate
    raise ValueError(f"Xcode does not provide the simulator device type {model}")


@contextmanager
def simulator(display, runtime):
    udid = simctl("create", f"Pen Library Capture {display}", device_type(display), runtime, capture=True).strip()
    try:
        simctl("boot", udid)
        simctl("bootstatus", udid, "-b", timeout=300)
        simctl("ui", udid, "appearance", "light")
        simctl("status_bar", udid, "override", "--time", "09:41",
               "--batteryState", "charged", "--batteryLevel", "100", "--dataNetwork", "wifi",
               "--wifiMode", "active", "--wifiBars", "3", "--cellularMode", "active", "--cellularBars", "4")
        yield udid
    finally:
        try:
            simctl("shutdown", udid, check=False, timeout=45)
        finally:
            simctl("delete", udid, timeout=45)


def build_tests(derived, udid):
    run("xcodebuild", "-quiet", "-project", PROJECT, "-scheme", "PenLibraryApp",
        "-destination", f"id={udid}", "-derivedDataPath", derived, "build-for-testing")
    products = derived / "Build/Products"
    info = products / "Debug-iphonesimulator/PenLibraryApp.app/Info.plist"
    bundle_id = plistlib.loads(info.read_bytes()).get("CFBundleIdentifier")
    if bundle_id != BUNDLE_ID:
        raise ValueError(f"Expected screenshot app {BUNDLE_ID}, got {bundle_id!r}")
    configs = list(products.glob("*.xctestrun"))
    if len(configs) != 1:
        raise ValueError("Expected exactly one generated .xctestrun file")
    return configs[0]


def capture(config, udid, locale, raw):
    raw.mkdir()
    test_config = plistlib.loads(config.read_bytes())
    configurations = test_config.get("TestConfigurations")
    if configurations:
        ui_target, = (
            target for group in configurations for target in group["TestTargets"]
            if target.get("BlueprintName") == "PenLibraryAppUITests"
        )
    else:
        ui_target = test_config["PenLibraryAppUITests"]
    ui_target.setdefault("EnvironmentVariables", {}).update({
        "TIPTOI_CAPTURE_SCREENSHOTS": "1",
        "TIPTOI_SCREENSHOT_LOCALE": LANGUAGES[locale],
        "TIPTOI_SCREENSHOT_DIR": str(raw),
    })
    # Keep the edited file beside the generated one so __TESTROOT__ still resolves.
    capture_config = config.with_name("Capture.xctestrun")
    capture_config.write_bytes(plistlib.dumps(test_config))
    try:
        run("xcodebuild", "-xctestrun", capture_config, "-destination", f"id={udid}",
            "-resultBundlePath", raw.parent / f"{raw.name}.xcresult", "-parallel-testing-enabled", "NO", f"-only-testing:{TEST}", "test-without-building", timeout=240)
    finally:
        capture_config.unlink(missing_ok=True)


def frame(raw, output, caption, display, font):
    _, width, height = DEVICES[display]
    with raw.open("rb") as image:
        header = image.read(24)
    if len(header) != 24 or struct.unpack_from(">II", header, 16) != (width, height):
        raise ValueError(f"Unexpected raw screenshot dimensions for {display}: {raw.name}")

    # Preserve the whole simulator surface, including the status bar and Home indicator.
    screen_height = round(height * 0.85)
    top = round(height * 0.125)
    size = round(width * 0.046)
    run(
        "magick", "-limit", "thread", "2", "-size", f"{width}x{height}", "xc:#dcefe7",
        "(", raw, "-resize", f"x{screen_height}", "-bordercolor", "#24564a", "-border", "3", ")",
        "-gravity", "north", "-geometry", f"+0+{top}", "-composite",
        "-font", font, "-pointsize", str(size), "-fill", "#123e35",
        "-gravity", "north", "-annotate", f"+0+{round(height * 0.048)}", caption,
        "-colorspace", "sRGB", "-alpha", "off", "-depth", "8", "-strip", f"PNG24:{output}",
    )
    validate_png(output, DISPLAY_SIZES[display])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--locale", choices=LOCALES, action="append", help="Repeat to capture a subset of locales")
    parser.add_argument("--display", choices=DEVICES, action="append", help="Repeat to capture a subset of display sizes")
    parser.add_argument("--runtime", help="CoreSimulator runtime identifier (default: newest installed iOS runtime)")
    parser.add_argument("--font", default="/System/Library/Fonts/HelveticaNeue.ttc", help="Caption font file")
    args = parser.parse_args()
    if not PROJECT.is_dir():
        parser.error("Generate the Xcode project with xcodegen first")
    if not Path(args.font).is_file():
        parser.error("Caption font file does not exist")

    locales = dict.fromkeys(args.locale or LOCALES)
    displays = dict.fromkeys(args.display or DEVICES)
    destination = ROOT / "store/ios/screenshots"
    runtime = args.runtime or newest_runtime()

    with TemporaryDirectory(prefix="pen-library-store-", dir="/tmp") as folder:
        work = Path(folder)
        config = None
        for display in displays:
            with simulator(display, runtime) as udid:
                if config is None:
                    config = build_tests(work / "DerivedData", udid)
                for locale in locales:
                    print(f"Capturing {locale}/{display}", flush=True)
                    raw = work / f"{locale}-{display}"
                    capture(config, udid, locale, raw)
                    framed = work / "framed" / locale / display
                    framed.mkdir(parents=True)
                    for filename, caption in zip(FILES, CAPTIONS[locale], strict=True):
                        frame(raw / filename, framed / filename, caption, display, args.font)

        for display in displays:
            for locale in locales:
                output = destination / locale / display
                output.mkdir(parents=True, exist_ok=True)
                for filename in FILES:
                    source = work / "framed" / locale / display / filename
                    with NamedTemporaryFile(dir=output, prefix=".capture-", delete=False) as temporary:
                        staged = Path(temporary.name)
                    try:
                        shutil.copyfile(source, staged)
                        staged.chmod(0o644)
                        os.replace(staged, output / filename)
                    finally:
                        staged.unlink(missing_ok=True)

    count = check_store(ROOT, require_screenshots=len(locales) == len(LOCALES) and len(displays) == len(DEVICES))
    print(f"Validated {count} App Store screenshots")


def terminate(signum, frame):
    raise KeyboardInterrupt


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, terminate)
    try:
        main()
    except (ValueError, OSError, subprocess.SubprocessError, KeyboardInterrupt) as exc:
        print(f"Screenshot capture stopped: {exc or 'interrupted'}", file=sys.stderr)
        sys.exit(1)
