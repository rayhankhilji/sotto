# Devin (web, app.devin.ai)

Read 2026-12-16.

## Detection

- Host `app.devin.ai` (HTTP 200 on 2026-12-16). Window title ends "Devin" (assumed; not verified). [1]

## Models

- Not published (Cognition SWE-1.x and frontier models; providers/cognition.md).

## Context files

- Skills (`SKILL.md` committed to repos or written in the web app); knowledge. AGENTS.md is not mentioned in the prompting guide; Devin Desktop reads it. [2][3]

## Prompt format

- "As specific as possible", like a spec for a coworker: repository and purpose, step-by-step parts, clear success criteria, references to existing code or patterns; make the key decisions; split large work into verifiable sub-tasks with checkpoints; let Devin test its own work (run the app, screenshots at several widths); give designs for visual work, since "Devin won't invent aesthetics". [2]

## Pitfalls

- Vague goals ("look better", "improve performance") produce unintended results. [2]

## Unknowns

- Model.

## Sources

1. curl -I https://app.devin.ai (2026-12-16)
2. https://docs.devin.ai/essential-guidelines/instructing-devin-effectively (read 2026-12-16)
3. https://docs.devin.ai/desktop/devin-desktop-faq (read 2026-12-16)
