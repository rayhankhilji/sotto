# DeepSeek: V4 (Pro, Flash) and the R-series lineage

Read 2026-12-16.

## Models

- API ids: `deepseek-flash` (serves DeepSeek-V4.1-Flash-1214) and `deepseek-v4-pro` (V4-Pro-0813). Both: 1M context, 384K max output, thinking on by default with a non-thinking mode. Legacy `deepseek-v4-flash` routes to Flash. [1]
- The `deepseek-chat` / `deepseek-reasoner` aliases were retired on 2026-07-24 per the AI SDK provider docs (third party). [6]
- R-series (`deepseek-r1`, `deepseek-r2`, the retired `deepseek-reasoner` alias) still runs in BYOK harnesses (Cline, OpenCode, OpenRouter). The R1 paper: it "is sensitive to prompts", "few-shot prompting consistently degrades its performance", and users should "directly describe the problem and specify the output format using a zero-shot setting"; it can mix Chinese and English in other languages. [8] Sotto's prompts are zero-shot already; R-series targets get an explicit line on what to report.
- The DeepSeek chat's picker label "DeepSeek-V4" is read as V4 Pro (the flagship); "Flash" in a label or id means V4.1 Flash.
- Open weights: V4-Pro is 1.6T total / 49B active, three modes: Non-think, Think High, Think Max (Think Max wants at least 384K context). [2]

## Structure

- No vendor guidance on XML vs Markdown. Unknown; default to plain Markdown.

## Scope and constraints

- R1 guidance (the lineage of today's thinking modes): put all instructions in the user prompt, no system prompt. [3] Whether this still applies to V4 is not stated in V4 docs. Sotto's output is a user turn, so it is compatible either way.

## Verbosity

- Not covered. Unknown.

## Reasoning

- Thinking is controlled with `thinking` / `reasoning_effort` (low/high/max); temperature has no effect in thinking mode. [4]
- R1's model card recommended "reason step by step" only for math prompts. [3] Not applied to coding prompts.

## Tool use

- With tools, earlier `reasoning_content` must be passed back or the API returns 400 (harness concern). [4]

## Done when

- No vendor guidance. Generic convention applies.

## Context budget

- 1M tokens. [1]

## Pitfalls

- Community reports on V4-Pro: raw safety tags and DSML tool-call markup leaking into output; positivity bias in creative writing. Unverified community discussion. [5]
- DeepSeek Harness (the vendor's own agent app) shows "DeepSeek-V41-Flash High" in its picker. [7]

## Sources

1. https://api-docs.deepseek.com/quick_start/pricing (read 2026-12-16)
2. https://huggingface.co/deepseek-ai/DeepSeek-V4-Pro (read 2026-12-16)
3. https://huggingface.co/deepseek-ai/DeepSeek-R1 (Usage Recommendations, read 2026-12-16)
4. https://api-docs.deepseek.com/guides/thinking_mode (read 2026-12-16)
5. https://huggingface.co/deepseek-ai/DeepSeek-V4-Pro/discussions (search results, 2026-12-16; community)
6. https://ai-sdk.dev/providers/ai-sdk-providers/deepseek (search result, 2026-12-16; third party)
7. https://www.deepseek.com/harness/ (read 2026-12-16)
8. https://arxiv.org/html/2501.12948 (DeepSeek-R1 paper, section 6 Limitations, read 2026-12-17)
