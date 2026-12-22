# 6. Which models to run on a 32 GB 780M-class box

Rule of thumb from [01-the-bandwidth-rule](01-the-bandwidth-rule.md): pick the smartest
**mixture-of-experts** model whose file fits in ~23 GB, then add speculative decoding.

## Recommended lineup (what the reference box serves)

Generation tok/s through the API, code / prose / short answer. Quality = a 60-item spot-check
(40 GSM8K math, 12 coding tasks with asserts, 8 tool calls; [method](09-benchmark-method.md)).
"—" = not spot-checked. Measured on llama.cpp b13527, Mesa 26.3.2, 2026-12-19 → 20.

| Pick for | Model (file) | Disk | Gen tok/s | Prompt pp2048 | Quality math / code / tools | Context |
|---|---|---|---|---|---|---|
| **Best answers** (default) | Qwen3.6-35B-A3B MTP UD-Q4_K_XL, gfx1103 fork, MTP n3 | 22.9 GB | **45 / 35 / 37** | 964 | 38 / 11 / 8 ¹ | 32K |
| **Best answers, fastest** | same file, gfx1103 fork + probabilistic drafting + draft-vocab shortlist, q8 KV | 22.9 GB | **54–57 / 42–44 / 34** (T0.6) | 964 | 38 / 10 / 8 | 64K |
| Best answers, long context | same file, Vulkan, MTP n2 | 22.9 GB | 32 / 30 / 32 | 584 | 38 / 11 / 8 | 64K |
| Newest big MoE | Qwen4-35B-A3B GSQ-RCO IQ3_XXS + n-gram table, MTP n2 | 15.5 + 11.5 GB | 38 / 33 / 33 | 404 | 39 / 12 / 7 | 64K |
| Second opinion (slow) | Inkling 2 Mini GSQ-RCO IQ3_S, DFlash2 n3 | 11.4 + 0.5 GB | 25 / 21 / 23 | 248 | 40 / 12 / 7 (thinking on) | 64K |
| Fast and smart | Gemma 4 26B-A4B QAT UD-Q4_K_XL + MTP head, n2 | 14.5 GB | 45 / 42 / 46 | 731 | 28 / 11 / 8 ² | 32K |
| **Small but strong** | Gemma 4 E4B-it Q4_K_M + MTP head, n3 | 5.1 GB | 56 / 48 / 52 | 1008 | **38 / 12 / 8** | 64K |
| **80+ tok/s** | Gemma 4 E2B-it Q4_K_M + MTP head, n3 | 3.2 GB | **90 / 82 / 97** | 3245 | 36 / 10 / 7 | 64K |
| **80+ tok/s**, no drafter | LFM2.5-8B-A1B UD-IQ3_XXS (always thinks) | 3.3 GB | 82 / 83 / 83 | 1483 | 37 / 9 / 6 | 32K |
| Small thinker, better code | LFM2.5-8B-A1B Q4_K_M | 5.2 GB | 65 / 69 / 68 | 1659 | 37 / 12 / 6 | 32K |
| Mid-size thinker | LFM2.5-24B-A2B Q4_K_M | 14.5 GB | 45 / 46 / 46 | 949 | 39 / 11 / 8 | 32K |
| Longest context | gpt-oss-20b MXFP4 | 12.1 GB | 29 / 30 / 30 | 800 | 40 / 12 / 8 | 128K |

¹ Spot-checked on the Vulkan build (same weights). Small models were run with thinking on.
² Gemma 4 26B's low math score may be long thinking answers cut at the 3,000-token cap rather than wrong answers (unverified). Big models spot-checked 2026-12-21 with thinking on; gpt-oss at reasoning effort medium.

Everything tested and why it was or wasn't kept: [results §10](../results/um880-780m.md#10-final-lineup-and-every-variant-tested).

Full tables: [results/um880-780m.md](../results/um880-780m.md#8-round-3-dense-arete-27b-gsq-rco-quants-dflash2--dspark-drafters-lfm25).

## Dense models: why they're slow here

A dense model reads **all** its weights per token. A 27B dense model at Q4_K_M (~17 GB)
is bandwidth-limited to roughly 4–5 tok/s on this RAM, whatever the flags. Dense models
make sense here only if they are small (≤ 9B) or if their quality is worth waiting for.

Measured example: Muse Glimmer 1.5 30B (dense) at 3 bits runs at 7.8 tok/s, or 11-12 with its DFlash-2 drafter.
It passed our quality check about as well as Qwen4-35B-A3B but took 6x as long. Details: [results, section 14](../results/um880-780m.md).

## Modified variants of the 35B-A3B models: what can actually change speed

There are hundreds of modified uploads of each popular model. Sorted by whether they can
change generation speed on a bandwidth-bound iGPU:

| Variant type | Example uploads (Hugging Face) | Changes tok/s here? |
|---|---|---|
| Non-uniform low-bit quants | `ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF` | IQ3_XXS: **yes, +10–16%**. Q3_K: no (slightly slower than UD-IQ4_XS) |
| Speculative drafters (DFlash2, EAGLE-3) | `aminya/Qwen3.6-35B-A3B-DFlash2-GGUF`, `foobarbif/Qwen4-35B-A3B-DFlash2-GGUF` | Qwen3.6: **yes, +17–31% on code**. Qwen4: no |
| Expert pruning (REAP: 256 → 128/192 experts, still 8 per token) | `tmiland/Qwen4-35B-A3B-REAP-GGUF`, `ivanessalingren/Qwen4-35B-A3B-REAP192-MTP-GGUF` | Barely: bytes per token unchanged. Saves RAM (more context); some quality loss |
| Reasoning-efficient fine-tunes | `ukisai/Swift-Qwen4-35B-A3B-GGUF` (~50% fewer thinking tokens, vendor claim) | Same tok/s; answers finish sooner with thinking on |
| Abliterated / uncensored / "distilled from model X" | many | No speed change; quality claims unverified |
| Engine-specific packs | Basalt (NVIDIA Blackwell only), Strata | Not applicable |

Speed numbers on these model cards are almost always from NVIDIA GPUs and do not transfer.

## Can anything reach 80 tok/s here?

Yes, with a small model (thinking on, [full tables](../results/um880-780m.md#9-round-4-small-models-the-80-toks-hunt)):

| Model | tok/s | Quality spot-check (math / code / tools) | Verdict |
|---|---|---|---|
| **Gemma 4 E2B + MTP head**, draft 3 | **82–97** | 36/40 · 10/12 · 7/8 | Best pick: fast and close to the 35B reference (38 · 11 · 8) |
| LFM2.5-8B-A1B UD-IQ3_XXS | 82–83 | 37/40 · 9/12 · 6/8 | Runner-up; weaker tool calling |
| LFM2.5-8B-A1B UD-Q2_K_XL | 91–94 | 32/40 · 8/12 · 6/8 | Fastest, visible quality loss |
| Gemma 4 E4B + MTP head | 48–57 | 38/40 · 12/12 · 8/8 | Not 80, but matched the 35B reference |

Why these work: Gemma E2B reads only ~2B effective parameters per token and its MTP head is
accepted ~60% of the time; LFM2.5-8B-A1B has 1.5B active parameters and low-bit quants cut the
bytes further. Dense 3–4B models (Qwen3.5-4B, Nanbeige4.3-3B, Nemotron Bolt E4B) stayed at
40–60 even with good drafters.

Measurements welcome: [CONTRIBUTING.md](../CONTRIBUTING.md).

## Published rankings vs Claude Sonnet 5.5 (2026-12-21)

[LLM Stats](https://llm-stats.com/models/compare/claude-sonnet-5-5-vs-qwen4-35b-a3b) overall score and rank, read 2026-12-21 (scores drift). They rate the original models, not the compressed files run here. "—" = not listed.

| Model | Score | Rank | Reasoning | Coding | Agents |
|---|---|---|---|---|---|
| Claude Sonnet 5.5 | 55.1 | 9 | 53.8 | 41.3 | 39.3 |
| Qwen4-35B-A3B | 39.1 | 104 | 37.0 | 22.0 | 25.8 |
| Inkling 2 Mini | 38.1 | 108 | 37.7 | 25.4 | 22.0 |
| Qwen3.6-35B-A3B | 30.6 | 173 | 31.5 | 16.8 | 9.3 |
| Gemma 4 26B-A4B | 28.2 | 194 | 27.9 | — | 10.9 |
| gpt-oss-20b | 16.6 | 293 | 14.3 | — | — |
| Gemma 4 E4B | 12.0 | 324 | 11.8 | — | 0.0 |
| Gemma 4 E2B | 5.3 | 372 | 4.2 | — | -6.1 |
| Swift-Qwen4, LFM2.5-24B, LFM2.5-8B | — | — | — | — | — |

Scores rest on different numbers of tests (Qwen4 8, Inkling 29, Qwen3.6 49, Sonnet 45), so close scores are not a reliable order.
