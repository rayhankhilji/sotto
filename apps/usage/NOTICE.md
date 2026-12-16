# Notices

`sotto_usage` re-implements logic and uses data from these projects. No source files were copied;
the Rust here is a port written for Sotto.

## Ported logic

- **ccusage** — https://github.com/ryoppippi/ccusage — MIT License, Copyright (c) 2025 ryoppippi.
  Commit `7c35dbcba051ef1e7e7794a2c244e3d9b5ad130d`. Claude Code and Codex log parsing,
  de-duplication rules, Gemini token normalisation, pricing rules (long-context tiers, cache
  defaults), five-hour blocks, burn rate and projection.
- **CodexBar** — https://github.com/steipete/CodexBar — MIT License, Copyright (c) 2026 Peter
  Steinberger. Commit `1a9a8cba8b445d351b10a263bbe7317e8b0cd486`. The Claude OAuth usage endpoint,
  its headers and response fields.
- **Claude-Code-Usage-Monitor** — https://github.com/Maciek-roboblog/Claude-Code-Usage-Monitor —
  MIT License, Copyright (c) 2025 Maciej. Commit `c9d1abbf5ae75f2c91d779e120d37fb35a17eaa3`. Capturing
  Claude Code's status-line `rate_limits`, and the guard against a percentage carrying the reset epoch.

## Formats (field names only)

- **Codex** — https://github.com/openai/codex — Apache License 2.0. Commit
  `93fa3c4db59f6e85703253ce68cd54c8fac4f958`. Rollout `token_count` and `rate_limits` field names.
- **Gemini CLI** — https://github.com/google-gemini/gemini-cli — Apache License 2.0. Commit
  `35d7eb307023e641a2b744feb4f4f1d6f6ec91ea`. Chat recording and `TokensSummary` field names.

## Data

- **LiteLLM** — https://github.com/BerriAI/litellm — MIT License (content outside `enterprise/`),
  Copyright (c) 2023 Berri AI. `data/pricing.json` is a trimmed snapshot of
  `model_prices_and_context_window.json` at commit `3d67ded09f2f385c751ce280c49a7da6669a0130`,
  taken 2026-12-16 with `scripts/trim_pricing.py`.

## Rust dependencies

serde, serde_json, memchr (MIT or Apache-2.0); jiff (MIT or Unlicense); ruzstd (MIT); rustls,
rustls-webpki, rustls-pki-types (Apache-2.0, ISC or MIT); ring (Apache-2.0 AND ISC); webpki-roots
(CDLA-Permissive-2.0).
