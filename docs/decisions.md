# Decisions

One row per durable product, technical, or process decision. Keep rows to a
sentence or two; link the owning topic or milestone for longer reasoning.

| ID | Date | Decision | Why |
| --- | --- | --- | --- |
| D1 | 2026-11-01 | Native Kotlin Android app with package `io.github.kzahel.tiptoimanager` (`.debug` for previews). | Direct USB/SAF access without web/bridge overhead; separate preview ID lets dev builds coexist with Play installs. |
| D2 | 2026-11-01 | Use Android Storage Access Framework (SAF) document trees first; keep `libaums` as an unadopted fallback. | SAF proved real read/write/free-space access on Pixel 7a + 4th-gen pen without root, all-files access, or raw USB driver risk. |
| D3 | 2026-11-01 | Fully local architecture: no user accounts, analytics, or project-hosted backend/metadata API. | Parents should manage pens offline with zero setup or privacy exposure; standard Ravensburger files download directly. |
| D4 | 2026-11-01 | Never overwrite existing pen filenames; stage `.part` files, verify full read-back SHA-256, then rename. | Protects real family pens from partial writes, corruption, or silent loss of working audio files. |
| D5 | 2026-11-01 | Key files by both filename and audio product ID; never deduplicate by product ID alone. | Official companion sets (figures, Wissen & Quizzen) intentionally share one product ID across multiple `.gme` files. |
| D6 | 2026-11-01 | Require a verified local phone backup before deleting any file from a pen; never auto-evict books. | Guarantees offline recovery if a removal was a mistake and protects real family libraries. |
| D7 | 2026-11-01 | Identify pens via hashed `.tiptoi.log` serials; never write or clone identity files between pens. | Separates multiple family pens cleanly even across reused volume URIs without mutating pen metadata or persisting raw serials. |
| D8 | 2026-11-01 | Enrich CSV entries with direct Ravensburger `ttapiv2` metadata/covers cached locally; never bundle publisher art or guess ISBNs. | Respects licensing and keeps APK clean while providing rich titles, descriptions, verified ISBNs, and covers offline after viewing. |
| D9 | 2026-11-01 | Public Google Play branding as **Pen Library for tiptoi** with dedicated signing keys and tag-driven CI publication. | Separates preview and release signing, keeps credentials out of source/PRs, and provides auditable source-bound releases. |
| D10 | 2026-11-01 | Study `references/web-manager` only; never copy its code into this MIT repository. | Its AGPL-3.0 + Profit Contribution Agreement license is incompatible with this MIT codebase. |
| D11 | 2026-12-04 | Adopt `docs/plan.md`, `docs/architecture.md`, `docs/topics/`, `docs/milestones/`, `docs/decisions.md`, and `gaps/`. | Keeps current contracts separate from temporary plans, open defects, and historical spike evidence as the project grows past its initial spike. |
| D12 | 2026-12-04 | Keep private owner context and budget multi-agent orchestration rules in `../dotfiles/projects/tiptoi-manager/` (referenced optionally from `AGENTS.md`). | Allows sharing personal context and local worker routing without leaking private details or local infra into the public repository. |
| D13 | 2026-12-04 | Harden storage & testing first (M1) via a `PenVolume` interface, `FakePenVolume`, and a CI-run `FakePenDocumentsProvider`. | Live Play users (~300+ installs and growing) need strong regression protection before major UI and flow changes. |
| D14 | 2026-12-04 | Validate UX redesign via interactive mobile-first web mocks hosted over Tailscale (M2) before rewriting Android UI. | Tapping through flows on a real phone is far faster and cheaper than iterating directly in Android builds. |
| D15 | 2026-12-04 | Migrate Android UI to Jetpack Compose + Material 3 with dark mode (M3) once the M2 baseline is approved. | Eliminates full-tree `ScrollView` rebuilds and the 80-item browse cap, and makes cover grids, dark mode, and Compose UI tests clean. |
| D16 | 2026-12-04 | Expand localization to DE/FR/IT/EN and research FR/IT publisher catalogs; gate iOS work on a powered Lightning-to-USB-3 adapter hardware spike. | Real adoption spans DE, CH, AT, and FR; verifying iOS USB mass-storage mounting and power limits first avoids building blind. |
| D17 | 2026-12-04 | Migrate German metadata enrichment from legacy `ttapiv2.ravensburger.com` (OAuth, now empty) to anonymous `https://api.tiptoi.ravensburger.com/api/v2/catalog/de_DE` with filename-based matching and `If-Modified-Since` caching. | Restores 340 German products and covers for all builds (including local/PR builds without secrets); JSON `gameFiles[].id` is a backend file ID, so `tiptoi2.csv` and GME headers remain authoritative for audio product IDs. |
