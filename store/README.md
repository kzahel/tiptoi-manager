# Google Play listing

**Pen Library for tiptoi** is a free, independent Android utility for adults
managing family reading pens. The listing is available in English, German and
French. The app interface speaks English, German, French, Italian, Dutch and
Russian. Book catalogs and audio are available in German, French, Dutch,
Italian and Russian; a book's audio language can be switched per title, and
cross-language files are adapted on the phone during install ([D22](../docs/decisions.md)).

Each locale contains its Play text, a 1024 × 500 feature graphic, and five
1080 × 1920 phone images of the Jetpack Compose app in display order:

1. The guided USB connection's Allow access step on a fresh install.
2. The Library cover grid with the public demo titles.
3. Title Details with the one-tap **Put on pen** action.
4. Pen Home for the demo's Home pen: storage, waiting title and installed titles.
5. The Library in the Dark theme.

The screenshots are actual app views placed below localized captions. The demo
views are visibly labeled, and the title image shows the action before
copying starts (the demo is read-only, so nothing is ever written). No
household data or publisher covers appear. The feature graphics reuse the
original illustrated artwork documented in [art](../art/README.md).
The shared 512 × 512 Farm USB icon pairs the orange pen with a farm scene
and a USB badge.

Check exports with `python3 scripts/check_store.py`. Capture with Android 13+
on a dedicated disposable emulator with no pen or private data, using Android
platform-tools and ImageMagick. `scripts/store_screenshots.py` refuses
non-emulator serials. It clears the app's data, sets the app locale, enters
the demo through More › Demo mode, switches the in-app theme to Dark and back
to System, and uses the System UI demo status bar. It taps controls by the
text of the app's own string resources. Clearing app data gives each
capture the new-install default, Transfer only.

```sh
adb -s emulator-SERIAL shell wm size 1080x1920
adb -s emulator-SERIAL shell wm density 360
adb -s emulator-SERIAL install android/app/build/outputs/apk/release/app-release.apk
python3 scripts/store_screenshots.py --serial emulator-SERIAL --locale de-DE
python3 scripts/store_screenshots.py --serial emulator-SERIAL --locale en-US
python3 scripts/store_screenshots.py --serial emulator-SERIAL --locale fr-FR
```

Optional `--font` and `--bold-font` override the DejaVu Sans caption fonts;
captions shrink to fit 1000 px. Use `--output` to inspect new exports outside
the tracked listing, and `--package io.github.kzahel.tiptoimanager.debug` for a
debug build. `--tour .local/m3-tour` keeps every raw screen (Connect Allow
step, Pen Home, Library grid and list, Title Details, More) in Light and Dark,
and `--font-scale 1.5` adds a large-font walk. `it-IT`, `nl-NL` and `ru-RU`
captions exist for visual review; there are no Italian, Dutch or Russian Play
listings yet, so pass `--output` (an untracked folder) or `--skip-store` for
them. CI attaches the
checked-in listing and fresh German QA screenshots to the candidate.

After reviewing and committing an update, push the tags documented in the
[Play publication runbook](../docs/topics/play-publication.md). CI uploads the
checked-in metadata, feature graphics and phone screenshots directly to Play.

[Support](https://kzahel.github.io/tiptoi-manager/de/) · [Privacy](https://kzahel.github.io/tiptoi-manager/privacy/)
