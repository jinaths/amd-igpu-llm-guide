# 5. Speculative decoding: the biggest generation win after model choice

Generation is bandwidth-bound: every step reads all active weights to produce **one**
token. Speculative decoding guesses several tokens cheaply, then the big model checks all
of them in **one** pass (one weight read). Every accepted guess is a token that cost no
extra weight read. Output is the big model's own (greedy output is identical; sampling
keeps the same distribution).

## Methods available in llama.cpp (b13527)

| `--spec-type` | Draft source | Extra file? | Result on this box |
|---|---|---|---|
| `draft-mtp` | The model's own multi-token-prediction head | Built into some GGUFs (Qwen3.6/Qwen4 "MTP" files); separate `-md` file for Gemma 4 | **+27–52%**, the main win |
| `draft-simple` | A small separate model (`-md small.gguf`) | Yes | Not tested; reported to help dense targets, not A3B MoE |
| `draft-eagle3` | EAGLE-3 head (`-md`) | Yes | gpt-oss-20b: wins on code, loses on prose/short → net loss |
| `draft-dflash`, `draft-dflash2` | Block-diffusion drafter: proposes a whole block in one pass | Yes (`-md`) | **Best on Qwen3.6-35B** (fork: 53 / 36 / 38; thinking on 45–48) and dense Arete-27B (2–3.5×); worse than MTP on Qwen4 |
| `draft-dspark` | Liquid AI's DSpark sidecar for LFM2.5 models | Yes | Slower than no drafter on LFM2.5-8B and -24B here |
| `ngram-mod`, `ngram-*` | Repeats of text already in the context | No | No change on normal chat; helps edit/rewrite tasks that copy input |

Old tutorials use `--draft-max` / `--draft-min`: those are aliases of
`--spec-draft-n-max` / `--spec-draft-n-min`.

## MTP results (server, code / prose / short prompts, greedy)

| Model | No speculation | Best setting | With it |
|---|---|---|---|
| Qwen3.6-35B-A3B (Vulkan) | 23.2 / 24.2 / 24.1 | MTP, draft 2 | 32.2 / 30.3 / 31.7 |
| Qwen3.6-35B-A3B (gfx1103 fork) | — | MTP, draft 3, `-kvu` | **45.4 / 34.5 / 36.6** |
| Qwen4-35B-A3B | 21.9 / 22.5 / 22.3 | MTP, draft 2 | 33.3 / 28.4 / 29.6 |
| Gemma 4 26B-A4B | ~31.7 | MTP head file, draft 2 | **45.2 / 42.1 / 46.1** |
| gpt-oss-20b | 29.3 / 29.9 / 29.9 | none helped | same |

## DFlash2 results

DFlash2 drafters are small (0.3–2 GB) block-diffusion models trained for one target model.
GGUFs exist for many popular models; pass with `-md <drafter.gguf> --spec-type draft-dflash2`.

| Model | Best before | DFlash2, draft 3 | Draft 7 |
|---|---|---|---|
| Qwen3.6-35B, Vulkan | MTP n2: 34.5 / 30.2 / 32.0 | **45.1 / 32.2 / 29.9** | 42.8 / 25.3 / 22.7 |
| Qwen3.6-35B, gfx1103 fork | MTP n3: 45.0 / 34.5 / 36.6 | **52.8 / 35.8 / 38.1** | (n4 crashes the fork) |
| Qwen3.6-35B, fork, thinking on | MTP n3: 40.2 / 43.0 / 42.1 | **45.0 / 48.2 / 46.8** | — |
| Arete-27B (dense) | none: 4.7 | **13.5 / 8.8 / 9.8** | 16.2–17.7 / 7.9 / 9.1 |
| Qwen4-35B GSQ Q3_K | MTP n2: 33.4 / 31.5 / 30.8 | 34.3 / 25.1 / 23.6 | 26.1 / 16.1 / 14.1 |

- **Draft 3 is the sweet spot** on 256-expert MoE models: the drafters are trained for 7–16
  token blocks, but verifying a long block touches many distinct experts, which costs more than
  the extra accepted tokens save. Dense models tolerate longer drafts on code.
- **Thinking text drafts very well** (~80% accepted), so the gain is largest in normal chat use
  with thinking on.
- **Memory:** a DFlash2 drafter plus its cache added 1.3–1.9 GiB of GPU memory on Qwen3.6. On a
  32 GB box that pushed a 32K-context, 4-slot server to ~900 MB free host RAM. Use `-np 1`, a
  smaller context and `--cache-ram 512` if you adopt it, and soak-test while watching the host.
- A drafter trained for a base model also works on its fine-tunes: the Qwen3.8-27B drafter sped up
  Arete-27B, a Qwen3.8-27B fine-tune (acceptance against the base model itself was not measured).

### Draft length: sweep it per model

Longer drafts win on predictable text (code) and lose on free prose, because each rejected
token wasted part of a verify pass. On 256-expert MoE models the verify pass also touches
more distinct experts as the draft grows, which makes long drafts expensive.

| Model | n=1 | n=2 | n=3 | n=4 |
|---|---|---|---|---|
| Qwen3.6-35B (Vulkan) | 31.8 / 29.1 / 31.4 | **35.1 / 30.5 / 31.1** | 37.4 / 28.8 / 29.9 | 31.5 / 23.1 / 27.6 |
| Qwen4-35B | 30.2 / 27.6 / 28.1 | **33.6 / 28.0 / 28.1** | 35.1 / 29.2 / 24.8 | — |
| Gemma 4 26B (+ acceptance on code) | — | **43.0 / 40.1 / 44.5** (88%) | 44.5 / 38.5 / 42.5 (83%) | 44.9 / 35.7 / 43.4 (81%) |

Gemma at n=6 fell to 40.2 / 30.9 / 41.7 (68% accepted).

### Gemma 4: the MTP head is a separate file

```bash
-m gemma-4-26B-A4B-it-qat-UD-Q4_K_XL.gguf -md mtp-gemma-4-26B-A4B-it.gguf \
  --spec-type draft-mtp --spec-draft-n-max 2
```

Works with q8_0 KV cache on b13527 (older builds had a 0%-acceptance bug with quantized KV).

### Qwen3.6 / Qwen4: pick the MTP GGUF

The standard GGUFs drop the MTP layers. Use a file that keeps them, e.g.
`unsloth/Qwen3.6-35B-A3B-MTP-GGUF` (UD-Q4_K_XL, 22.9 GB). `--spec-type draft-mtp` with no
`-md` then uses the built-in head.

## Costs

- Prompt processing drops 8–17% with MTP on (the head runs too). For long-prompt,
  short-answer jobs (summarise a document into one line) it can lose on total time:
  keep a `-nomtp` profile.
- Extra memory for the head and its KV cache.
- Gains on MoE are smaller than on dense models (other reports: dense 27B +136%, MoE +17–30%).

## How to measure it properly

`llama-bench` does not run speculative decoding. Measure through `llama-server` with real
prompts and read `timings.predicted_per_second` and `draft_n_accepted / draft_n` from the
response: [scripts/server-bench.sh](../scripts/server-bench.sh) does this for three prompt
types. Always compare at least code and prose: a setting that wins on code can lose on prose.
