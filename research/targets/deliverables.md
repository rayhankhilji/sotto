# Deliverables: what a prompt can ask each kind of tool to hand back

Read 2026-12-16 unless marked. The harness notes say what each tool can do (open the repo, edit files, run commands). This note turns that into what the prompt should ask for, because the same ramble needs a different deliverable in a terminal agent, a chat tab and an app builder. `catalog/targets.json` gives every target a `capability` (`tools`, `deliverable`) that cites a section here, and the `deliverables` list in that file holds the clause each one adds.

## repo

Agents that open the repo, edit files and run commands: Claude Code, Codex, Gemini and Antigravity CLI, Qwen Code, Grok Build, Cursor, Devin Desktop and CLI, Cline, OpenCode, Kimi Code, Copilot, and the desktop shells that run them (T3 Code, Paradev, Conductor).

- Vendors ask for a check the agent can run, and for its output as evidence: "give a check to run and ask for its output" (Anthropic, mp) [1]; Codex can run the test-and-review loop "only if it knows what 'good' looks like", so the prompt carries Done when (OpenAI, mp) [2]; Devin should "test its own work" (Cognition) [3].
- So the deliverable is the change made in place plus the checks run. Read-only work (research, docs review) gets no "make the change" line: the research clause already says not to change files.

## pull-request

Cloud agents that work in their own copy of the repo and hand back a branch or pull request: Codex cloud, Devin web, Jules, Claude Code on the web.

- Codex cloud: each task runs in its own workspace; you review the changed files and "commit or open a pull request when you're ready" [4]. Jules works on a branch you pick and asks you to approve a plan before changing code [5]. Devin: split large work into verifiable sub-tasks and let it test its own work [3].
- So the deliverable is a reviewable branch: the change, the checks run in its workspace, and a description of what changed and how it was verified. Nobody is watching the run, so the prompt says that up front.

## reply

Chat tabs and chat apps without file tools: ChatGPT (web and Classic), Claude and Gemini chat, AI Studio, DeepSeek, Qwen, Kimi, Z.ai, MiniMax, Grok, Perplexity, Mistral, Copilot web, T3 Chat, LM Studio, Ollama.

- These tools cannot see or edit the user's files and cannot run the project's checks (harness notes, Surface). A prompt that asks them to "edit `src/player.ts`" or "run the tests" asks for something they cannot do.
- Vendors say to state the output you expect: describe "the result you need, how to verify it" and give reasoning models "an output contract" (OpenAI, mp) [2]; "spell out the task, constraints and expected output format" (SpaceXAI) [6]; ask for a specific output shape (Meta) [7].
- Chat canvases run what they are given as a whole: ChatGPT's canvas renders React and HTML in a sandbox and runs Python from the canvas [8]; Gemini's canvas previews HTML and React (press, third party) [9]. One self-contained file is the deliverable these surfaces can show; several files must each be given in full under their path so the user can save them.
- So the deliverable is complete, runnable code in the reply (one file where that works, otherwise every file in full with its path) and the exact steps to run it. Work that isn't code gets the whole artifact in the reply (the full document; a shot list for a video; the palette and type as named values for a brand).

## builder

App builders that own the project, its stack and its preview: Lovable, Bolt, v0, Replit.

- Lovable: plan first, build one component at a time, say what to change and what to leave untouched [10]. Bolt: one feature at a time, small specific requests, say what changes and what stays [11]. v0: name the stack and design preferences and build incrementally [12]. Replit: plain language, plan first for complex work [13].
- The builder picks and runs the stack itself; the user does not run commands locally. So the deliverable is the change built inside the builder's project and preview, in small steps, with what changed and what stayed.

## Sources

1. https://code.claude.com/docs/en/best-practices (read 2026-12-14/15, mp)
2. https://developers.openai.com/api/docs/guides/prompt-engineering and research/targets/providers/openai.md (read 2026-12-14/15, mp)
3. https://docs.devin.ai/essential-guidelines/instructing-devin-effectively (read 2026-12-16)
4. https://learn.chatgpt.com/docs/cloud (read 2026-12-16)
5. https://jules.google/docs (read 2026-12-16)
6. https://docs.grok.com/developers/model-capabilities/text/best-practices (read 2026-12-16)
7. research/targets/providers/meta-local.md (Meta prompting guide, read 2026-12-16)
8. https://help.openai.com/en/articles/9930697 (search result summary of the canvas help article, 2026-12-16; the article URL itself returned 404 to a direct fetch)
9. https://www.unite.ai/?p=505335 and https://www.producthunt.com/p/gemini-personalization/gemini-canvas (search results, 2026-12-16; press and third party, launch-era)
10. https://docs.lovable.dev/prompting/prompting-one (read 2026-12-16)
11. https://support.bolt.new/best-practices/prompting-effectively (read 2026-12-16)
12. https://v0.app/docs/text-prompting (read 2026-12-16)
13. https://docs.replit.com/replitai/agent (read 2026-12-16)
