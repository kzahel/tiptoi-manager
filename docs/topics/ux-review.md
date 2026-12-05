# UI/UX review: gaps and ideas

Status: collecting findings and validating interactive wireframes in
[`mocks/index.html`](../../mocks/index.html) (M2). Nothing here is a committed
implementation yet. The goal is a simple, clean single-pen experience that still
leaves room for households with several pens.

Related: [`../milestones/m2-ux-mocks-and-baseline.md`](../milestones/m2-ux-mocks-and-baseline.md),
[`../../gaps/single-pen-flow-complexity.md`](../../gaps/single-pen-flow-complexity.md),
[`navigation.md`](navigation.md).

## Source

First household user test on 2026-12-03 with a parent who had not used the app
before, on their own phone, plus the owner's observations during the session.
Some causes below come from code reading and are labeled as hypotheses.

## Observed pain points

### Connection and permissions

- The **Allow access** step has a lot of text but doesn't say the one thing
  that matters: on Android's next screen, don't navigate anywhere and just tap
  the allow button at the bottom. The tester hesitated here.

### Pen details

- A pencil glyph near the pen name suggests the name is editable. The app's
  orange Farm USB graphic would be a better pen icon there.
- Renaming a pen was very laggy on the tester's phone: key presses seemed to
  repeat, and then the app closed, possibly a crash or ANR. Not yet reproduced
  and no logs collected. Hypothesis: the 3-second connection probe and full
  `render()` view rebuilds keep running on the main thread while the
  `AlertDialog` text field is open.
- The rename dialog is a stock dialog that looks unpolished.
- The overview doesn't answer "how much space is left?" at a glance.

### Book details and installing

- Installing feels like two steps: download to the phone, see a separate
  Transfers page, then a button to get back to the book. Progress should stay
  inline on the book page.
- The main button changes depending on whether a pen is connected, without
  explaining why.
- Testers expected books prepared while disconnected to install by themselves
  the next time the pen connects. Currently a selection only records intent:
  [applying it is an explicit, reviewed step](multi-pen.md).
- Some of the friction comes from the **Keep downloads** retention default.
  With **Transfer only**, download-then-install could appear as a single
  action.
- Covers and publisher titles were not visible to the tester, although
  [runtime enrichment](book-metadata.md) exists. *(Update 2026-12-04: root cause
  found—the legacy `ttapiv2.ravensburger.com` feed returned empty arrays.
  Switched to the anonymous `api.tiptoi.ravensburger.com` endpoint in `v0.3.0`,
  restoring 317/320 German covers; see [D17](../decisions.md).)*
- Some catalog titles aren't books but board games (for example *Wettstreit
  im Hexenwald*). Copy that says "book" everywhere doesn't fit them.

### Multiple pens

- **Choose pens** shows *Family collection* plus an *individual selection* even
  though this phone has only ever seen one pen.
- Having both a family collection and individual entries is confusing: choosing
  the family collection already implies every pen, so what does picking an
  individual pen add?

### Dialogs in general

- Almost every modal is a stock `AlertDialog` (about 20 in `MainActivity.kt`)
  with poor formatting. Example: **Manage phone copies** opens a list where
  *Delete phone download* doesn't look like a button or show it's destructive.

## Ideas (to validate in M2 mocks)

- **Permission step:** one sentence, "On the next screen, tap **Allow** at the
  bottom", with an annotated picture of Android's picker.
- **Pen identity:** use a variant of the Farm USB graphic as the pen avatar.
  Rename through a clearly labeled action or an inline field, not a pencil
  badge.
- **Storage:** show percent free (a bar) on the pen overview. Tapping it shows
  bytes, file usage and an estimate of how many more typical titles fit.
- **One install button:** **Put on pen** when a pen is connected, with progress
  and the result inline (plus a compact bottom transfer bar so you aren't kicked
  out of browsing). When disconnected, show a clear disabled/plug state or
  **"Queue for pen"** / **"Prepare now"** option with a short explanation.
  Choosing pens stays available as a secondary disclosure when 2+ pens exist.
- **Retention default:** consider **Transfer only** for new installs, so the
  single-pen path has no visible phone-copy step. Existing installs keep their
  setting.
- **Install on connect & pen-tap requests:** books explicitly requested for a
  specific pen while it was disconnected—and missing books tapped on the pen
  itself (see [`research.md`](research.md#missing-book-requests))—could surface
  a one-tap **"Install N titles"** prompt when that verified pen next connects,
  with an optional per-pen *"Always download and install for this pen"* toggle
  (off by default; requires unambiguous match, enough space, and no filename
  conflict).
- **Multi-pen model:** hide pen choice entirely while only one pen is known.
  With several pens, replace *Family collection + individual selection* with
  a list of pen checkboxes plus an **All pens** shortcut, and a clean pen
  switcher pill at the top.
- **Titles that aren't books:** use neutral wording ("titles") or the
  publisher's product type (Book / Game / Starter / Figure) where metadata
  provides it.
- **Dialogs:** one shared Material 3 bottom sheet / styled confirm component
  (title, short body, filled primary button, distinct destructive style)
  replacing stock `AlertDialog`s. Prefer inline actions over modals where
  possible.

## Design approach

1. Map the user flows first: first connection, put one title on one pen,
   prepare while disconnected, pending pen-tap request, free space / backup,
   add a second pen, and future concepts (guest/party quick-load). Mark which
   steps a single-pen household should never see.
2. Review interactive HTML mocks ([`mocks/index.html`](../../mocks/index.html))
   together with household testers and collect feedback before building M3.
3. Implement in Compose slices (M3), each with before/after screenshots.

## Verification ideas

- A scripted screenshot tour (generalizing `scripts/store_screenshots.py`)
  covering every screen and dialog in demo mode, in English, German, French,
  and Italian, plus Light/Dark and large-font passes.
- Automated checks on Compose test trees: clipped text, tap targets under 48dp,
  zero remaining stock `AlertDialog`s.
- Unit tests for decision logic: which primary action shows, when pen choice
  appears, free-space estimate, and when a queued/tapped install may run.
- Physical checks: Pixel for USB, permission and install flows using a
  disposable file; household tester phone for rename smoothness and follow-up
  sessions. Playback confirmation still needs a person.
- Regenerate Play store screenshots after visible UI changes.
