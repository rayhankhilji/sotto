#!/usr/bin/env bash
# Hard cap on OpenRouter spend for development runs. The user set a $20 total budget.
# Exits non-zero once spend reaches the stop line, so live runs can be gated on it:
#   scripts/openrouter-budget.sh && bun run eval -- --model ...
set -euo pipefail
stop_usd="${SOTTO_OR_STOP_USD:-18}"
key="${OPENROUTER_API_KEY:-proxy-injected}"
spend="$(curl -fsS https://openrouter.ai/api/v1/key -H "Authorization: Bearer ${key}" | bun -e 'const d = await Bun.stdin.json(); console.log(d.data.usage)')"
echo "openrouter spend: \$${spend} (stop at \$${stop_usd}, hard cap \$20)" >&2
if ! bun -e "process.exit(Number('${spend}') < Number('${stop_usd}') ? 0 : 1)"; then
  echo "budget exhausted: no more live OpenRouter calls" >&2
  exit 1
fi
