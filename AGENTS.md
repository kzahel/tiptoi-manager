# Agent Instructions

Pen Library for tiptoi (`io.github.kzahel.tiptoimanager`, `.debug` for previews)
is an independent, open-source, offline-first USB manager for tiptoi pens. This
file owns rules and routing; detailed contracts live in the docs it points to.

## Read by task

| When | Read |
| --- | --- |
| Any change | [`docs/architecture.md`](docs/architecture.md) (invariants & module boundaries) |
| Planning or choosing work | [`docs/plan.md`](docs/plan.md) and active plans in [`docs/milestones/`](docs/milestones/) |
| Touching a subsystem | the owning topic in [`docs/topics/README.md`](docs/topics/README.md#index) |
| Asking why something is so | [`docs/decisions.md`](docs/decisions.md) |
| Recording or closing a defect/limit | [`gaps/README.md`](gaps/README.md) |
| Checking physical/emulator evidence | [`docs/acceptance.md`](docs/acceptance.md) |
| Working on translations | [`scripts/LOCALIZATION.md`](scripts/LOCALIZATION.md) |
| Local private context & orchestration *(optional, outside this public repo)* | `../dotfiles/projects/tiptoi-manager/` (when present locally; never copy private notes, personal details, serials, or orchestration secrets into this public repo) |

## Hard rules

### Safety & hardware
- **Treat attached pens as real family devices.** Prefer read-only discovery
  first. Never format a pen, rewrite `.tiptoi.log`, or clone identity/config
  files to sync pens.
- **Never overwrite existing pen filenames** (including legacy Latin-1
  spellings). Stage writes to `.tiptoi-manager-*.part`, verify full read-back
  SHA-256, recheck pen identity/destination, then rename.
- **Never auto-evict books.** Manual removal requires explicit confirmation and
  a verified local phone backup before deleting from the pen. Test destructive
  flows only with explicitly created disposable fixtures.
- **Key content by filename + audio ID.** Multiple official files can share one
  audio product ID and have companion dependencies; never deduplicate by ID
  alone.
- **Keep dates and playback honest.** Do not advertise true LRU eviction from
  filesystem modified dates or install timestamps without hardware evidence.
- **Report real evidence.** Separate source review, JVM/virtual-USB tests,
  emulator checks, and physical-pen/playback confirmation. A green station ring
  or empty `system/download.log` does not prove behavior on its own.

### Privacy, licensing & references
- **Local user data, zero telemetry.** No accounts, analytics, user-data
  backend, or user/pen uploads. [D21](docs/decisions.md) permits a read-only
  catalog index at `tiptoi.graehlarts.com` for public catalog and verified file
  metadata. Keep pen serials, household inventories, captures, private paths,
  signing keys, and downloaded `.gme`/`.rav` files in ignored `.local/` or outside
  the checkout.
- **Publisher metadata & art boundaries.** Fetch all `.gme` audio and cover
  bytes directly from allowlisted Ravensburger CDNs. Fetch product-page details
  directly from allowlisted Ravensburger URLs. Cache locally and retain
  fallbacks when metadata or artwork is absent or ambiguous. Never guess ISBNs
  or bundle publisher audio/artwork in Git or APKs. Store media uses the
  publicly labeled demo library only.
- **Reference checkouts (`repos.yaml`).** Treat `references/` as read-only
  research; never reset dirty checkouts or add them as build/runtime
  dependencies. Respect upstream licenses—specifically, `references/web-manager`
  is AGPL + additional terms: **study only, never copy code into this MIT repo**.
- **Signing & Play publication.** Use dedicated signing keys and the existing
  owner Play account; never reuse another app's credentials or expose signing
  secrets in source or PR jobs.

### Device control & git hygiene
- Use the Machine Control CLI and Android platform guide when available; exact
  phone selectors and host paths stay in private inventory, not this repo.
  Prefer ADB/USB diagnostics before interactive host UI control.
- Working directly on `main` is allowed for small, isolated changes. Keep
  commits scoped, update owning topic docs / `gaps/` alongside code changes,
  and leave unrelated sibling repositories unchanged.

## Git worktrees

- For multi-slice workstreams (or parallel milestones), start a sibling
  worktree beside the primary checkout as `../tiptoi-manager-<slug>` (for
  example, `../tiptoi-manager-m1-hardening` or `../tiptoi-manager-m2-mocks`) on
  a dedicated branch off `main`.
- Commit each verified slice inside the worktree, then merge each validated
  slice into local `main` in the primary checkout so `main` stays green and
  sibling workstreams stay current.
- Android note: Gradle shares `~/.gradle` caches across worktrees, while each
  worktree has its own `android/app/build/` and ignored `android/local.properties`
  (copy or symlink `local.properties` locally if needed; never commit it).
- When a workstream finishes, retire its worktree cleanly before handoff:
  1. Verify all commits landed on `main` with
     `git merge-base --is-ancestor <worktree-head> refs/heads/main`.
  2. Stop any running processes (Gradle daemons, dev/mock servers) using that
     worktree, and check for untracked or ignored files (such as `.local/`
     artifacts) worth preserving—`git worktree remove` deletes ignored files
     inside the worktree.
  3. Remove the worktree from the primary checkout with
     `git worktree remove <path>`, delete the merged branch, and verify with
     `git worktree list`.

## Standard checks

Run checks matching the change (do not substitute mock-only tests for physical
USB acceptance when claiming hardware behavior):

- Android: `cd android && ./gradlew :app:testDebugUnitTest :app:lintDebug :app:assembleDebug`
- Localization & store: `uv run --locked python scripts/i18n.py check && uv run --locked python -m unittest discover -s scripts && uv run --locked python scripts/check_store.py`
- Manifest & whitespace: `uv run --locked python scripts/references.py validate && git diff --check`
