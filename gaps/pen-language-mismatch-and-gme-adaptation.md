# Pen language mismatch and GME adaptation

On 2026-12-13, a physical fourth-generation tiptoi pen configured as
`GERMAN` silently ignored the French audio file
`A_la_decouverte_de_la_musique.gme`. Its language tag was `FRENCH` at
offsets `0x5A..0x5F`. The pen exposes its configured language through
`.tiptoi.log`. [iOS hardware notes](../docs/topics/ios-host.md)

Path 2 is to adapt the GME language header on-device for the connected pen.
Keep the original download intact. Adapt a local copy, recalculate the GME
checksum, and verify the adapted file before the normal staged install and
SHA-256 read-back. Confirm playback on physical hardware before enabling
adaptation. Filter tap auto-load candidates by active catalog locale before
audio-ID matching, and verify language compatibility before automatic install.

Found 2026-12-13 while testing French audio playback on a German pen.
