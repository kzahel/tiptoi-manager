# Missing-book tap detection multi-tap and power-cycle behavior unverified

Single-book `system/download.log` detection, 1-tap install, hands-free
auto-load, and post-install playback were verified end-to-end on a physical
Pixel 9 (Android 17) and fourth-generation tiptoi pen on 2026-12-05
([`acceptance.md`](../docs/acceptance.md), [`research.md`](../docs/topics/research.md#missing-book-requests)):
- Removing *Wir entdecken die Musik* (Audio ID `274`) and tapping its start
  symbol replaced the prior `download.log` entry (`209`), surfaced the tap hero
  card on reconnect, installed with SHA-256 read-back verification, cleared the
  card via pen inventory without writing `system/download.log`, and played audio
  normally after unplugging.
- Tapping *Unsere Jahreszeiten* (Audio ID `77`) while unplugged and reconnecting
  with **Auto-load child-tapped missing books** enabled replaced the `274`
  entry, installed hands-free with read-back verification, and played audio
  normally after unplugging.

What remains unverified: tapping two or more different missing titles
back-to-back before connecting (whether `download.log` keeps only the latest ID
or queues multiple entries) and whether an unfulfilled request persists across a
full pen power-off/on cycle.

Found 2026-11-01; single-request hardware cycle and hands-free auto-load verified 2026-12-05.
