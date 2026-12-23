# Crush (terminal)

Read 2026-12-16.

## Detection

- Process `crush` (existing match). [1]

## Models

- Charm's Hyper (open-weight models) plus Anthropic, OpenAI, Gemini, OpenRouter, Bedrock, Vertex, local and custom compatible APIs. [2]

## Context files

- Default context paths in source: `.github/copilot-instructions.md`, `.cursorrules`, `.cursor/rules/`, `CLAUDE.md`, `CLAUDE.local.md`, `GEMINI.md`, `CRUSH.md` (and case variants, `.local`), `AGENTS.md`. [3]

## Prompt format

- No vendor guide. By model.

## Pitfalls

- None specific.

## Unknowns

- None.

## Sources

1. apps/mac/Sources/SottoKit/Detection/AppDetection.swift (repo)
2. https://raw.githubusercontent.com/charmbracelet/crush/main/README.md (read 2026-12-16)
3. https://raw.githubusercontent.com/charmbracelet/crush/main/internal/config/config.go (`defaultContextPaths`, read 2026-12-16)
