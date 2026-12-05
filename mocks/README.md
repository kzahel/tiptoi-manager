# Pen Library — Interactive UX Wireframes & Review Studio (M2)

Interactive mobile-first wireframe prototype for reviewing the M2/M3 UX
redesign (single-pen simplicity, visual cover library, inline transfers,
install-on-connect / pen-tap requests, progressive multi-pen sync, Material 3
bottom sheets, and Light/Dark themes) before implementing Jetpack Compose in M3.

## How to open & review together

### Option 1: Open directly on your laptop
Open [`index.html`](index.html) directly in Chrome, Safari, or Firefox (no
build step or internet connection required).

### Option 2: Tap through on your phone (LAN or Tailscale)
Run a local static server from the repository root:

```sh
python3 -m http.server 8765 --directory mocks --bind 0.0.0.0
```

Then open `http://<your-machine-tailscale-ip>:8765/` on your phone. The studio
automatically adapts to a full-screen phone tap-testing mode on narrow screens
(and you can toggle **Phone Focus** on desktop too).

## Leaving feedback

1. Walk through the **8 guided user stories** in the left rail (or swipe/pick
   them in the mobile drawer).
2. Toggle live states in the **Mock State Bar** (Light/Dark theme, 1 Pen vs.
   2 Pens, Plugged In vs. Unplugged, Simulated Child Tap, EN/DE/FR/IT labels,
   Large Font).
3. Answer the quick **Design Decisions** checkboxes and add comments tagged
   with your name for any story or screen — notes save automatically in browser
   `localStorage`.
4. Click **Export Feedback** to copy or download a clean Markdown summary of
   all decisions and comments.

## Note on demo content

All book/game covers and titles in this prototype are original SVG placeholders
and demo metadata. No copyrighted publisher artwork or `.gme` files are bundled.
