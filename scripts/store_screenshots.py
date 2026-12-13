#!/usr/bin/env python3
"""Capture and frame real, localized Play screenshots of the Compose app on a disposable emulator.

The tool drives the 3-tab Compose UI (Pen, Library, More) through the accessibility tree with
labels read from the app's own string resources, so no translation is duplicated here. It clears
the app's data first, shows the guided connection screen of a fresh install, and otherwise uses
only the read-only public demo library (More → Demo mode). No pen, household data or publisher
media is involved. Use only a dedicated, disposable emulator: it changes the app locale, theme,
optionally the system font scale, and the System UI demo status bar.
"""

import argparse
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
RES = ROOT / 'android' / 'app' / 'src' / 'main' / 'res'
PACKAGE = 'io.github.kzahel.tiptoimanager'
MAGICK = shutil.which('magick')
COMPOSE = [MAGICK] if MAGICK else ['convert']
IDENTIFY = [MAGICK, 'identify'] if MAGICK else ['identify']
SIZE = (1080, 1920)

# Play scenes in display order: (file stem, raw screen, theme).
SCENES = (
    ('01-connect', 'connect-allow', 'light'),
    ('02-library', 'library-grid', 'light'),
    ('03-title', 'title-detail', 'light'),
    ('04-pen', 'pen-home', 'light'),
    ('05-dark', 'library-grid', 'dark'),
)
# Raw screens a walk produces; the visual-review tour keeps all of them.
SCREENS = ('connect-allow', 'pen-home', 'library-grid', 'library-list', 'title-detail', 'more')

LOCALES = {
    'en-US': {
        'resources': 'values',
        'captions': (
            ('Connect your pen by USB', 'The guide shows the one button to tap'),
            ('Find the right book', 'Browse covers or search across 5 catalogs'),
            ('Put a book on the pen', 'One tap downloads, verifies and installs it'),
            ('See what is on your pen', 'Free space and installed titles at a glance'),
            ('Light or dark', 'Follows your phone or your own choice'),
        ),
    },
    'de-DE': {
        'resources': 'values-de',
        'captions': (
            ('Stift per USB verbinden', 'Die Anleitung zeigt, was zu tippen ist'),
            ('Das passende Buch finden', 'Cover ansehen oder im Katalog suchen'),
            ('Buch auf den Stift laden', 'Ein Tipp lädt, prüft und installiert es'),
            ('Alles auf dem Stift im Blick', 'Freier Platz und installierte Titel'),
            ('Hell oder dunkel', 'Wie das Handy oder nach eigener Wahl'),
        ),
    },
    'fr-FR': {
        'resources': 'values-fr',
        'captions': (
            ('Branchez le stylet en USB', 'Le guide montre le bouton à toucher'),
            ('Trouvez le bon livre', 'Couvertures et 5 catalogues de livres'),
            ('Un livre sur le stylet', 'Téléchargé, vérifié et installé en un geste'),
            ('Votre stylet d’un coup d’œil', 'Espace libre et titres installés'),
            ('Clair ou sombre', 'Comme le téléphone ou selon votre choix'),
        ),
    },
    'it-IT': {
        'resources': 'values-it',
        'captions': (
            ('Collega la penna via USB', 'La guida indica il pulsante da toccare'),
            ('Trova il libro giusto', 'Copertine e 5 cataloghi di libri'),
            ('Un libro sulla penna', 'Scaricato, verificato e installato con un tocco'),
            ('La penna a colpo d’occhio', 'Spazio libero e titoli installati'),
            ('Chiaro o scuro', 'Come il telefono o a tua scelta'),
        ),
    },
    'nl-NL': {
        'resources': 'values-nl',
        'captions': (
            ('Verbind je pen via USB', 'De gids toont op welke knop je tikt'),
            ('Vind het juiste boek', 'Covers bekijken of zoeken in 5 catalogi'),
            ('Een boek op de pen zetten', 'Eén tik downloadt, controleert en installeert'),
            ('Zie wat er op je pen staat', 'Vrije ruimte en geïnstalleerde titels'),
            ('Licht of donker', 'Zoals je telefoon of naar eigen keuze'),
        ),
    },
    'ru-RU': {
        'resources': 'values-ru',
        'captions': (
            ('Подключите ручку по USB', 'Подсказка покажет, какую кнопку нажать'),
            ('Найдите нужную книгу', 'Обложки и поиск по 5 каталогам книг'),
            ('Книга на ручке', 'Одно касание: загрузка, проверка, установка'),
            ('Всё о ручке с первого взгляда', 'Свободное место и установленные книги'),
            ('Светлая или тёмная', 'Как на телефоне или на ваш выбор'),
        ),
    },
}

# String resources whose text the walk taps or waits for.
LABELS = ('ui_connect_your_pen', 'pen_is_plugged_in', 'connect_allow_access', 'app_tab_pen', 'app_tab_library',
          'app_tab_more', 'more_demo_mode', 'more_section_auto', 'more_theme_light', 'more_theme_dark',
          'more_theme_system', 'demo_music', 'demo_home', 'lib_list_view', 'lib_grid_view', 'lib_put_on_pen_1_s',
          'ui_demo_banner', 'ui_exit_demo')


def _unescape(value):
    value = value.strip()
    if len(value) >= 2 and value[0] == value[-1] == '"':
        value = value[1:-1]
    return re.sub(r'\\(u[0-9a-fA-F]{4}|.)',
                  lambda m: chr(int(m.group(1)[1:], 16)) if m.group(1)[0] == 'u' and len(m.group(1)) == 5
                  else {'n': '\n', 't': '\t'}.get(m.group(1), m.group(1)), value)


def strings(folder):
    """Plain strings from one `res/values*/strings.xml`, unescaped (format placeholders kept)."""
    tree = ET.parse(RES / folder / 'strings.xml')
    return {node.get('name'): _unescape(''.join(node.itertext())) for node in tree.getroot().iter('string')}


def labels(locale):
    base = strings('values')
    localized = strings(LOCALES[locale]['resources'])
    missing = [name for name in LABELS if name not in base]
    if missing:
        raise RuntimeError(f'Unknown string resources: {missing}')
    return {name: localized.get(name, base[name]) for name in LABELS}


def fit(text, font, size, width, minimum):
    """Largest point size (down to [minimum]) at which [text] renders within [width] pixels."""
    while size > minimum:
        measured = subprocess.run([*COMPOSE, '-font', font, '-pointsize', str(size), f'label:{text}',
                                   '-format', '%w', 'info:'], check=True, capture_output=True, text=True).stdout
        if int(measured) <= width:
            break
        size -= 2
    return size


def frame(raw, destination, caption, font, bold_font):
    heading, supporting = caption
    subprocess.run([
        *COMPOSE, '-size', '1080x1920', 'xc:#dcefe7',
        '-font', bold_font, '-fill', '#123e35', '-pointsize', str(fit(heading, bold_font, 63, 1000, 45)),
        '-gravity', 'north', '-annotate', '+0+87', heading,
        '-font', font, '-fill', '#24564a', '-pointsize', str(fit(supporting, font, 33, 1000, 25)),
        '-annotate', '+0+171', supporting,
        '(', str(raw), '-resize', '870x', '-bordercolor', '#ffffff', '-border', '6', ')',
        '-gravity', 'north', '-geometry', '+0+272', '-composite',
        f'PNG24:{destination}',
    ], check=True)


class Device:
    def __init__(self, serial, package, locale):
        if not serial.startswith('emulator-'):
            raise ValueError('Store captures require an explicitly selected disposable emulator')
        self.serial = serial
        self.package = package
        self.locale = locale
        self.text = labels(locale)
        self.dump = '/sdcard/pen-library-store-ui.xml'

    def adb(self, *args):
        return subprocess.run(['adb', '-s', self.serial, *args], check=True, capture_output=True).stdout

    def nodes(self):
        # A dump while the window is changing can fail or return no tree. Clear the prior file so
        # a failed dump cannot supply stale coordinates.
        self.adb('shell', 'rm', '-f', self.dump)
        self.adb('shell', 'uiautomator', 'dump', self.dump)
        return list(ET.fromstring(self.adb('exec-out', 'cat', self.dump)).iter('node'))

    @staticmethod
    def matches(value, label, prefix):
        if prefix:
            return value.startswith(label)
        # Compose merges a row's texts as "Title, subtitle" (or newline-separated).
        return value == label or value.startswith(label + ', ') or value.startswith(label + '\n')

    def find(self, name, prefix=False, attempts=10, required=True, clickable=False):
        label = self.text[name].split('%')[0] if prefix else self.text[name]
        last_error = None
        for _ in range(attempts):
            try:
                nodes = self.nodes()
            except (subprocess.CalledProcessError, ET.ParseError) as error:
                last_error = error
                time.sleep(0.5)
                continue
            last_error = None
            for node in nodes:
                if clickable and node.get('clickable') != 'true':
                    continue
                # An unmerged Compose button can expose its label on a child TextView.
                candidates = node.iter('node') if clickable else (node,)
                if any(self.matches(candidate.get(key, ''), label, prefix)
                       for candidate in candidates for key in ('text', 'content-desc')):
                    return node
            time.sleep(0.5)
        if required:
            raise RuntimeError(f'{self.locale}: control missing: {name} ({label!r})') from last_error
        return None

    @staticmethod
    def center(node):
        x1, y1, x2, y2 = map(int, re.findall(r'\d+', node.get('bounds')))
        return (x1 + x2) // 2, (y1 + y2) // 2

    def tap(self, name, prefix=False):
        x, y = self.center(self.find(name, prefix))
        self.adb('shell', 'input', 'tap', str(x), str(y))
        time.sleep(0.6)

    def key(self, code):
        self.adb('shell', 'input', 'keyevent', code)
        time.sleep(0.6)

    def scroll_to(self, name, clickable=False):
        """Swipes the content up until [name] is on screen above the navigation bar."""
        for _ in range(12):
            node = self.find(name, attempts=2, required=False, clickable=clickable)
            if node is not None and self.center(node)[1] < SIZE[1] * 0.85:
                return node
            self.adb('shell', 'input', 'swipe', '540', '1350', '540', '750', '300')
            time.sleep(0.5)
        raise RuntimeError(f'{self.locale}: could not scroll to {name}')

    def scroll_top(self):
        for _ in range(4):
            self.adb('shell', 'input', 'swipe', '540', '600', '540', '1500', '200')
        time.sleep(0.5)

    def tap_scrolled(self, name):
        x, y = self.center(self.scroll_to(name))
        self.adb('shell', 'input', 'tap', str(x), str(y))
        time.sleep(0.6)

    def screenshot(self, destination):
        destination.write_bytes(self.adb('exec-out', 'screencap', '-p'))
        info = subprocess.check_output([*IDENTIFY, '-format', '%wx%h', str(destination)])
        if info != f'{SIZE[0]}x{SIZE[1]}'.encode():
            raise RuntimeError('Set the disposable emulator to 1080x1920 (wm size) before capture')

    # -- setup ----------------------------------------------------------------------------------

    def status_bar_demo(self, enabled):
        """A clean, fixed System UI status bar (clock 12:00, full battery, no notifications)."""
        def broadcast(*extra):
            self.adb('shell', 'am', 'broadcast', '-a', 'com.android.systemui.demo', *extra)
        if enabled:
            self.adb('shell', 'settings', 'put', 'global', 'sysui_demo_allowed', '1')
            broadcast('-e', 'command', 'enter')
            broadcast('-e', 'command', 'clock', '-e', 'hhmm', '1200')
            broadcast('-e', 'command', 'battery', '-e', 'level', '100', '-e', 'plugged', 'false')
            broadcast('-e', 'command', 'network', '-e', 'wifi', 'show', '-e', 'level', '4')
            broadcast('-e', 'command', 'notifications', '-e', 'visible', 'false')
        else:
            broadcast('-e', 'command', 'exit')

    def font_scale(self, scale):
        self.adb('shell', 'settings', 'put', 'system', 'font_scale', str(scale))
        time.sleep(3)  # System UI and the app apply the configuration change asynchronously.

    def launch(self, clear):
        self.adb('shell', 'am', 'force-stop', self.package)
        if clear:
            # Fresh install state on the disposable emulator: no pens, default settings.
            if self.adb('shell', 'pm', 'clear', self.package).strip() != b'Success':
                raise RuntimeError(f'{self.locale}: could not clear app data before capture')
        self.adb('shell', 'cmd', 'locale', 'set-app-locales', self.package, '--user', '0', '--locales', self.locale)
        self.adb('shell', 'am', 'start', '-W', '-n', f'{self.package}/{PACKAGE}.MainActivity')
        time.sleep(1.5)

    # -- walk -----------------------------------------------------------------------------------

    def set_theme(self, theme):
        self.tap('app_tab_more')
        self.scroll_top()
        self.tap_scrolled({'light': 'more_theme_light', 'dark': 'more_theme_dark', 'system': 'more_theme_system'}[theme])

    def set_demo(self, enabled):
        if enabled == (self.find('ui_exit_demo', attempts=1, required=False) is not None):
            return
        if not enabled:
            self.tap('ui_exit_demo')
            return
        self.tap('app_tab_more')
        self.scroll_top()
        self.tap_scrolled('more_demo_mode')
        self.find('ui_exit_demo')

    def walk(self, folder, theme):
        """Captures every screen in [SCREENS] into [folder] in the given in-app [theme]."""
        folder.mkdir(parents=True, exist_ok=True)
        shots = {}

        def save(name, demo=True):
            if demo:
                self.find('ui_demo_banner')
            target = folder / f'{name}.png'
            self.screenshot(target)
            shots[name] = target
            print(target, flush=True)

        self.set_demo(False)
        self.set_theme(theme)
        # A fresh install has no pen: the welcome card opens the guided connection.
        self.tap('app_tab_pen')
        self.tap('ui_connect_your_pen')
        self.tap_scrolled('pen_is_plugged_in')
        if self.find('connect_allow_access', attempts=2, required=False, clickable=True) is None:
            self.scroll_to('connect_allow_access', clickable=True)
        save('connect-allow', demo=False)
        self.key('KEYCODE_BACK')

        self.set_demo(True)
        # Titles sort by their localized name, so the sample music book may be below the fold.
        self.tap('app_tab_library')
        self.find('lib_list_view')
        save('library-grid')
        self.tap('lib_list_view')
        self.find('lib_grid_view')
        save('library-list')
        self.tap('lib_grid_view')
        self.tap_scrolled('demo_music')
        self.find('lib_put_on_pen_1_s', prefix=True)
        save('title-detail')
        self.key('KEYCODE_BACK')

        self.tap('app_tab_pen')
        self.find('demo_home')
        save('pen-home')
        self.tap('app_tab_more')
        self.scroll_top()
        # The top section; lower ones can be below the fold (and absent from the tree) at large font.
        self.find('more_section_auto')
        save('more')
        self.set_demo(False)
        return shots

    def restore(self):
        self.set_demo(False)
        self.set_theme('system')
        self.key('KEYCODE_HOME')

    def reset_locale(self):
        """Back to the device language, so later tests on this emulator see the default locale."""
        self.adb('shell', 'cmd', 'locale', 'set-app-locales', self.package, '--user', '0', '--locales', "''")


def capture(args):
    device = Device(args.serial, args.package, args.locale)
    config = LOCALES[args.locale]
    store = None if args.skip_store else args.output / args.locale / 'phone'
    tracked = args.output.resolve() == (ROOT / 'store').resolve()
    if store is not None and tracked and not (store.parent / 'listing.json').exists():
        # Only Play listing locales belong in the tracked store (check_store.LOCALES).
        raise RuntimeError(f'{store.parent} has no Play listing; pass --output for an untracked export or --skip-store')
    themes = ['light', 'dark'] if (store is not None or args.dark) else ['light']
    with tempfile.TemporaryDirectory() as temp:
        raw_root = args.tour / args.locale if args.tour else Path(temp)
        device.status_bar_demo(True)
        try:
            device.launch(clear=True)
            shots = {theme: device.walk(raw_root / theme, theme) for theme in themes}
            if args.font_scale:
                device.font_scale(args.font_scale)
                device.status_bar_demo(True)  # A configuration change can leave the System UI demo.
                device.launch(clear=False)
                device.walk(raw_root / f'light-font{args.font_scale:g}', 'light')
            device.restore()
        finally:
            device.reset_locale()
            if args.font_scale:
                device.font_scale(1.0)
            device.status_bar_demo(False)
            device.adb('shell', 'rm', '-f', device.dump)
        if store is None:
            return
        # Render the entire set before replacing any of the previous exports.
        store.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=store.parent) as staged:
            staged = Path(staged)
            for (stem, screen, theme), caption in zip(SCENES, config['captions']):
                frame(shots[theme][screen], staged / f'{stem}.png', caption, args.font, args.bold_font)
            store.mkdir(exist_ok=True)
            for target in sorted(staged.glob('*.png')):
                destination = store / target.name
                target.replace(destination)
                print(destination, flush=True)
            current = {f'{stem}.png' for stem, _, _ in SCENES}
            for stale in store.glob('[0-9][0-9]-*.png'):
                if stale.name not in current:
                    stale.unlink()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--serial', required=True, help='A disposable emulator, e.g. emulator-5554')
    parser.add_argument('--locale', choices=LOCALES, required=True)
    parser.add_argument('--package', default=PACKAGE, help='Installed app ID (the debug build is PACKAGE.debug)')
    parser.add_argument('--output', type=Path, default=ROOT / 'store',
                        help='Root containing the per-locale export directories')
    parser.add_argument('--skip-store', action='store_true', help='Only walk (and with --tour keep) raw screens')
    parser.add_argument('--tour', type=Path, help='Also keep every raw screen here, e.g. .local/m3-tour')
    parser.add_argument('--dark', action='store_true', help='Walk the Dark theme too (always on for store exports)')
    parser.add_argument('--font-scale', type=float, help='Also walk Light at this system font scale, e.g. 1.5')
    parser.add_argument('--font', default='DejaVu-Sans')
    parser.add_argument('--bold-font', default='DejaVu-Sans-Bold')
    capture(parser.parse_args())
