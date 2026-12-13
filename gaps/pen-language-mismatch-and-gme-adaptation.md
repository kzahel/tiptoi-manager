# Pen language mismatch and GME adaptation

On 2026-12-13, a physical fourth-generation tiptoi pen configured as
`GERMAN` silently ignored the French audio file
`A_la_decouverte_de_la_musique.gme`. Its language tag was `FRENCH` at
offsets `0x5A..0x5F`. The pen exposes its configured language through
`.tiptoi.log`. [iOS hardware notes](../docs/topics/ios-host.md)

Android and iOS now implement [D22](../docs/decisions.md). Both apps verify and
adapt the GME language header in a temporary phone copy before the staged pen
install, and use the adapted SHA-256 for read-back verification. Tap auto-load
and review cards use the active catalogs and the connected pen’s language.
[Pen storage contract](../docs/topics/pen-storage.md)

Physical playback confirmation is still needed. Install the adapted French
`.gme` on a physical fourth-generation German pen, unplug it, and tap the
book’s start symbol to confirm playback.

Found 2026-12-13 while testing French audio playback on a German pen.
