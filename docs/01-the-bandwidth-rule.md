# 1. The bandwidth rule: why some models are fast and others crawl

Everything else in this guide follows from one fact:

> **On an iGPU, generating a token means reading every *active* weight of the model from system RAM once.**
> Generation speed (tg) ≈ usable memory bandwidth ÷ bytes of active weights.

The iGPU has no VRAM of its own. It shares the CPU's DDR5. So the GPU's compute
units are mostly waiting on RAM during generation, and the levers that matter are the
ones that change *how many bytes are read per token*.

## The numbers for a Radeon 780M box

| Item | Value |
|---|---|
| RAM | 2 × 16 GB DDR5-5600, dual channel |
| Theoretical bandwidth | 5600 MT/s × 8 bytes × 2 channels = **89.6 GB/s** |
| Measured usable bandwidth on 780M (others' reports) | ~60–76 GB/s, about 70–80% of theoretical |
| Dense 27B at Q4 (~16 GB read per token) | ≈ 4–5 tok/s |
| MoE with ~3B active at Q4 (~1.8–2 GB read per token) | ≈ 23–25 tok/s |
| MoE with ~3B active + speculative decoding | 30–46 tok/s measured |

This is why the guide recommends **mixture-of-experts (MoE) models**: a 35B MoE like
Qwen3.6-35B-A3B has 35B parameters to *store* but only ~3B *active* per token (8 of 256
experts are picked per layer), so it generates about as fast as a 3B dense model while
answering like a much larger one.

## What follows from it

| Lever | Changes bytes per token? | Effect on generation |
|---|---|---|
| Fewer active parameters (MoE, smaller model) | Yes | Biggest lever, 4–6× vs dense 12B+ |
| Speculative decoding (MTP, draft models, DFlash) | No, but verifies several tokens per weight read | +25–45% measured here |
| Lower-bit quant of the active weights | Yes | Modest, ~±10% within 4-bit, more going to 3-bit |
| Expert pruning (REAP) | No: still 8 experts per token | ~0 speed; saves RAM |
| Threads, mmap/mlock, KV cache type | No | Within noise |
| Batch size (`-ub`), flash attention | No (affects compute) | Big for **prompt** speed, small for generation |
| GPU clock / power limit | No, unless it throttles | Matters only if it drops under sustained load |

**Prompt processing (pp) is different:** reading the prompt is compute-bound (big matrix
multiplies over many tokens at once). That's where flash attention, batch size, the Mesa
driver version and the backend (Vulkan vs ROCm vs the gfx1103 fork) show large differences.

## Quick sanity check for your box

If your generation speed for a ~3B-active MoE at 4-bit is far below ~20 tok/s on a
780M-class iGPU with dual-channel DDR5-5600, something is wrong before any tuning:
single-channel RAM, the model not fully on the GPU (`-ngl 99`), the GPU memory limit too
small (part of the model spilled to CPU), Vulkan falling back to `llvmpipe`, or the GPU
clock stuck low. `scripts/check-gpu.sh` checks most of these.

## Scaling to other AMD iGPUs (inference, not measured)

The same rule predicts other chips by their memory bandwidth:

| iGPU | Typical memory | Theoretical bandwidth | Expected vs the 780M box |
|---|---|---|---|
| Radeon 760M / 780M (Phoenix, Hawk Point) | DDR5-5600 dual channel | 89.6 GB/s | Baseline |
| Radeon 780M with LPDDR5X-7500 (some laptops) | LPDDR5X 128-bit | 120 GB/s | ~1.3× generation |
| Radeon 880M / 890M (Strix Point) | LPDDR5X-7500 / DDR5-5600 | 89.6–120 GB/s | Similar to ~1.3×; more compute for prompts |
| Radeon 8060S (Strix Halo) | LPDDR5X-8000, 256-bit | 256 GB/s | ~2.5–3× generation; can hold 70B+ class models |
| Radeon 660M / 680M (Rembrandt, RDNA2) | DDR5 / LPDDR5 | 77–102 GB/s | Similar generation; slower prompts, weaker driver support |

Measured results from other chips are welcome: see [CONTRIBUTING.md](../CONTRIBUTING.md).
