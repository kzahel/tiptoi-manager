# Missing-book tap detection unproven

When a child taps an uninstalled book's start symbol on a 4th-gen pen, the
official charging station later fetches that book automatically. However, how
the pen persists that pending request over USB has not been established:
`system/download.log` was observed empty and a prior before/after experiment
did not yet prove a changed file
([`research.md`](../docs/topics/research.md#missing-book-requests)).

Direction: run a controlled before/after USB filesystem diff on a real pen
after tapping a missing book's start symbol (and letting the announcement
finish). Only build an automatic "load tapped book" prompt once the on-pen
format is verified.

Found 2026-11-01 while investigating pen metadata and charging-station behavior; revisited 2026-12-04 for "plug in, tap OK" roadmap.
