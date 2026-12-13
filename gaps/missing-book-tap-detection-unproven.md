# Remaining missing-book tap questions

On 2026-12-13, a physical fourth-generation tiptoi pen recorded audio ID
`274` (*Wir entdecken die Musik*) in `system/download.log` after its start
symbol was tapped with the book missing. Pen Library read the request live over
`lifs` on an iPhone SE (3rd generation, iOS 27.2.1).

The same generation previously passed the full single-request flow on Android,
including one-tap install for ID `274`, hands-free auto-load for ID `77`
(*Unsere Jahreszeiten*), and playback after unplugging.
[Android hardware verification](../docs/acceptance.md) · [Download log research](../docs/topics/research.md#missing-book-requests)

Still unverified

- What gets recorded when different missing books are tapped back-to-back
  before connecting the pen.
- Whether a recorded request survives a full pen power-off.
- Whether other tiptoi generations record single missing-book requests.

Found 2026-11-01 while investigating missing-book requests.
