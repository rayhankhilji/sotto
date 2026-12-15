# Sotto research corpus

## The 10 findings that matter most for the compiler

1. **Lead with the outcome.** 80 of the 82 real showcase build briefs name the artifact and where it runs in the first sentence. OpenAI's current guidance gives the same three parts: "describe the result you need, how to verify it, and which decisions the model can make on its own."
2. **The ramble's vivid, sensory phrases are the payload. Keep them.** 59% of briefs describe light, materials, colour or sound in concrete terms ("light up a wall the sun never touches") rather than with quality adjectives.
3. **Jargon is rare and chosen carefully.** The median brief uses one technical term, 30 of 82 use none, and 73 of 82 use three or fewer. Add a term only when it settles an architectural choice (realtime vs baked, procedural vs authored, which engine).
4. **Name the cliché to avoid.** 43% scope by contrast ("a visual experiment, not a scientific dashboard"; "no detective gimmicks").
5. **End with checks written against this product.** Verification comes last (median position 90% through the brief). The strong versions name the actual flows to test, and the best ones add an observable quality bar ("the view back should be as convincing as the opening shot"). Anthropic, OpenAI and Google all now say the biggest lever for agents is "give it a check to run".
6. **Follow-ups use a fixed shape.** Symptom → change → what to preserve (41% say "keep/preserve") → how to show me (same viewpoint, A/B).
7. **Leave out persona, "think step by step" and CAPS.** None of the 238 builder prompts use them. The vendor docs now say reasoning depth is set by the effort / `thinking_level` parameter, and that shouted emphasis makes models over-apply rules (Claude Code docs, Fable 5.2 docs).
8. **Format differs by target.** Claude: XML tags around pasted or repo context. OpenAI/Codex: Markdown sections *Goal / Context / Constraints / Done when*. Gemini: XML or Markdown, but one style per prompt, constraints first and the question last. Cursor: persistent guidance goes in `.mdc` rules.
9. **Scope controls are per-model.** Sonnet 5.5 adds unrequested tests and docs. GPT-6 over-tests small changes and stops to ask. Fable 5.2 widens its scope if told it "owns" the code. Opus 5.5 stops early in unattended loops. The compiler needs a model-specific scope or continuation clause.
10. **Be careful what you learn from.** Many showcase prompts are labelled "reconstructed" (retrospective rewrites). 193 of the step "prompts" are templated summaries rather than prompts, and two authors wrote 47 of the 82 briefs. Use the corpus as a style target, not as causal evidence.

## Files

| File | What it is |
|---|---|
| `showcase.jsonl` | 113 projects, one JSON object each: name, url, slug, models, products, technologies, use_cases, author, tagline, live_links, `starter_prompt` (the Codex deeplink text behind "Copy starter prompt"), `starter_prompt_kind` (`build_brief` / `setup_boilerplate` / null), and `steps[]` (title, notes, prompts, result captions, `evidence` label from the page). |
| `prompt-patterns.md` | Ranked patterns with counts, quotes and links; follow-up patterns; the order elements appear in; anti-patterns; caveats. |
| `model-profiles.md` | Claude, OpenAI/Codex, Gemini and Cursor prompting differences, with a vendor-doc link for every claim. |
| `scripts/code_patterns.py` | Reproduces the pattern counts: `python3 scripts/code_patterns.py showcase.jsonl`. |

How the corpus was collected: the pages are server-rendered Astro. The data was decoded from the `ShowcaseConversation` island's `props` JSON, which uses Astro's `[type, value]` encoding. The starter prompt is the `prompt` query parameter of the "Try in Codex" deeplink. Pages were fetched one at a time with a 1.5 s delay and a descriptive User-Agent; all 113 returned HTTP 200. Playwright was not needed.

## Public sources of real agent prompts worth mining next

All links checked on 2026-12-15. "git" means the repository was confirmed with `git ls-remote`, and file paths were confirmed with `git ls-tree` on `main`. github.com web pages could not be fetched from this sandbox.

**Vendor-authored prompts used in production**
- https://github.com/openai/codex (git): Codex's shipped per-model system prompts (`codex-rs/core/gpt_5_2_prompt.md`, `gpt-5.2-codex_prompt.md`, `codex-rs/models-manager/prompt.md`), the `/init` AGENTS.md generator prompt (`codex-rs/tui/assets/prompt_for_init_command.md`), and the skill samples including `openai-docs/references/prompting-guide.md` and `imagegen/references/prompting.md`.
- https://github.com/anthropics/claude-code (git): Anthropic's own slash-command prompts (`.claude/commands/triage-issue.md`, `dedupe.md`, `commit-push-pr.md`) and the Claude-driven GitHub workflows.
- https://github.com/anthropics/skills (git), https://github.com/openai/skills (git), https://github.com/google-gemini/gemini-skills (git; `skills/gemini-api-dev/SKILL.md` fetched, HTTP 200): skill files written by the vendors.
- https://github.com/google-gemini/demolab (git): includes the `gemini-frontend-design` skill cited in the Gemini 4 Carbon guide.
- https://github.com/google-gemini/gemini-cli (git; root `GEMINI.md` fetched, HTTP 200): a real GEMINI.md from a large repo.
- https://developers.openai.com/cookbook/articles/codex_exec_plans: the PLANS.md execution-plan template that Codex best practices points to.
- https://developers.openai.com/cookbook/examples/gpt-5/codex_prompting_guide: a full recommended Codex starter system prompt. It was written for gpt-5.3-codex, so treat it as legacy.
- https://claude.com/resources/articles/improving-frontend-design-through-skills: Anthropic's frontend-design skill write-up, linked from the Claude best-practices page.

**Engineering write-ups by vendors**
- https://www.anthropic.com/research/building-effective-agents
- https://www.anthropic.com/research/effective-context-engineering-for-ai-agents
- https://www.anthropic.com/research/writing-tools-for-agents
- https://platform.claude.com/cookbook
- https://developers.openai.com/api/docs/guides/image-prompting and https://aistudio.google.com/docs/genie-prompting.md: asset-prompting guides. These matter because 16% of showcase starters generate a concept image first.

**Builders and tools for the same audience (non-specialists vibe-coding)**
- https://docs.lovable.dev/prompting/prompting-one: Lovable's prompting handbook, aimed at non-engineers.
- https://ampcode.com/docs (redirected from /manual): Amp's agent manual.
- https://harper.blog/2025/02/16/my-llm-codegen-workflow-atm/: spec → plan → prompts workflow.
- https://simonwillison.net/2025/Mar/11/using-llms-for-code/ and https://simonwillison.net/tags/prompt-engineering/
- https://agents.md and https://agentskills.io/home: the open AGENTS.md and Agent Skills formats. Real-world files from many repos can be found through these.

**Community collections (lower signal; check provenance before using)**
- https://github.com/x1xhlol/system-prompts-and-models-of-ai-tools (git): collected or leaked tool system prompts. These are unofficial, so do not treat them as vendor guidance.
- https://github.com/github/awesome-copilot (git) and https://github.com/PatrickJS/awesome-cursorrules (git): community instruction and rule files.
