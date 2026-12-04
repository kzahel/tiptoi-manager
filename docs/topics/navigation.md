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
