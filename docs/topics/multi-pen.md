# Named pen profiles and selections

Pen Home shows the viewed pen; with two or more remembered pens its title
becomes a switcher. Connect each pen to the phone in turn, grant access to its
top-level USB folder when Android asks, and tap **Rename**.
The nickname stays on this phone; it does not change the pen's voice or firmware.
Known serials reopen the same profile. Each profile keeps its last-observed
files, file dates, free space, firmware information and scan time. Offline
screens explicitly say Saved inventory or Last observed.

## Identity and connections

The 64-byte `.tiptoi.log` has four padded 16-byte fields: serial, firmware,
language and processor. A validated serial field is normalized and hashed with
a versioned namespace for profile matching. Full serials are not persisted;
Pen information shows the last four characters. Profiles have independent app
UUIDs, so names and selections are separate from the document-provider URI.
Two different identities can use the same USB volume/tree name.

Firmware and language changes do not enter the serial identity key. The full
metadata SHA-256 remains the stricter transfer-session guard: a changed session
requires rescanning/review. Previously observed fingerprints are retained for
legacy backup attribution; new removal backups also store the stable identity
key. Names, inventories, grants and selections never enter network requests.

Unrecognized serials use a visibly unverified full-metadata fallback for read-only
inventory. That fallback may change with firmware and cannot reliably separate
identical unknown metadata from different pens. Pen writes require a recognized
serial. Missing or unsupported metadata is not guessed from a volume label.
The app never writes an identity marker or copies configuration between pens.

While foregrounded, the app handles USB events and polls granted folders every
three seconds using metadata-only checks. A newly recognized identity triggers
a full inventory and selects its profile. A new URI still needs Android's normal
folder grant; the app cannot silently grant itself USB access. A manual scan
also refreshes file headers and space. Only one pen is active at a time; connect
pens sequentially. Concurrent USB management is not established.

## Family and individual book selections

With two or more pens, Title Details shows **All pens** plus one checkbox per
pen; with one pen, **Queue for next connect** selects the title for it. Adding a
title changes local intent only. Removing a selection never deletes an installed
file. New profiles include the family collection by default; applying it is
explicit (**Install N waiting** on Pen Home, or **Sync N titles** in Sync Review).

The pen checkboxes map onto the same `pens.json` schema 1 storage. `setAllPensSelection` writes the family
collection, plus additions for pens that opted out of it. `setPenSelection`
changes only one pen's effective selection. Unchecking an inherited title moves
it into the other family pens' additions. Unchecking an individual addition
leaves the family collection alone. Checking a title preserves other selected
versions so review can report conflicts. Per-pen `autoInstallQueued` /
`autoInstallTapped` opt-ins (default off) and the last known `totalBytes`
capacity are optional fields, so older files load unchanged. `canAutoInstallEntry`
requires a single matching candidate, an unused filename and legacy spelling,
and enough known free space for the file plus a 4 MiB margin by default.

The More tab sets both opt-ins for the viewed pen. When a pen with a recognized
serial becomes ready and the app is idle, `ManagerApp` evaluates them **once per
connection session**, including when both settings are off. A detach or a
change of tree, identity or metadata fingerprint ends the session.
`planAutoInstalls` picks
waiting planned additions and then `Ready` tapped titles. Each pick passes
`canAutoInstallEntry` against the files and free space left after earlier picks,
and is queued through `putOnPen` and the usual destination checks. Each
automatic install checks the 4 MiB reserve again against live free space
before creating a staging file. A failed,
canceled or partial batch is not retried until the pen is replugged.
`system/download.log` is only read. A setting turned on mid-session applies at
the next connection.

Sync Review (Pen Home **Review**, shown with 2+ pens or conflicts) shows:

- Missing files to add, with Ready offline or Download needed.
- Existing filename/size/header-ID matches, without claiming full checksum or
  exact-version validation of those pre-existing files.
- Filename conflicts, including incompatible selected versions. Conflicts must
  be resolved before applying; existing files are never overwritten.

The review names the destination, total size and required downloads. **Sync N
titles** binds profile UUID, serial identity and session fingerprint to that
review, then rechecks inventory, selection and space before writing. An offline
profile cannot authorize writes to a different connected pen, even if both use
the same document-tree URI. Individual install, removal and restore approvals
bind to the same profile and connection. Reconnecting the same pen also
invalidates approvals and queued work from its previous connection.

Synchronization adds missing files only. Extra installed files stay in place;
manual removal still uses verified backups. It does not install firmware,
copy game state or automatically infer companion dependencies. Distinct files
sharing an audio ID remain distinct selections. Related files need explicit
selection; the review flags known shared-ID catalog entries.

Downloads are shared across all profiles. Keep downloads reuses a single
verified phone copy across sequential pen installs. Transfer only discards
staged audio, so a later pen may require another download. A failure after a
partial batch keeps verified completed installs and updates their saved
inventory; retrying a fresh review adds only the remaining files. Unfinished
USB temporary-file recovery remains separate work.

Disconnect a pen before **More → Forget pen**. Forgetting removes only its local name,
snapshot and individual selection; family selections, audio downloads, backups
and actual pen files remain. Reconnecting creates a new profile. Clearing Android
app storage/uninstalling also erases profiles; Phone storage audio cleanup does not.

See [acceptance](../acceptance.md) for physical and synthetic test boundaries.
