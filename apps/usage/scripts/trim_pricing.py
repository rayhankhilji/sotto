#!/usr/bin/env python3
"""Trim LiteLLM's model_prices_and_context_window.json to the models Sotto's tracked agents use.

Usage: python3 -I scripts/trim_pricing.py <litellm.json> <litellm-commit> > data/pricing.json

Keeps only per-token text prices (base, long-context tiers, cache read/write, 1-hour cache write,
priority tier) for Anthropic Claude, OpenAI GPT/o-series/Codex and Google Gemini chat models.
Claude models that LiteLLM now lists only under Bedrock ids get their bare name back, because
Claude Code logs bare ids and Bedrock lists them at Anthropic's prices.
"""

import datetime
import json
import re
import sys

KEEP = re.compile(
    r"^(input_cost_per_token|output_cost_per_token|cache_read_input_token_cost|"
    r"cache_creation_input_token_cost|cache_creation_input_token_cost_above_1hr)"
    r"(_above_\d+k_tokens)?(_priority)?$"
)
FAMILY = re.compile(r"^(claude-|gpt-4\.1|gpt-5|o3|o4-mini|codex-|gemini-)")
SKIP = re.compile(r"(image|audio|tts|embedding|live|realtime|robotics|search|deep-research|computer-use|nano-banana|cyber|chat-latest|-exp-)")
BEDROCK = re.compile(r"^(?:[a-z]{2,6}\.)?anthropic\.(claude-[a-z0-9.-]+?)-v\d+:\d+$")


def prices(entry):
    out = {k: v for k, v in sorted(entry.items()) if KEEP.match(k) and isinstance(v, (int, float))}
    return out if "input_cost_per_token" in out and "output_cost_per_token" in out else None


def main():
    source, commit = sys.argv[1], sys.argv[2]
    data = json.load(open(source))
    models = {}
    aliases = {}
    for name, entry in data.items():
        if not isinstance(entry, dict) or "/" in name or not FAMILY.match(name) or SKIP.search(name):
            continue
        if "alias_of" in entry:
            aliases[name] = entry["alias_of"]
            continue
        if entry.get("mode") not in ("chat", "responses"):
            continue
        if entry.get("litellm_provider") not in ("anthropic", "openai", "gemini", "vertex_ai-language-models"):
            continue
        row = prices(entry)
        if row:
            models[name] = row
    for name, entry in data.items():
        match = BEDROCK.match(name) if isinstance(entry, dict) else None
        if match and match.group(1) not in models:
            row = prices(entry)
            if row:
                models[match.group(1)] = row
    for name, target in aliases.items():
        if target in models:
            models[name] = models[target]
    out = {
        "source": "https://github.com/BerriAI/litellm/blob/main/model_prices_and_context_window.json",
        "license": "MIT",
        "commit": commit,
        "snapshot": datetime.date.today().isoformat(),
        "models": dict(sorted(models.items())),
    }
    # Biome's JSON formatter writes exponents without leading zeros (1e-6, not 1e-06).
    text = re.sub(r"e([+-])0+(\d)", r"e\1\2", json.dumps(out, indent=2))
    sys.stdout.write(text + "\n")


main()
