# Navigation

The owner's UI direction is focused screens, clear headers and navigation in
place of repeated explanatory text. Top-level destinations use a hamburger
drawer, grouped into Device, Library, Activity and Support. Child screens use
a Back arrow. System Back closes the drawer, returns through child screens,
then returns to My pens before leaving the app.

| Screen | Open from | Responsibility |
| --- | --- | --- |
| My pens | Startup / Device | Known pens, connection state and last-seen inventories |
| Pen details | My pens / recognized connection | Name, identity information, inventory, storage and selected books |
| Installed books | Pen details | Search/sort a connected or explicitly labeled saved inventory |
| Storage | Pen details | Free space, audio-file usage and oldest-file review |
| Browse books | Library | Search the cached catalog; explicit refresh |
| Downloads | Library | Downloads and removal backups saved on this phone |
| Phone storage | Library / Downloads | Audio usage, individual/bulk deletion and download retention |
| Book selections | Library | Family collection, individual additions and membership |
| Review selection | Pen details / Book selections | Additions, existing matches and conflicts for the selected pen |
| Book details | Any title row | Status, pen actions and management of phone copies |
| Transfers | Activity / starting an operation | Current progress, queued count, cancel action and latest outcome |
| Help & about | Support | Setup steps, local-data explanation and licenses |

Raw filenames, product IDs and catalog versions are available through the
book's File details button. They are not repeated across list rows. Separate
search queries survive navigation and activity state restoration. Scans and
catalog refreshes use a small busy indicator; completed status messages do not
occupy every screen. Transfer errors remain available on the Transfers screen.

Start another book transfer from its usual screen while the current one runs.
Transfers execute in submission order. The Transfers screen shows the active
item and the waiting count. Cancel stops the active item at the next cooperative
check, and the next waiting item begins after cleanup. In a selection sync, books
that finished before cancellation stay on the pen.

The app keeps the screen awake while work is queued or running. Android's
foreground service holds a bounded CPU wake lock for active transfers when
switching apps or turning off the screen. On Android 13+, the first transfer
started from the app can prompt for optional progress notifications. Transfers
start immediately, and the notification permission can also be changed in system
settings. Tapping the progress notification opens Transfers.
If Android restricts a background service start, the queue continues while the
app process is alive. Pending work and recent outcomes live in memory for this
process. Keep the pen connected for pen transfers.

Installed files offer removal after confirmation and a verified local backup is
required before deletion. Optional phone downloads live in the book's three-dot
menu. See [cleanup](cleanup.md) for file dates and backup behavior.

## Approved M2/M3 Target Navigation (Compose + Material 3 Rewrite)

Approved 2026-12-05 based on the interactive M2 wireframes
([`mocks/index.html`](../../mocks/index.html)) and household user-test findings
([`ux-review.md`](ux-review.md)). This section defines the target UI for M3;
the table above remains the shipped `v0.3.0` behavior until M3 slices cut over.

- **Top-level navigation:** 3-tab Material 3 bottom bar (**Pen**, **Library**,
  **More**), replacing the 13-screen hamburger drawer.
- **Guided Connect Wizard:** 3-step Plug in → Allow Access (one sentence +
  annotated Android SAF picker graphic pointing directly to **Allow**) → Ready.
- **Pen Home:** Farm USB pen avatar, cleanly labeled Material 3 **Rename**
  bottom sheet, at-a-glance **Storage Bar** (`% free`, GB, *"~N more titles
  fit"*), searchable/sortable installed titles, 1-tap **"Install N waiting
  (OK)"** hero banner when reconnecting with queued titles (plus opt-in per-pen
  auto-install), and 1-tap prompt for verified `system/download.log` missing-book
  taps (plus opt-in per-pen checkbox).
- **Visual Library & Title Details:** Cover-forward 2-column **Grid** / **List**
  toggle with zero 80-item cap, Books + Board Games product types, decoupled
  **Catalog Languages** header pill + More setting (independent of App UI
  language), one-tap **Put on pen** with **inline progress** on Title Details,
  and a non-blocking **Floating Transfer Pill** opening the **Transfer Queue**
  Material 3 bottom sheet.
- **Default Retention:** **Transfer only** for brand-new installs (preserving
  existing users' saved retention preference), so single-pen installs feel like
  one step with no surprise phone copies.
- **Progressive Multi-Pen Disclosure:** Hidden completely while 1 pen is known.
  With 2+ pens, shows a top **Pen Switcher Pill**, simple **Pen Checkboxes**
  (`All pens` + per-pen) replacing *Family collection + individual selection*,
  and an additive **Sync Review** diff screen.
- **Dialogs & Theming:** Replace stock `AlertDialog`s with styled Material 3
  bottom sheets (distinct destructive styling) and full **Light / Dark / System**
  Material 3 theming.

### Compose shell foundation (M3 Slice 2)

The reusable Compose layer lives in `io.github.kzahel.tiptoimanager.ui` and is
not yet shown by `MainActivity`; later slices build screens on it and cut over.

- `AppNavigator` (`ui/Routes.kt`) keeps one back stack per tab (`PEN`,
  `LIBRARY`, `MORE`), each rooted at Pen Home, Library or More. Re-selecting the
  active tab returns to its root. System Back pops the active tab's child
  routes, then returns from Library/More to Pen Home, then exits. Title routes
  carry filename and audio ID together. It has no Compose or Android imports and
  is covered by `AppNavigatorTest`.
- `collectAsComposeState()` (`ui/StateBridge.kt`) observes any store's
  `ObservableState` snapshot without polling or full-tree rebuilds.
- `PenScaffold` docks the `FloatingTransferPill` between content and the
  Material 3 navigation bar; the pill appears only while a transfer is active
  or queued and opens `TransferQueueSheet` with progress, waiting items, and
  the latest outcome. Cancel requests cooperative cancellation by the ID shown
  in the sheet. `ActionConfirmSheet` and `TextInputSheet` use Material 3 bottom
  sheets and accept one action per presentation.
- Components reuse existing string resources. Labels without a resource yet
  (tab names, sheet copy) are caller-supplied until the M3 string expansion.
- `ComposeShellTest` runs with the test APK's second runner; see
  [device smoke](device-smoke.md#compose-ui-tests).
