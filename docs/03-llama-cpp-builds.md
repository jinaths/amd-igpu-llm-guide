# 3. llama.cpp builds: Vulkan, ROCm, and the gfx1103 fork

`scripts/build-llamacpp.sh` builds all three into separate directories so they can be
compared with the same models and flags.

## Which build to use

| Build | Use it for | Measured on 780M (pp2048 / tg128, llama-bench) |
|---|---|---|
| **Vulkan (Mesa RADV)** | Default for every model | Gemma 4 26B **739 / 33.1** · gpt-oss-20b **800 / 30.4** · Qwen3.6-35B 584 / 24.9 |
| Stock ROCm 10.2 HIP | Nothing on this chip | Gemma 629 / 19.8 · gpt-oss 708 / 25.8 · Qwen3.6 510 / 23.3 |
| **gfx1103 fork** (AaronWangTT) | Qwen3.6-35B-A3B only | Qwen3.6 **964 / 25.9**; Gemma 625 / 29.9 and gpt-oss 705 / 29.3 (worse than Vulkan) |

Vulkan beat stock ROCm on generation for every model: +7% (Qwen3.6), +18% (gpt-oss), +67% (Gemma). Stock ROCm
options made no difference (all within ±2%): `HSA_ENABLE_SDMA=0`, `-DGGML_CUDA_FORCE_MMQ=ON`,
`-DGGML_HIP_GRAPHS=OFF`. This matches other 780M reports in llama.cpp discussions
[#32165](https://github.com/ggml-org/llama.cpp/discussions/32165) and
[#24222](https://github.com/ggml-org/llama.cpp/discussions/24222).

## Vulkan build

```bash
apt install build-essential cmake git ccache libvulkan-dev glslc mesa-vulkan-drivers vulkan-tools
git clone https://github.com/ggml-org/llama.cpp /opt/llama.cpp && cd /opt/llama.cpp
git checkout b13527          # pin; this guide's numbers are from b13527
cmake -S . -B build-vulkan -DCMAKE_BUILD_TYPE=Release -DGGML_VULKAN=ON -DGGML_NATIVE=ON
cmake --build build-vulkan --target llama-server llama-bench llama-cli -j"$(nproc)"
```

Upstream has had ~30% Vulkan regressions between builds. Pin a commit, and re-run your
baseline (`scripts/bench-matrix.sh`) after every upgrade before switching production to it.

## Stock ROCm build

Only worth it to confirm the result on your own chip. ROCm 10.2 installs under
`/opt/rocm/core-10.2`; set `HIPCXX` to its clang:

```bash
R=/opt/rocm/core-10.2; export PATH=$R/bin:$PATH ROCM_PATH=$R HIPCXX=$R/lib/llvm/bin/clang++
cmake -S . -B build-rocm -G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_HIP=ON -DAMDGPU_TARGETS=gfx1103
cmake --build build-rocm --target llama-server llama-bench -j"$(nproc)"
```

The ROCm runtime and libraries add ~8 GB of disk and the server process uses ~1.6 GB more
host RAM than the Vulkan build with the same model.

## The gfx1103 fork (experimental, the biggest single win for Qwen3.6-35B)

[AaronWangTT/llama.cpp, branch `QWen3.6-35B-A3B-Fast`](https://github.com/AaronWangTT/llama.cpp/blob/QWen3.6-35B-A3B-Fast/QWEN36-FAST.md)
(tested at commit `7d6a820`). One developer wrote it on an 8845HS mini PC for exactly the
unsloth `Qwen3.6-35B-A3B-MTP-UD-Q4_K_XL` file. It adds hand-tuned gfx1103 HIP kernels, fused
operations (claimed bit-exact against stock) and MTP tweaks.

```bash
git clone -b QWen3.6-35B-A3B-Fast https://github.com/AaronWangTT/llama.cpp /opt/llama-fast && cd /opt/llama-fast
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_HIP=ON \
  -DGPU_TARGETS=gfx1103 -DCMAKE_HIP_ARCHITECTURES=gfx1103 -DGGML_NATIVE=ON -DLLAMA_CURL=OFF
cmake --build build --target llama-server llama-bench -j"$(nproc)"
```

Server results with MTP (code / prose / short, greedy):

| Setup | Generation tok/s |
|---|---|
| Vulkan, MTP draft 2 | 34.5 / 30.3 / 32.1 |
| Fork, MTP draft 2, f16 KV, `-kvu` | 41.7 / 37.9 / 34.1 |
| **Fork, MTP draft 3, f16 KV, `-kvu`** | **45.4 / 34.5 / 36.6** |
| Fork, author's config (q8 KV, ub 1024, probabilistic drafts) | 42.5 / 34.0 / 36.6 |

- 20-minute sustained run: average 33.4 tok/s (Vulkan 29.6), no GPU errors.
- At 32K tokens of context: prompt 580 vs Vulkan 358 tok/s, generation 21.4 vs 20.6.
- Its fast paths only fire for `qwen35` / `qwen35moe` models on a native gfx1103 HIP build.
- Costs: ROCm install, ~1.6 GB more RAM (so 32K context instead of 64K on a 32 GB box),
  single-author code that is not upstreamed. Keep a stock Vulkan profile as fallback.
- Run it with `LD_LIBRARY_PATH=/opt/rocm/core-10.2/lib` and **without** a `TEMP` variable
  in its environment (see [08-gotchas](08-gotchas.md)).
- Not tested yet: the fork's MTP vocabulary shortlist (`--spec-draft-shortlist`), which the
  author's ~49 tok/s figure relies on.

## Vulkan environment switches

| Variable | Result here |
|---|---|
| `RADV_PERFTEST=nogttspill` | +3% prompt on Gemma 4 and gpt-oss, generation flat. Used on those profiles |
| `GGML_VK_PREFER_HOST_MEMORY=1` | Required for Qwen4-35B-A3B (driver hang otherwise). Costs other models 3–6% prompt, so set it per model |
| `GGML_VK_FORCE_MMVQ=1` | No change |
| `GGML_VK_DISABLE_FUSION` | Reported −18.5% on MoE elsewhere; don't |
| `GGML_VK_FORCE_MAX_ALLOCATION_SIZE` | Maintainer warns it can cause invalid Vulkan API use; don't |

## Things that did not help

| Tried | Result |
|---|---|
| Threads 8 vs 16 with the model fully on GPU | Identical |
| mmap vs `--load-mode none` vs mlock | Generation identical |
| KV cache q8_0 vs f16 | Same speed on Vulkan (q8 halves KV memory: use it when memory is tight) |
| Strata engine | Built for models *larger* than GPU memory; its 780M figures are below llama.cpp Vulkan + MTP; its Qwen4 loader failed |
| Ollama | Reported ~4.5 vs ~23 tok/s on Gemma 4 26B vs llama.cpp Vulkan on a 780M (not re-measured here) |
