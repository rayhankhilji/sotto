# usage status

## Now

- `apps/usage` (`sotto_usage` crate) done (2026-12-16): local token/cost tracking for Claude Code,
  Codex, Gemini CLI and Sotto's own calls, plan meters, five-hour blocks. Waiting on the engine to
  link it and expose `usage.*` (see `apps/usage/RPC.md`), and on mac for the view and the
  status-line toggle.

## Done (verified)

- Parsers ported from ccusage (MIT) to Rust; 25 tests over synthetic fixtures (`cargo test` in
  `apps/usage`): de-duplication, Codex cumulative deltas and forks, cache tokens, cost, day
  boundaries in fixed zones, malformed lines, incremental refresh, truncation/deletion rebuilds,
  zstd rollouts, limits and projections. `cargo fmt --check` and `cargo clippy --all-targets -D warnings` clean.
- Performance on a synthetic 1.07 GB history (996 files, 150k records, 4 cores, page cache warm):
  cold refresh ~190 ms, warm refresh 3–4 ms, summary(all) ~13 ms, limits ~6 ms. 10,000 files /
  743 MB: warm refresh ~32 ms (one `stat` per file).

## Decisions

- Claude meters default to the documented status-line payload; the OAuth usage endpoint is opt-in
  and experimental (undocumented). Cookie routes rejected.
- rustls + ring + webpki-roots as plain dependencies (not a cargo feature): the engine already links
  the same crates, so the opt-in check costs nothing extra and the runtime flag gates it.
- No on-disk cache: cold start re-reads logs (~0.2 s/GB), keeping one source of truth.
- `apps/usage/biome.json` (nested, `root: false`) excludes `target/` from Biome; Biome doesn't read
  `.gitignore` in this repo.

## Asks

- Contracts (orchestrator): add the `usage.*` methods and `usage.changed` notification from
  `apps/usage/RPC.md`, and `SottoConfig.usage.claudeLimitsCheck: boolean` (default false).
- Engine: add `sotto usage-statusline [-- <previous command>]` (reference:
  `apps/usage/src/bin/sotto-usage.rs statusline`) and append `SottoUsageEvent`s after each model call.
- Engine: `apps/engine/target` will need the same Biome exclusion (a nested `biome.json`).

## Risks

- The Claude OAuth endpoint can change or rate-limit without notice (fails soft).
- Codex fork de-duplication assumes copied lines keep their timestamps (true today).
- Claude Code deletes transcripts after 30 days by default; history before that is not kept.
- macOS build not compiled here (ring's C needs the macOS SDK); the code has one small
  macOS-only branch (`/usr/bin/security` read in `oauth.rs`).
