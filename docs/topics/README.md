# Topic Docs

A topic doc owns one subsystem or cross-cutting concern in depth: its
contracts, reasoning, protocol findings, and operational runbooks. Read the
owning topic before changing what it describes, and update it in the same
commit as the change.

## Which doc owns what

| Doc | Owns |
| --- | --- |
| [`AGENTS.md`](../../AGENTS.md) | Rules, hard invariants, and routing only. |
| [`plan.md`](../plan.md) | Motivation, goals, non-goals, milestone status table, risks, open questions. |
| [`milestones/`](../milestones/) | Active and queued milestone plans (`archive/` holds finished plans). Plans are temporary. |
| [`decisions.md`](../decisions.md) | One row per durable decision: what was decided and why. |
| [`architecture.md`](../architecture.md) | Current and target app architecture, module boundaries, and core invariants. |
| `topics/*.md` | Subsystem depth: contracts, protocol research, testing and release runbooks. |
| [`acceptance.md`](../acceptance.md) | Hardware, emulator, and physical-pen acceptance ledger. |
| [`gaps/`](../../gaps/README.md) | One brief note per open defect, UX friction point, or limitation. |

Each fact has one home; elsewhere, link to it. Keep current behavior,
proposals, and historical evidence clearly separated—never describe a proposal
as already shipped.

## Retiring milestone plans

When a milestone in [`milestones/`](../milestones/) lands:

1. Move durable contracts, invariants, and design reasoning into
   [`architecture.md`](../architecture.md) or the owning topic doc.
2. Move the finished plan into [`milestones/archive/`](../milestones/archive/)
   with `git mv` and fix links.
3. Update the status table in [`plan.md`](../plan.md) and delete any closed
   entries from [`gaps/`](../../gaps/README.md).

## Index

- [USB connection](usb-connection.md) — Guided plug-in/access/ready wizard,
  persisted SAF grants, and read-only connection diagnostics.
- [iOS host and USB storage](ios-host.md) — Verified Lightning-to-USB-3
  mounting findings and M4 Slice 1 hardware verification checklist.
- [Navigation](navigation.md) — Current Compose screen structure, navigation
  state, and screen responsibilities.
- [UI/UX review](ux-review.md) — First household user-test findings, pain
  points, and UX redesign ideas informing M2 mocks.
- [Book metadata and covers](book-metadata.md) — Publisher CSV + anonymous
  `api.tiptoi` catalog filename matching, conditional refresh, representative
  edition covers, ISBN/page parsing and cover caching.
- [Cleanup and restoration](cleanup.md) — Verified local backups before pen
  removal, offline restoration, file-modified date sorting, and shared-ID rules.
- [Pen storage](pen-storage.md) — GME header languages, verified install-time
  adaptation, and pen-language tap resolution.
- [Phone audio storage](phone-storage.md) — Keep-downloads vs. transfer-only
  retention, individual/bulk cleanup, and staging directories.
- [Multi-pen profiles](multi-pen.md) — `.tiptoi.log` serial identity hashing,
  saved offline inventories, shared family collections, and additive sync.
- [Custom books](custom-books.md) — Authoring, printing, and installing custom
  `.gme` books and read-aloud tap cards via `tttool`.
- [Protocol research](research.md) — GME headers, `.tiptoi.log`, missing-book
  requests, playback-history limits, and open hardware questions.
- [Reference repositories](references.md) — Pinned upstream/owned checkouts in
  `repos.yaml`, license boundaries, and sync commands.
- [Device smoke runner](device-smoke.md) — Opt-in physical instrumentation
  runner (`UsbSmokeInstrumentation`) modes and safety guards.
- [Android CI and distribution](distribution.md) — Preview APKs, release
  candidates, signing isolation, and GitHub release provenance.
- [Play publication](play-publication.md) — Tag-driven Play uploads, listing
  updates, OIDC federation, and store disclosures.
