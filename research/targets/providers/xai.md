# SpaceXAI (formerly xAI): Grok

Read 2026-12-16. xAI became SpaceXAI in July 2026 per press coverage [5]; docs moved from docs.x.ai to docs.grok.com (301 redirects observed).

## Models

- `grok-4.7`: "frontier model built for coding, agentic tasks, and knowledge work"; 500K context; text and image in. `reasoning_effort` low/medium/high (default)/xhigh. Grok 4.7 Fast exists only inside Grok Build. [1]
- Release notes (read 2026-12-17): `grok-4.5` (July 2026, also on grok.com, X and the apps), `grok-4.6` (August 2026), `grok-4.7` (September 2026); `grok-build-0.1` reached end of life on 2026-11-19. Each gets its own catalog entry with the same xAI guidance; none of them documents model-specific prompting. [6]
- Grok 5: no xAI release note, model page or API id as of 2026-12-17; third-party pages call it unreleased or in limited beta (unverified). [6][7] A "Grok 5" label (the mac picker fixture uses one) resolves to the Grok family entry, which carries the same xAI guidance; add an entry when xAI documents it.
- Grok Build's model setting is configurable; the settings reference's example default is `"grok-build"`, and the picker can include BYOK models. [2]
- `grok-code-fast-1` (2025) had a dedicated prompt guide; its URL now 404s on docs.grok.com, so its tips are not used here. [3]

## Structure

- The API best-practices page gives no XML-vs-Markdown guidance. It says to spell out the task, constraints and expected output format, and to put static content first for caching. [4]

## Scope and constraints

- State the task, constraints and output format directly. [4] Sotto gives Grok agents one line on what to report when they finish; in chats the deliverable line states the output.

## Verbosity

- Not covered by the vendor. Unknown.

## Reasoning

- "Set the effort explicitly on every request"; the prompt is not the reasoning control. [4]

## Tool use

- Pass reasoning and function-call items back exactly as received in agent loops. Harness concern, not a prompt concern. [4]

## Done when

- No vendor guidance. Use the generic check-to-run convention.

## Context budget

- 500K tokens. [1]

## Pitfalls

- The vendor publishes almost no prompting guidance for Grok 4.7; treat Grok targets with the generic Markdown profile and plain, direct instructions. This is a gap, not a finding.

## Sources

1. https://docs.grok.com/developers/grok-4-7 (read 2026-12-16)
2. https://docs.grok.com/build/settings/reference (read 2026-12-16)
3. https://docs.x.ai/docs/guides/grok-code-prompt-engineering → https://docs.grok.com/docs/guides/grok-code-prompt-engineering, HTTP 404 (checked 2026-12-16)
4. https://docs.grok.com/developers/model-capabilities/text/best-practices (read 2026-12-16)
5. https://thenextweb.com/news/grok-build-cursor-rename-spacexsi-agents-window (search result, 2026-12-16; press, not vendor)
6. https://docs.grok.com/docs/release-notes.md (redirected from docs.x.ai, read 2026-12-17)
7. https://www.orcarouter.ai/blog/grok-5-release-date and https://unanswered.io/guide/is-grok-5-available (search results, 2026-12-17; third party, unverified)
