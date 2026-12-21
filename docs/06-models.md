# 6. Which models to run on a 32 GB 780M-class box

Rule of thumb from [01-the-bandwidth-rule](01-the-bandwidth-rule.md): pick the smartest
**mixture-of-experts** model whose file fits in ~23 GB, then add speculative decoding.

## Tested picks (generation tok/s, code / prose / short, through the API)

| Model | File (size) | Active / total params | Context used | tg tuned | pp2048 | Notes |
|---|---|---|---|---|---|---|
| **Qwen3.6-35B-A3B** (gfx1103 fork) | unsloth MTP UD-Q4_K_XL (22.9 GB) | 3B / 35B | 32K | **45 / 35 / 37** | 964 | Best quality-and-speed mix; experimental build |
| Qwen3.6-35B-A3B (Vulkan) | same | 3B / 35B | 64K | 35 / 30 / 32 | 583 | Stock fallback, longer context |
| **Gemma 4 26B-A4B** | QAT UD-Q4_K_XL (14.3 GB) + MTP head (0.25 GB) | 4B / 26B | 32K | **45 / 42 / 46** | 731–760 | Fastest smart model here; most RAM headroom |
| Qwen4-35B-A3B | unsloth UD-IQ4_XS (20.5 GB + 11.5 GB n-gram table on SSD) | 3B / 35B | 64K | 33 / 28 / 30 | 429 | Needs `GGML_VK_PREFER_HOST_MEMORY=1` |
| gpt-oss-20b | MXFP4 (12.1 GB) | 3.6B / 21B | 128K | ~30 | 800–824 | Longest context; no speculation gain |

More measured options:

| Model | File (size) | Active / total | tg | pp2048 | Notes |
|---|---|---|---|---|---|
| Qwen3.6-35B-A3B fork + DFlash2 drafter | + 0.6 GB drafter | 3B / 35B | **53 / 36 / 38**; thinking on 45–48 | 964 | Fastest smart setup; needs less context or slots to fit 32 GB |
| Qwen4-35B-A3B GSQ-RCO IQ3_XXS | 15.5 GB + n-gram table | 3B / 35B | 38 / 33 / 33 (MTP n2) | 404 | +10–16% over UD-IQ4_XS; publisher reports full base quality |
| LFM2.5-24B-A2B | Q4_K_M 13.5 GB | 2.45B / 24B | 45 / 46 / 46 (no drafter) | 949 | Always thinks first; lots of memory headroom |
| LFM2.5-8B-A1B | Q4_K_M 4.8 GB | 1.5B / 8B | **65 / 69 / 68** | 1659 | Fastest tested; smaller model |
| Arete-27B (dense) | Q4_K_M 16 GB | 27B / 27B | 4.7 → 9–17 with DFlash2 | 106 | Dense: bandwidth-limited |

Full tables: [results/um880-780m.md](../results/um880-780m.md#8-round-3-dense-arete-27b-gsq-rco-quants-dflash2--dspark-drafters-lfm25).

## Dense models: why they're slow here

A dense model reads **all** its weights per token. A 27B dense model at Q4_K_M (~17 GB)
is bandwidth-limited to roughly 4–5 tok/s on this RAM, whatever the flags. Dense models
make sense here only if they are small (≤ 9B) or if their quality is worth waiting for.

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
