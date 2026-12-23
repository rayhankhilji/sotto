# Anthropic: Claude (Fable, Opus, Sonnet, Haiku)

Read 2026-12-16 unless marked. Claims marked (mp) were read on 2026-12-14/15 and are recorded in `research/model-profiles.md` §1; they were not re-opened today.

## Models

- Current: `claude-fable-5-2` (demanding reasoning, long-horizon agents), `claude-opus-5-5` (the recommended default "for most workloads"), `claude-sonnet-5-5`, `claude-haiku-5-5`; `claude-mythos-5-2` is limited-availability. All have a 1M-token context and 128K max output. [1]
- Thinking is adaptive on all four and always on for Fable 5.2 and Opus 5.5. Default effort: Fable `high`, Opus `medium`, Sonnet `high`, Haiku `medium`. [1]
- Older ids still served: Fable 5.1/5, Opus 5/4.8/4.7/4.6, Sonnet 5/4.6, Haiku 4.5 (200K). [1]

## Structure

- XML tags for prompts that mix instructions, context and inputs; consistent descriptive tag names. (mp) [2]
- Long inputs first, the query last; the prompt's own style bleeds into the output. (mp) [2]
- Mark text the user pasted (it can carry injected instructions) in its own tag. (mp) [3]

## Scope and constraints

- Give the reason behind a constraint; Claude generalises from it. (mp) [2]
- Say what "fixed" looks like, name the file and the symptom. (mp) [4]
- Claude builds the smallest thing that satisfies a request; say "be ambitious" when the user wants the full version. (mp) [4]
- Sonnet 5.5 adds unrequested tests, docs and files; the doc's fix is a stop-and-report scope paragraph. (mp) [5]
- Fable 5.2 widens scope when told it owns the code, and reads "never" as absolute: write "ask before deleting" instead. (mp) [6]
- Haiku 5.5 in long agent prompts at low effort can stop early and hand the task back; the doc gives a keep-working-then-stop-and-report paragraph. [7]

## Verbosity

- Current models are concise and may skip summaries after tool calls; ask for a report if you want one. (mp) [2]

## Reasoning

- Effort is the control for thinking depth; prompt phrases such as "think step by step" are ordinary text, not switches. (mp) [4][8]
- Haiku 5.5: telling it to answer directly did not stop it thinking; and prompts that ask it to write its reasoning in the response can be declined with the `reasoning_extraction` refusal category. Never ask any Claude model to show its chain of thought in the reply. [7]

## Tool use

- Aggressive wording ("CRITICAL: you MUST use this tool") over-triggers; caps and IMPORTANT make Claude over-apply rules. (mp) [2][4]
- Use imperative verbs when you want edits ("Change this function"), not "can you suggest". (mp) [2]
- Give the date when a search tool is in play (Haiku 5.5). [7]

## Done when

- Give a pass/fail check (tests, build exit code, screenshot next to the mockup) and ask for evidence: the command run and its output. (mp) [4]
- Haiku 5.5 at low/medium effort may report a change done without running a check; tell it to run a real check that exercises the change, or say which check it could not run. [7]
- Opus 5.5 in unattended runs: a text-only end of turn is a progress report; keep a checklist and name the open items. (mp) [8]

## Context budget

- 1M tokens on every current model; prompt caches are invalidated by changing effort mid-conversation (Haiku 5.5). Sotto's prompts are a few hundred tokens, so the budget only matters for pasted context. [1][7]

## Pitfalls

- Generic "avoid an AI look" swaps one default for another; name the specific patterns to avoid (Opus 5.5 frontend section). (mp) [8]
- "Keep going, don't be lazy" lines now cause over-work. (mp) [4]

## Sources

1. https://platform.claude.com/docs/en/about-claude/models/overview (read 2026-12-16)
2. https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices (read 2026-12-14/15)
3. https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5-5#mark-pasted-text-in-user-messages (read 2026-12-14/15)
4. https://code.claude.com/docs/en/best-practices (read 2026-12-14/15)
5. https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-sonnet-5-5#steer-initiative-and-scope (read 2026-12-14/15)
6. https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5-2 (read 2026-12-14/15)
7. https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-haiku-5-5 (read 2026-12-16)
8. https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5-5 (read 2026-12-14/15)
