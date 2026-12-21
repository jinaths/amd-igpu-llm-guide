# 9. How the numbers in this repo were measured

Comparable numbers need the same method. If you contribute results, please use this one
(or say exactly what you did differently).

## Two kinds of test

| Test | Tool | Measures | Use for |
|---|---|---|---|
| Synthetic | `llama-bench` via [scripts/bench-matrix.sh](../scripts/bench-matrix.sh) | pp2048 (prompt tok/s) and tg128 (generation tok/s), 3 repetitions, mean ± stddev | Builds, drivers, batch size, flash attention, env vars |
| Real requests | `llama-server` + [scripts/server-bench.sh](../scripts/server-bench.sh) | Generation tok/s from the server's `timings`, per prompt, with speculative-decoding acceptance | Anything involving speculative decoding; final per-model numbers |

`llama-bench` cannot run speculative decoding, so every "with MTP" number comes from the server test.

## Fixed settings unless the test is about them

- `-ngl 99` (all layers on GPU), `-fa on`, `-b 2048 -ub 2048`, `-t 8`
- Server tests: temperature 0, seed 1, thinking off (`chat_template_kwargs: {"enable_thinking": false}`), `max_tokens` 700
- Three prompts: **code** (a Python function with tests), **prose** (150-word explanation),
  **short** (translate two sentences). Results are reported as `code / prose / short`.
- One model loaded at a time, nothing else using the GPU, box idle otherwise.

## Rules

1. Change one variable at a time. Keep a change only if it beats noise (~1–2%) on more
   than one prompt type.
2. Add depth tests (`-d 8192,32768`) for anything meant for long documents: prompt speed
   can halve at depth and backends rank differently there.
3. Run a 10–20 minute sustained test ([scripts/sustained.sh](../scripts/sustained.sh)) before
   trusting a setting: it catches thermal throttling and memory growth.
4. After every llama.cpp or Mesa upgrade, re-run the baseline matrix before switching.
5. Record versions: llama.cpp build number, Mesa version, kernel, BIOS, RAM speed, GTT size.

## Reference environment for all results here

| Item | Value |
|---|---|
| Box | Minisforum UM880 Plus mini PC |
| CPU / iGPU | Ryzen 7 PRO 8845HS (Zen 4, 8C/16T) / Radeon 780M (RDNA3, 12 CU, gfx1103) |
| RAM | 2 × 16 GB DDR5-5600, dual channel |
| BIOS | 1.03 (UMA 1 GB, power mode Auto) |
| GPU memory | GTT 26 GiB (`ttm.pages_limit=6815744`) |
| Host | Proxmox VE 9.3, kernel 7.0.14; llama.cpp in an unprivileged Ubuntu 24.04 LXC with `/dev/dri` + `/dev/kfd` passed through |
| Drivers | Mesa 26.3.2 RADV (kisak PPA); earlier runs Mesa 25.2.8; ROCm 10.2 for HIP builds |
| llama.cpp | b13527 (Vulkan, stock ROCm); AaronWangTT fork `7d6a820` |
| Power / thermals | 45–56 W package under sustained load, 57–76 °C, no throttling seen |

## Quality spot-check

Speed alone picks broken models: a 2-bit quant or a 1B model can top the chart and fail half
its answers. `scripts/qcheck.sh` runs a small, repeatable check through the same server:

- **Math:** the first 40 GSM8K test problems (downloaded on first run), exact final-number match.
- **Code:** 12 short Python tasks; the answer must pass the task's asserts when executed.
- **Tools:** 8 prompts that should produce a correct OpenAI-style tool call.

Settings: temperature 0.2, seed 1, 4 parallel slots (`-np 4`), up to 3,000 tokens per answer
(`MAXTOK`). Run thinking models with thinking on, or they score far below their real level.
An answer that runs past the token cap is scored wrong, which penalises long thinkers.

```bash
LLB=/opt/llama.cpp/build-vulkan/bin KW='{"enable_thinking": true}' \
  ./scripts/qcheck.sh gemma-4-E2B-it-Q4_K_M.gguf "-md /models/mtp-gemma-4-E2B-it.gguf --spec-type draft-mtp --spec-draft-n-max 3"
```

Sixty items with one seed tells "usable" from "broken". It does not rank two close models.
