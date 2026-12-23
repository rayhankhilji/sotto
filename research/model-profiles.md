# Model profiles: how to prompt each target

Sources are official vendor docs only. I opened every one of them on 2026-12-14/15 and checked each claim against the page text. A claim I could not confirm on the page was dropped. Link shorthands used below:

**Anthropic**
- [BP] Prompting best practices: https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices (docs.claude.com redirects here)
- [Opus5.5] https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5-5
- [Sonnet5.5] https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-sonnet-5-5
- [Fable5.2] https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5-2
- [CC-BP] Claude Code best practices: https://code.claude.com/docs/en/best-practices
- [CC-Mem] CLAUDE.md / memory: https://code.claude.com/docs/en/memory

**OpenAI**
- [OAI-PE] Prompt engineering: https://developers.openai.com/api/docs/guides/prompt-engineering
- [GPT6.3] https://developers.openai.com/api/docs/guides/latest-model/gpt-6.3-astra
- [GPT6.2] https://developers.openai.com/api/docs/guides/latest-model/gpt-6.2-astra
- [GPT6] https://developers.openai.com/api/docs/guides/latest-model/gpt-6-astra
- [OAI-Reason] https://developers.openai.com/api/docs/guides/reasoning
- [OAI-FE] Frontend prompt instructions (written for GPT-5.5): https://developers.openai.com/api/docs/guides/frontend-prompt
- [Codex-BP] Codex best practices: https://learn.chatgpt.com/guides/best-practices
- [Codex-Prompting] https://learn.chatgpt.com/docs/prompting
- [Codex-6.2] Prompting GPT-6.2 in Codex: https://learn.chatgpt.com/guides/prompting-gpt-6-2-astra
- [AGENTS] Custom instructions with AGENTS.md: https://learn.chatgpt.com/docs/agent-configuration/agents-md

**Google**
- [Gem-PS] Prompt design strategies: https://aistudio.google.com/docs/prompting-strategies (ai.google.dev/gemini-api/docs/prompting-strategies returns a 301 to this page)
- [Neon] https://aistudio.google.com/docs/whats-new-gemini-4-neon
- [Carbon] https://aistudio.google.com/docs/whats-new-gemini-4-carbon
- [Carbon-Guide] https://aistudio.google.com/learn/gemini-4-carbon-developer-guide
- [GEMINI.md] https://geminicli.com/docs/cli/gemini-md/

**Cursor**
- [Rules] https://cursor.com/docs/context/rules now redirects to <https://docs.grok.com/build/agents-window/rules>. The product there is called "Grok Build", but it still uses `.cursor/rules/*.mdc`.
- [Cur-Prompt] https://docs.grok.com/build/agents-window/agent/prompting

---

## At a glance

| | Claude (Claude Code) | OpenAI GPT-6.x / Codex | Gemini 3/4 | Cursor (Grok Build) |
|---|---|---|---|---|
| Delimiters | XML tags for mixed content [BP] | Markdown sections + XML for content blocks [OAI-PE] | XML *or* Markdown, but one style per prompt [Gem-PS] | Markdown rules with YAML frontmatter [Rules] |
| Goal statement | Say what "fixed" looks like; name the file and the symptom [CC-BP] | "describe the result you need, how to verify it, and which decisions the model can make on its own" [OAI-PE] | State the goal clearly and concisely; agree success criteria before long runs [Gem-PS][Carbon-Guide] | n/a (rules = persistent context) |
| Reasoning control | `effort` parameter; prompt phrases don't raise it [CC-BP][Opus5.5] | `reasoning.effort` [OAI-Reason] | `thinking_level` [Neon][Carbon] | model picker [Cur-Prompt] |
| Verification | Give it a pass/fail check; ask for evidence [CC-BP] | "Done when" in the prompt; tests + review [Codex-BP] | Test suite, logs, screenshots, baseline script [Carbon-Guide] | — |
| Repo instructions | `CLAUDE.md` (<200 lines); reads `AGENTS.md` if no CLAUDE.md [CC-Mem] | `AGENTS.md` layered root→cwd, 32 KiB default cap [AGENTS] | `GEMINI.md`, filename configurable to `AGENTS.md` [GEMINI.md] | `.cursor/rules/*.mdc` (<500 lines) or `AGENTS.md` [Rules] |

---

## 1. Anthropic Claude (current: Fable 5.2, Opus 5.5, Sonnet 5.5, Haiku 5.5)

**Structure**
- XML tags help Claude parse prompts that mix instructions, context, examples and variable inputs. Use consistent, descriptive tag names and nest them where the content has a hierarchy. [BP](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices#structure-prompts-with-xml-tags)
- Use numbered or bulleted steps when order or completeness matters. [BP](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices#be-clear-and-direct)
- For 20k+ token inputs, put long documents at the top and the query at the end ("Queries at the end can improve response quality by up to 30 percent in tests"). Wrap each document in `<document>` tags with `<source>` subtags. [BP](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices#long-context-prompting)
- The style of the prompt bleeds into the output. Removing markdown from the prompt can reduce markdown in the response. Say what to do rather than what not to do. [BP](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices#control-the-format-of-responses)

**How to state goals**
- Treat Claude as a "brilliant but new employee who lacks context on your norms and workflows". If you want more than the task strictly requires, ask for it explicitly. [BP](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices#be-clear-and-direct)
- Give the *why* behind a constraint. In the docs' example, never using ellipses is explained by text-to-speech, and "Claude can generalize from the explanation." [BP](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices#add-context-to-improve-performance)
- In Claude Code: name the file, describe the symptom, and say what "fixed" looks like. Example: "users report login fails after the session times out. look at token refresh in src/auth/, write a failing test that reproduces it, then fix it". State any preference between two reasonable approaches up front. [CC-BP](https://code.claude.com/docs/en/best-practices#write-a-specific-prompt)
- "be ambitious" still helps. Claude tends to build the smallest thing that satisfies a request, so say so when you want edge cases and follow-ons handled. [CC-BP](https://code.claude.com/docs/en/best-practices#write-a-specific-prompt)
- Use imperative verbs when you want changes made. "Can you suggest some changes" tends to produce suggestions; "Change this function..." produces edits. [BP](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices#tool-usage)
- When the spec is fuzzy, have Claude interview you and write a `SPEC.md`, then build from it in a fresh session. [CC-BP](https://code.claude.com/docs/en/best-practices#brainstorm-with-claude-first)

**Examples and roles**
- 3–5 examples that are relevant, diverse and wrapped in `<example>`/`<examples>` tags. [BP](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices#use-examples-effectively)
- A role in the *system prompt* focuses behaviour, and "Even a single sentence makes a difference". [BP](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices#give-claude-a-role)

**Verbosity**
- The latest models are more concise and may skip summaries after tool calls. Ask for a summary if you want one. [BP](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices#communication-style-and-verbosity)

**Thinking / reasoning controls**
- On Fable 5.x and Opus 5.5, thinking is always on and adaptive. [BP](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices#leverage-thinking-and-interleaved-thinking-capabilities)
- On Opus 5.5, `effort` is the main control and defaults to `medium`. "Lowering effort reduces thinking ... more reliably than prompt instructions do." In chat, consider removing "think carefully" lines. [Opus5.5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5-5#calibrate-effort)
- In Claude Code, "think step by step" and "be thorough" are "ordinary prompt text rather than keywords". `ultrathink` still requests deeper reasoning for a single turn. [CC-BP](https://code.claude.com/docs/en/best-practices#what-you-can-stop-doing)

**Agentic coding**
- Give Claude "something it can run that comes back pass or fail" (tests, build exit code, linter, a screenshot next to the mockup), and ask for *evidence*: the command it ran and the output. [CC-BP](https://code.claude.com/docs/en/best-practices#give-claude-a-check-to-run)
- When asking for a review, include "skip style". "A reviewer that's asked to find problems will always find *something*." [CC-BP](https://code.claude.com/docs/en/best-practices#review-against-your-spec)
- Sonnet 5.5 adds unrequested tests, docs and files, more so at higher effort. It may also check in early at low/medium effort. The doc supplies a scope paragraph ("When the work the user asked for is done and checked, stop and report. Don't add features, tests, files, docs, or refactors that weren't asked for.") and a verification paragraph for low effort. [Sonnet5.5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-sonnet-5-5#steer-initiative-and-scope)
- Fable 5.2 changes its behaviour when told it owns the code. With "You are the owner and long-term maintainer of this codebase", runs that consolidated duplicate code went from under 10% to about 75%. Output tokens rose 70–80%, and some runs made changes nobody asked for. Leave the sentence out when the user wants minimal change. [Fable5.2](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5-2#say-who-owns-the-code)
- Prompts are provided for these known failure modes: over-engineering, hard-coding to pass tests, and speculating about unopened code ("Never speculate about code you have not opened"). [BP](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices#overeagerness)
- Opus 5.5 unattended runs: a text-only end of turn is a progress report, not proof the task is done. Keep a checklist and send a short continuation naming the open items. [Opus5.5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5-5#unattended-agentic-runs)

**Known pitfalls**
- Aggressive wording causes overtriggering. Write "Use this tool when..." instead of "CRITICAL: You MUST use this tool when...". [BP](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices#tool-usage) Caps and IMPORTANT "mostly make Claude over-apply the rule". [CC-BP](https://code.claude.com/docs/en/best-practices#what-you-can-stop-doing)
- "Keep going, don't be lazy" lines now cause over-work. [CC-BP](https://code.claude.com/docs/en/best-practices#what-you-can-stop-doing)
- Fable 5.2 treats "never" as absolute. Write "ask for approval before deleting files", not "never delete files". Remove stale cautions from memory and notes. [Fable5.2](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5-2#keep-caution-from-piling-up)
- Frontend: a generic "avoid a generic AI look" just swaps one default for another. Name the specific patterns to avoid, for example "Do not use a cream or off-white background, italic accent words in headlines, numbered "01/02/03" section labels...". [Opus5.5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5-5#frontend-design-defaults)
- Text the user pastes can carry injected instructions. Wrap it in `<pasted_content id="...">` tags and add the system note from the doc. [Opus5.5](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5-5#mark-pasted-text-in-user-messages)

**CLAUDE.md conventions**
- Only write what Claude can't find in the repo, or would otherwise rediscover every session: exact test/typecheck/lint commands, misleading code, decisions that aren't in the repo, anything corrected twice. [CC-BP](https://code.claude.com/docs/en/best-practices#keep-claude-md-short)
- Keep each file under 200 lines and make instructions concrete and verifiable ("Run `npm test` before committing", not "Test your changes"). Group them under headers and bullets. Contradictions get resolved arbitrarily. [CC-Mem](https://code.claude.com/docs/en/memory#write-effective-instructions)
- Supports `@path` imports (up to 4 hops), `.claude/rules/` for path-scoped rules, and `CLAUDE.local.md` for personal notes. Claude Code reads `AGENTS.md` when no `CLAUDE.md`/`CLAUDE.local.md` exists. [CC-Mem](https://code.claude.com/docs/en/memory#agents-md)
- Rules that must have no exceptions belong in hooks or deny rules, not prose. [CC-BP](https://code.claude.com/docs/en/best-practices#deterministic-and-non-deterministic-instructions)

**Compiler rules for Claude targets:** wrap pasted or repo context in XML tags. Open with the goal plus the symptom or the success state. Name the check to run and ask for its output as evidence. Add "be ambitious" only if the user's ramble implies full scope. Add the Sonnet 5.5 stop-and-report paragraph when the user wants a minimal change. No caps, no "think hard", no "keep going".

---

## 2. OpenAI GPT-6.x and Codex (current: GPT-6.3 Astra is the flagship; Codex docs say to start most tasks on GPT-6.2 Sol and use GPT-6.3 Astra for changes that span packages)

**Structure**
- Use Markdown headers and lists to mark sections, and XML tags to delimit content such as reference docs. A developer message typically runs Identity → Instructions → Examples → Context, with context "usually best positioned near the end". [OAI-PE](https://developers.openai.com/api/docs/guides/prompt-engineering#message-formatting-with-markdown-and-xml)
- From GPT-6.2 on, top-level `instructions` are appended *after* `input`. Put reusable instructions in a `developer` message as the first input item so they can be cached. [GPT6.2](https://developers.openai.com/api/docs/guides/latest-model/gpt-6.2-astra#whats-new)

**How to state goals**
- "For GPT-6.3 Astra, describe the result you need, how to verify it, and which decisions the model can make on its own." [OAI-PE](https://developers.openai.com/api/docs/guides/prompt-engineering#prompting-current-models)
- Codex default prompt shape: **Goal, Context, Constraints, Done when.** [Codex-BP](https://learn.chatgpt.com/guides/best-practices#strong-first-use-context-and-prompts)
- "Start with the result, not a detailed list of steps... Describe a process when the process itself matters." Add "the one or two boundaries that matter most". [Codex-Prompting](https://learn.chatgpt.com/docs/prompting#describe-the-result-you-need)
- "Describe what you need the way you'd ask a colleague who knows the project, then tell Codex what you'll look for when you review the work". Example given: an icon that must be recognizable in a 24-pixel toolbar. [Codex-6.2](https://learn.chatgpt.com/guides/prompting-gpt-6-2-astra)
- Reasoning models do best with "a clear goal, strong constraints, and an explicit output contract without prescribing every intermediate step". For agentic work, define what counts as done and how to verify it. [OAI-Reason](https://developers.openai.com/api/docs/guides/reasoning#advice-on-prompting)
- Codex docs suggest dictating context by voice ("try using speech dictation ... rather than typing it"). [Codex-BP](https://learn.chatgpt.com/guides/best-practices#strong-first-use-context-and-prompts)

**Examples**
- Few-shot examples go in the developer message, with "a diverse range of possible inputs with the desired outputs". [OAI-PE](https://developers.openai.com/api/docs/guides/prompt-engineering#few-shot-learning)
- For visual work, provide or generate a reference image, then have the model "build the asset, render it, and refine it against the reference". [GPT6.2](https://developers.openai.com/api/docs/guides/latest-model/gpt-6.2-astra#frontend-design) [Codex-6.2](https://learn.chatgpt.com/guides/prompting-gpt-6-2-astra#give-codex-a-visual-reference-and-room-to-iterate)

**Verbosity and style**
- GPT-6.2 is "more concise and direct by default", so revisit "be concise" instructions. [GPT6.2](https://developers.openai.com/api/docs/guides/latest-model/gpt-6.2-astra#writing-style)
- GPT-6 Astra tends toward lists, tables and Markdown. The doc gives an anti-slop prompt, including "Do not use contrastive framing such as "X, not Y"". That line is about the *model's own writing*, not about how instructions are phrased. [GPT6](https://developers.openai.com/api/docs/guides/latest-model/gpt-6-astra#personality-and-writing-style)
- GPT-6.3: start from your existing prompt and try removing broad instructions about formatting, coding style and frontend design one at a time. [GPT6.3](https://developers.openai.com/api/docs/guides/latest-model/gpt-6.3-astra#prompting-best-practices)

**Reasoning controls**
- `reasoning.effort` takes model-dependent values from `none`/`minimal` up to `xhigh`/`max`. [OAI-Reason](https://developers.openai.com/api/docs/guides/reasoning#reasoning-effort) Treat it "as a tuning knob, not the primary way to recover quality". [OAI-Reason](https://developers.openai.com/api/docs/guides/reasoning#advice-on-prompting)
- GPT-6 Astra does not support `none`; use `low`. [GPT6](https://developers.openai.com/api/docs/guides/latest-model/gpt-6-astra#limitations) Start new GPT-6.2 integrations at `medium`. [GPT6.2](https://developers.openai.com/api/docs/guides/latest-model/gpt-6.2-astra#update-api-and-model-parameters)
- In Codex: Low for well-scoped tasks, Medium/High for complex changes or debugging, Extra High for long agentic work. [Codex-BP](https://learn.chatgpt.com/guides/best-practices#strong-first-use-context-and-prompts)

**Agentic coding**
- Plan first on hard or ambiguous tasks: Plan mode (`/plan`), "ask Codex to interview you", or a `PLANS.md` template. [Codex-BP](https://learn.chatgpt.com/guides/best-practices#plan-first-for-difficult-tasks)
- Ask Codex to write tests when needed, run the relevant checks, confirm the behaviour and review the diff. "Codex can do this loop for you, but only if it knows what 'good' looks like." [Codex-BP](https://learn.chatgpt.com/guides/best-practices#improve-reliability-with-testing-and-review)
- Have Codex review visual output "at the size people will actually see it", and "try the actions it's meant to support". [Codex-6.2](https://learn.chatgpt.com/guides/prompting-gpt-6-2-astra#give-codex-a-visual-reference-and-room-to-iterate)
- For unsupervised GPT-6.3 tasks, define how to verify the result and allow different approaches. If a blocker affects only part of the task, have it finish the rest. [GPT6.3](https://developers.openai.com/api/docs/guides/latest-model/gpt-6.3-astra#task-completion)
- For code-driven animation, say that WebGL or Blender are examples, not requirements, and ask it to check motion between frames ("a character's foot should stay planted until the next step"). [GPT6.3](https://developers.openai.com/api/docs/guides/latest-model/gpt-6.3-astra#code-driven-animation)
- Coding-style prompt for GPT-6.2: reuse existing logic, skip new tests unless requested, keep code human-readable, avoid unnecessary abstraction. [GPT6.2](https://developers.openai.com/api/docs/guides/latest-model/gpt-6.2-astra#coding-style)
- Frontend (written for GPT-5.5): build the actual usable experience as the first screen, not a marketing page; use real visual assets; verify Three.js scenes with Playwright screenshots. [OAI-FE](https://developers.openai.com/api/docs/guides/frontend-prompt)

**Known pitfalls**
- GPT-6 Astra is more likely to stop and ask. The doc suggests treating "can you...", "I want to...", "help me..." as instructions to act, and asking for approval only after preparing "a concrete, reviewable result". [GPT6](https://developers.openai.com/api/docs/guides/latest-model/gpt-6-astra#initiative-and-follow-through)
- GPT-6 Astra is "more sensitive to instructions contained in skills and other files, such as `AGENTS.md`". The doc strongly recommends auditing them. [GPT6](https://developers.openai.com/api/docs/guides/latest-model/gpt-6-astra#gpt-6-astra-behavior)
- GPT-6 over-tests small changes. Calibrate with "Do not write tests for reversible, low-impact changes that mirror the implementation." [GPT6](https://developers.openai.com/api/docs/guides/latest-model/gpt-6-astra#testing-and-verification)
- Long tasks can carry reasoning shorthand into the final answer. Ask for a self-contained final answer. [GPT6.2](https://developers.openai.com/api/docs/guides/latest-model/gpt-6.2-astra#writing-style)
- `apply_patch` may return "Done" even on failure, so validate patches. [OAI-PE](https://developers.openai.com/api/docs/guides/prompt-engineering#coding)

**AGENTS.md conventions**
- Discovery runs global (`~/.codex/AGENTS.override.md` or `AGENTS.md`), then each directory from the project root down to the cwd, at most one file per directory. Closer files override earlier ones because they come later. The combined cap is `project_doc_max_bytes`, 32 KiB by default. [AGENTS](https://learn.chatgpt.com/docs/agent-configuration/agents-md#how-codex-discovers-guidance)
- A good AGENTS.md covers layout, how to run, build/test/lint commands, conventions, do-not rules, and "What done means and how to verify work". Keep it short. When Codex repeats a mistake, ask it for a retrospective and update the file. [Codex-BP](https://learn.chatgpt.com/guides/best-practices#make-guidance-reusable-with-agentsmd)
- Keep it lean: include only what Codex can't infer from code, tests or docs, and "Leave routine decisions about how to do the work to Codex." [Codex-6.2](https://learn.chatgpt.com/guides/prompting-gpt-6-2-astra#keep-your-agentsmd-lean)

**Compiler rules for OpenAI targets:** Markdown headings (Goal / Context / Constraints / Done when). Describe the outcome plus "what I'll look for when I review it". Say explicitly which decisions the model may make alone. Treat named tools such as WebGL or Blender as examples, not requirements, unless the user insisted. Phrase requests as actions, not questions.

---

## 3. Google Gemini (current: Gemini 4 Carbon / Neon / Hydrogen; Gemini 3.x Flash)

**Structure**
- Be "precise and direct". Avoid "unnecessary or overly persuasive language". Use XML-style tags or Markdown headings, and "Choose one format and use it consistently within a single prompt". [Gem-PS](https://aistudio.google.com/docs/prompting-strategies#core-prompting-principles)
- Put essential constraints, the persona and the output format in the System Instruction or at the very beginning of the prompt. With long context, supply the context first, put the question "at the very *end*", and bridge with "Based on the information above...". [Gem-PS](https://aistudio.google.com/docs/prompting-strategies#core-prompting-principles)
- Define any ambiguous terms or parameters explicitly. [Gem-PS](https://aistudio.google.com/docs/prompting-strategies#core-prompting-principles)

**Verbosity**
- Gemini 3 models default to "direct and efficient answers". If you want detail, "you must explicitly request it". [Gem-PS](https://aistudio.google.com/docs/prompting-strategies#core-prompting-principles)

**Examples**
- "We recommend to always include few-shot examples in your prompts." Keep their formatting consistent. You can drop instructions if the examples make the task clear. [Gem-PS](https://aistudio.google.com/docs/prompting-strategies#few-shot)

**Thinking / reasoning controls**
- Gemini 3 and 4 think internally, so "it's generally not necessary to have the model outline, plan, or detail reasoning steps in the returned response". "Think very hard before answering" can help, at a token cost. [Gem-PS](https://aistudio.google.com/docs/prompting-strategies#enhancing-reasoning-and-planning)
- `thinking_level` is the main control. Neon supports `low`/`medium`/`high` (default)/`xhigh` [Neon](https://aistudio.google.com/docs/whats-new-gemini-4-neon#understanding-thinking-levels). Carbon supports `low`/`medium` (default)/`high` [Carbon](https://aistudio.google.com/docs/whats-new-gemini-4-carbon#understanding-thinking-levels).
- Gemini 4 and Gemini 3.6+ ignore `temperature`, `top_p` and `top_k`; remove them. Keep the defaults on earlier Gemini 3 models. [Gem-PS](https://aistudio.google.com/docs/prompting-strategies#model-parameters)

**Agentic coding**
- Before long runs: share the goal and ask Carbon to surface clarifying questions about edge cases and success criteria. Run a "pre-flight check" on tools and docs, then let it run to completion, pausing only before irreversible steps. [Carbon-Guide](https://aistudio.google.com/learn/gemini-4-carbon-developer-guide#1-align-on-intent-before-long-runs)
- Give it a way to verify its work: the test suite, runtime logs, browser screenshots, or a verification script with a recorded baseline that it re-runs in a loop. [Carbon-Guide](https://aistudio.google.com/learn/gemini-4-carbon-developer-guide#2-give-the-model-a-way-to-verify-its-work)
- Pass 1–2 concrete visual references, or have it write a short `DESIGN.md` covering typography, palette and layout rules. [Carbon-Guide](https://aistudio.google.com/learn/gemini-4-carbon-developer-guide#3-use-multimodal-references-and-our-frontend-design-skill)
- After a task, have it review where the session stalled and propose updates to `AGENTS.md` or skills. [Carbon-Guide](https://aistudio.google.com/learn/gemini-4-carbon-developer-guide#5-have-carbon-reflect-on-past-work)
- Agent prompts should steer these behaviours: decomposition, diagnosis depth, exhaustiveness, adaptability, persistence, risk assessment, ambiguity/permission handling, verbosity and precision. [Gem-PS](https://aistudio.google.com/docs/prompting-strategies#agentic-workflows)

**Known pitfalls**
- Mixed delimiter styles within one prompt; see the "choose one format" rule above. [Gem-PS](https://aistudio.google.com/docs/prompting-strategies#core-prompting-principles)
- Sampling parameters on newer models are ignored now and will return `400` "in a future release". [Gem-PS](https://aistudio.google.com/docs/prompting-strategies#model-parameters)

**GEMINI.md conventions (Gemini CLI)**
- Files load hierarchically: global `~/.gemini/GEMINI.md`, then workspace files and their parents, then just-in-time files when a tool touches a directory. All are concatenated and sent with every prompt. `@file.md` imports are supported. `context.fileName` can be set to read `AGENTS.md`. [GEMINI.md](https://geminicli.com/docs/cli/gemini-md/)

**Compiler rules for Gemini targets:** pick XML *or* Markdown and stay consistent. Put constraints first and the task last when context is long. Say how much detail you want. Ask it to surface clarifying questions or success criteria before long runs. Give a verification loop. Don't ask it to write out its reasoning.

---

## 4. Cursor (docs now served as "Grok Build"; `.cursor/rules` unchanged)

- There are four rule types: Project (`.cursor/rules`), User, Team, and `AGENTS.md`. Rule contents "are included at the start of the model context". [Rules](https://docs.grok.com/build/agents-window/rules)
- Project rules must be `.mdc` files with `description`/`globs`/`alwaysApply` frontmatter. "A plain `.md` file in `.cursor/rules` is ignored". `alwaysApply: true` means always included; `globs` auto-attach on matching files; description-only rules are pulled in by the agent when relevant; a rule with neither is included only when @-mentioned. [Rules](https://docs.grok.com/build/agents-window/rules#rule-anatomy)
- Best practices: keep rules under 500 lines, split them into composable rules, give concrete examples or referenced files, and "Reference files instead of copying their contents". Avoid copying whole style guides (use a linter instead), documenting common commands, rare edge cases, and duplicating code. "Add rules only when you notice Agent making the same mistake repeatedly." [Rules](https://docs.grok.com/build/agents-window/rules#best-practices)
- `AGENTS.md` is supported in the project root and in subdirectories. [Rules](https://docs.grok.com/build/agents-window/rules#agents-md)
- Prompting: @-mention files when you know they matter. "If you're not sure which files matter, skip it—Agent finds relevant files through its own search." For voice input: "Speak naturally, include technical details like file and function names, and review the transcription before sending." [Cur-Prompt](https://docs.grok.com/build/agents-window/agent/prompting)

**Compiler rules for Cursor targets:** add @-mentions only for files the repo context confidently identifies. Keep file and function names exact. If Sotto writes persistent guidance, emit an `.mdc` file with the correct frontmatter, or an `AGENTS.md`.

---

## 5. Where vendors disagree, and what the showcase corpus says

| Topic | Vendors | Showcase corpus (prompt-patterns.md) | Suggested compiler default |
|---|---|---|---|
| Persona/role | Claude: role in the system prompt helps [BP]; OpenAI: "Identity" section [OAI-PE]; Gemini: persona in the System Instruction [Gem-PS] | 0/82 task prompts use one | No persona in task prompts; only in system prompts Sotto controls |
| Few-shot | Gemini: "always" [Gem-PS]; Claude: 3–5 [BP]; OpenAI: diverse examples [OAI-PE] | No input→output examples; image references instead | Use examples only for format-critical outputs; use reference images or files for build tasks |
| Delimiters | Claude XML; OpenAI Markdown + XML; Gemini either, but consistent | Plain prose; Markdown only in long specs (14/82) | Prose for short briefs; target-native structure once a brief has 3+ sections or pasted context |
| "Think hard" | Claude Code: ordinary text, use effort [CC-BP]; Opus 5.5: remove from chat prompts [Opus5.5]; Gemini: "Think very hard" can help [Gem-PS]; OpenAI: effort is a knob [OAI-Reason] | 0/82 | Map to the effort / thinking_level setting, not to prompt text |
| Verification | All three: give a pass/fail check | 28% of briefs, always product-specific | Always add a "done when / verify by" line in the user's own terms |
