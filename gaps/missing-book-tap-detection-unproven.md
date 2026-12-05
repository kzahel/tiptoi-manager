# Missing-book tap detection only partially verified

When a child taps an uninstalled book's start symbol on a 4th-gen pen, the
official charging station later fetches that book automatically. On 2026-12-04,
a read-only ADB inspection via Android's External Storage DocumentsProvider
returned two bytes (`d1 00`) from `system/download.log` after a tap on a
mini-book from the 2022 *Mein großer Adventskalender* — decoding as
little-endian audio ID `209`, matching both the public catalog and the
publisher GME header ([`research.md`](../docs/topics/research.md#missing-book-requests)).

What remains unverified: a controlled before-and-after USB diff, behavior after
repeat taps or multiple different missing titles before connecting, persistence
across power cycles, and what happens after a successful install (the app
should recognize completion via inventory and leave `system/download.log`
untouched).

Direction: prototype the confirmation & opt-in auto-install UX in M2 mocks,
run the controlled multi-tap/power-cycle hardware check, and only enable the
automatic path once unambiguous single/multi-request behavior is proven.

Found 2026-11-01; single-request `system/download.log` evidence added 2026-12-04.
