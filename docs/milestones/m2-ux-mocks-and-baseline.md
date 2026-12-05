# M2: Interactive UX/UI Mocks & Design Baseline

Status: **Planned (Next)**. Can run alongside or right after M1 Slice 1. Goal:
design and validate a much simpler, visual, dark-mode-ready mobile UX by
tapping through an interactive prototype on a real phone over Tailscale before
writing Jetpack Compose screens in M3.

Related: [`../plan.md`](../plan.md), [`../topics/navigation.md`](../topics/navigation.md),
[`../topics/ux-review.md`](../topics/ux-review.md),
[`../../mocks/index.html`](../../mocks/index.html),
[`../../gaps/single-pen-flow-complexity.md`](../../gaps/single-pen-flow-complexity.md),
[`../../gaps/browse-80-item-cap-and-full-rerender.md`](../../gaps/browse-80-item-cap-and-full-rerender.md).

## Goals

1. Make the **single-pen parent flow** feel like *"plug in, tap OK, done"*.
2. Make the **Library** visual and joyful to browse—book covers, grid/list
   views, clean fallback art, series/age filters, and instant search.
3. Keep **multi-pen sync**, **backups/storage**, and **custom `.gme` installs**
   clean and accessible without cluttering the everyday flow.
4. Support **Light and Dark themes** (Material 3 palette) from day one.
5. Let the owner tap through all key flows on their phone via a Tailscale URL
   and iterate quickly until we lock a shared design baseline.

## Flows to Prototype

The interactive web mock (mobile viewport + responsive preview, served locally
and reachable over Tailscale) should include a small **Mock State Bar** (toggle
Light/Dark theme, 0/1/2 pens, Plug/Unplug virtual pen, Pending sync items,
Simulated missing-book tap, Language EN/DE/FR/IT preview) and realistic
tappable flows for:

1. **First-time & returning pen connect ("Plug in → Ready"):**
   - Guided plug-in / allow-folder-access / ready flow with clear cable/adapter
     help.
   - Instant recognition for known pens; when a pen has pending books to load,
     surface a prominent **"Install X books (OK)"** hero card immediately.
2. **Everyday single-pen home & storage:**
   - Clean top-level navigation (evaluating 3–4 tab bottom bar: **Pen**,
     **Library**, **Downloads/Queue**, **More/Settings** vs. current 13-screen
     drawer).
   - Visual free-space bar, quick access to installed books (sortable by title,
     size, file-modified date with honest date note), and safe removal with
     backup confirmation.
3. **Visual Library & Covers:**
   - Cover-forward **Grid** and **List** views, filter chips (All, On pen,
     Downloaded, Age, Series, Language), and no 80-item cap.
   - Clear status badges (On pen, Queued, Downloaded, Backup).
   - **One-tap Install** when a pen is connected (auto-downloads, caches per
     retention setting, verifies, installs) without kicking the user out of
     Browse—show a compact floating/bottom transfer bar that expands into the
     Transfer Queue sheet/screen.
   - **Book Detail sheet/screen:** large cover, edition switcher / multi-edition
     indicator, description, age/size, one-tap action, optional local cover
     photo picker for unmatched/custom books, File details info button.
4. **Multi-pen & Sync (progressive disclosure):**
   - Invisible/unobtrusive when you only have 1 pen; clean pen switcher pill at
     the top when 2+ pens exist.
   - Family shelf + per-pen extras, clear diff preview before syncing.
5. **Future-ready previews (for directional feedback, not M3 scope):**
   - Concept mock for **Guest / Birthday Party Quick-Load** (temporary bundle
     onto a visitor's pen without creating a profile).
   - Concept mock for **"Your child tapped a new book"** prompt (gated on
     hardware proof of pen-side request state).

## Deliverables & Exit Criteria

- Interactive prototype hosted on a local HTTP server accessible via the
  machine's Tailscale URL for phone tap-testing.
- Owner feedback rounds incorporated until flows, navigation structure, cover
  presentation, and Light/Dark visual language are approved.
- Final approved screen map, interaction rules, and visual tokens captured in
  [`../topics/navigation.md`](../topics/navigation.md) (updating it for M3) and
  referenced by [`m3-compose-ui-covers-and-i18n.md`](m3-compose-ui-covers-and-i18n.md).
- Prototype assets kept either in a lightweight dev tool folder or archived
  cleanly once M3 ships.
