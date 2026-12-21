# Local LLMs on AMD integrated graphics

**A measured guide to running and tuning large language models on AMD iGPUs (Radeon 780M,
760M, 880M/890M and similar) with llama.cpp, llama-swap and Open WebUI.**

A mini PC with a Ryzen 7 8845HS and 32 GB of DDR5 has no graphics card, yet it serves
35-billion-parameter models to a whole home network at **35–46 tokens per second**:
faster than most people read, private, and quiet at about 50 W. This repo is everything
that took it from a first 24 tok/s to that, with every number measured, the scripts used
to measure them, and the failures that cost the most time.

> Reference box: Minisforum UM880 Plus · Ryzen 7 PRO 8845HS · Radeon 780M (RDNA3, gfx1103) ·
> 2 × 16 GB DDR5-5600 · Linux (kernel 7.0) · llama.cpp b13527 · Mesa 26.3.
> Results on other AMD iGPUs are very welcome: see [CONTRIBUTING.md](CONTRIBUTING.md).

---

## Contents

- [Results at a glance](#results-at-a-glance)
- [The ten things that mattered](#the-ten-things-that-mattered)
- [How it fits together](#how-it-fits-together)
- [Quick start](#quick-start)
- [Is this for your hardware?](#is-this-for-your-hardware)
- [Repository map](#repository-map)
- [Documentation](#documentation)
- [What did not help](#what-did-not-help)
- [Caveats](#caveats)
- [Credits](#credits)
- [License](#license)

---

## Results at a glance

Generation speed through the OpenAI-compatible API, three prompt types (code / prose /
short answer), greedy decoding, thinking off. Prompt speed from `llama-bench` (pp2048).
Full tables and methodology: [results/um880-780m.md](results/um880-780m.md).

| Model | Size on disk | Untuned | **Tuned** | Prompt tok/s | What made the difference |
|---|---|---|---|---|---|
| **Qwen3.6-35B-A3B** | 22.9 GB | 23 / 24 / 24 | **45 / 35 / 37** | 964 | gfx1103 fork build + MTP draft 3 |
| **Gemma 4 26B-A4B** | 14.3 GB | ~32 | **45 / 42 / 46** | 760 | MTP head file, draft 2; flash attention + batch 2048 |
| Qwen4-35B-A3B | 20.5 GB (+11.5 GB table on SSD) | 22 / 23 / 22 | 33 / 28 / 30 | 429 | MTP draft 2; one env var to stop a driver hang |
| gpt-oss-20b | 12.1 GB | 29 / 30 / 30 | ~30 | 824 | Mesa 26.3 (+15% prompt); speculation didn't help |

Gains along the way, Qwen3.6-35B as the example:

```
first run, Vulkan, defaults                     23–24 tok/s
+ flash attention, -ub 2048                     same tg, prompt 413 → 529
+ Mesa 26.3                                     prompt 529 → 583
+ MTP speculative decoding (draft 2)            30–35 tok/s
+ gfx1103 fork build, MTP draft 3, -kvu         35–46 tok/s, prompt 964
```

Sustained 20-minute load: 33.4 tok/s average with no throttling (45–56 W package, ≤ 76 °C).

**Round 3 additions** ([details](results/um880-780m.md#8-round-3-dense-arete-27b-gsq-rco-quants-dflash2--dspark-drafters-lfm25)):

| Setup | code / prose / short | Takeaway |
|---|---|---|
| Qwen3.6-35B fork + **DFlash2 drafter**, draft 3 | **53 / 36 / 38**; thinking on **45 / 48 / 47** | Fastest smart setup; needs ~1.5 GB more memory, so trim context/slots |
| Qwen4-35B **GSQ-RCO IQ3_XXS** + MTP | 38 / 33 / 33 | +10–16% over the usual 4-bit file at the publisher's reported full quality |
| LFM2.5-8B-A1B (1.5B active) | 65 / 69 / 68 | Fastest model tested; nothing reached 80 |
| LFM2.5-24B-A2B | 45 / 46 / 46 | Matches the tuned 35B models with no drafter, in 13.5 GB |
| Arete-27B dense | 4.7 → 9–17 with DFlash2 | Dense models are bandwidth-bound; drafters help them most |

**Round 4, small models at 80+** ([details](results/um880-780m.md#9-round-4-small-models-the-80-toks-hunt)): **Gemma 4 E2B + MTP head runs 82–97 tok/s with thinking on** and scored close to Qwen3.6-35B on a math/code/tool-call spot-check. LFM2.5-8B-A1B at UD-IQ3_XXS gives 82–83. Gemma 4 E4B + MTP matched the 35B model's spot-check score at ~50 tok/s.

---

## The ten things that mattered

1. **Generation speed is set by memory bandwidth, not GPU compute.** Each token reads every
   *active* weight from system RAM. So pick **mixture-of-experts** models: a 35B MoE with 3B
   active parameters runs ~5× faster than a dense 27B. [Details](docs/01-the-bandwidth-rule.md)
2. **Raise the GPU memory limit (GTT).** Linux lets the iGPU map ~50% of RAM by default; the 35B
   models need ~23 GB. `ttm.pages_limit=6815744` = 26 GiB on a 32 GB box. Keep the BIOS UMA
   carve-out small (1 GB). [Details](docs/02-host-prerequisites.md)
3. **Use Vulkan (Mesa RADV), not stock ROCm.** Vulkan generated 7–67% faster on every model
   tested. ROCm build options changed nothing. [Details](docs/03-llama-cpp-builds.md)
4. **Speculative decoding is the big tuning win:** +27–52% from MTP (the model's own
   multi-token-prediction head), and up to +17% more from a DFlash2 drafter on Qwen3.6. Sweep the
   draft length per model: 2–3 on MoE models; long drafts lose. [Details](docs/05-speculative-decoding.md)
5. **Flash attention on and batch 2048** (`-fa on -b 2048 -ub 2048`): +21% prompt speed vs
   defaults. The old "flash attention is slow on AMD Vulkan" advice is outdated.
6. **Newer Mesa = free prompt speed:** 25.2 → 26.3 gave +9–17% on every model.
7. **One experimental fork beats everything for Qwen3.6-35B:** hand-written gfx1103 kernels,
   +65% prompt and +14–32% generation over Vulkan. Only for that model family. [Details](docs/03-llama-cpp-builds.md#the-gfx1103-fork-experimental-the-biggest-single-win-for-qwen36-35b)
8. **Cap the prompt cache** (`--cache-ram 2048`). The 8 GB default silently grew until the
   host killed the server after 15 minutes. [Details](docs/08-gotchas.md)
9. **Benchmark the way you use it:** `llama-bench` can't measure speculative decoding, and a
   setting that wins on code can lose on prose. Measure through the server, three prompt
   types, then 10–20 minutes sustained. [Details](docs/09-benchmark-method.md)
10. **Serve with llama-swap:** one OpenAI-compatible endpoint, any binary and flags per model,
   models swapped in and out on demand. [Details](docs/04-llama-swap.md)

---

## How it fits together

```mermaid
flowchart LR
  A[Browsers on the LAN] -->|http :8080| W[Open WebUI]
  C[Scripts, IDEs, agents] -->|OpenAI API /v1| S
  W -->|OpenAI API /v1| S[llama-swap :8080]
  S -->|starts / stops one at a time| V[llama-server<br/>Vulkan build<br/>Gemma 4, Qwen4, gpt-oss]
  S --> F[llama-server<br/>gfx1103 fork, ROCm<br/>Qwen3.6-35B]
  V --> G[(Radeon 780M<br/>26 GiB GTT in system RAM)]
  F --> G
```

- **llama.cpp `llama-server`** runs one model on the iGPU.
- **llama-swap** maps model names to `llama-server` command lines, starts the requested one,
  and stops it when another model is asked for or after 30 idle minutes. Only one 20+ GB model
  fits in 32 GB at a time.
- **Open WebUI** is the chat page for people; anything that speaks the OpenAI API can use
  llama-swap directly.

The reference box runs this inside a Proxmox VE container (LXC) with the GPU passed through,
but nothing here depends on Proxmox: plain Ubuntu/Debian works the same.

---

## Quick start

Assumes Ubuntu 24.04 (or Debian-based) on an AMD iGPU box with 32 GB RAM. Adjust sizes for
more RAM. Each step links to the detailed page.

**1. BIOS:** UMA frame buffer 1 GB, both RAM channels populated. ([02](docs/02-host-prerequisites.md))

**2. Raise GTT to 26 GiB and reboot:**
```bash
sudo sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT="\(.*\)"/GRUB_CMDLINE_LINUX_DEFAULT="\1 ttm.pages_limit=6815744 ttm.page_pool_size=6815744"/' /etc/default/grub
sudo update-grub && sudo reboot
```

**3. Newer Mesa and build tools:**
```bash
sudo add-apt-repository ppa:kisak/kisak-mesa && sudo apt update && sudo apt full-upgrade
sudo apt install build-essential cmake git ccache libvulkan-dev glslc mesa-vulkan-drivers vulkan-tools
./scripts/check-gpu.sh      # want: RADV + your GPU, GTT ~26 GiB
```

**4. Build llama.cpp (Vulkan):**
```bash
REF=b13527 ./scripts/build-llamacpp.sh vulkan
```

**5. Get a model.** Gemma 4 26B is the easiest strong start (14 GB, plenty of headroom):
```bash
sudo mkdir -p /models && cd /models
# Gemma 4 26B-A4B QAT UD-Q4_K_XL and its MTP head, from unsloth on Hugging Face
# (check the repos for the current file names)
```

**6. Benchmark it:**
```bash
./scripts/bench-matrix.sh vulkan /opt/llama.cpp/build-vulkan/bin "gemma-4-26B-A4B-it-qat-UD-Q4_K_XL.gguf"
./scripts/server-bench.sh gemma-4-26B-A4B-it-qat-UD-Q4_K_XL.gguf \
  "-ctk q8_0 -ctv q8_0 -md /models/mtp-gemma-4-26B-A4B-it.gguf --spec-type draft-mtp --spec-draft-n-max 2" 32768
```
Expect roughly pp2048 ~740 and generation ~45 tok/s on a 780M with DDR5-5600.

**7. Serve it:** install llama-swap with [configs/llama-swap/config.yaml](configs/llama-swap/config.yaml)
and [the systemd unit](configs/systemd/llama-swap.service). ([04](docs/04-llama-swap.md))

**8. Chat page:** Open WebUI, CPU-only install. ([07](docs/07-open-webui.md))

Optional: build the gfx1103 fork for Qwen3.6-35B (`./scripts/build-llamacpp.sh fork gfx1103`,
needs ROCm 10.2).

---

## Is this for your hardware?

The method applies to any AMD iGPU with a Vulkan driver. The absolute numbers scale with
memory bandwidth (estimates, not measured; [details](docs/01-the-bandwidth-rule.md#scaling-to-other-amd-igpus-inference-not-measured)):

| iGPU | Example chips | Notes |
|---|---|---|
| Radeon 780M / 760M (RDNA3, gfx1103) | Ryzen 7840HS/U, 8840HS/U, 8845HS, 8945HS | **Measured here.** Everything applies directly |
| Radeon 880M / 890M (RDNA3.5, gfx1150) | Ryzen AI 9 HX 370, AI 7 350 | Same method; the gfx1103 fork does not apply |
| Radeon 8060S / 8050S (RDNA3.5, gfx1151) | Ryzen AI Max+ 395 (Strix Halo) | ~3× the bandwidth; 64–128 GB models; ROCm support is better there |
| Radeon 660M / 680M (RDNA2) | Ryzen 6000/7035 | Vulkan works; slower prompt processing |

RAM matters as much as the GPU: dual-channel at the highest rated speed, and enough of it.
32 GB holds one ~23 GB model; 64–96 GB allows bigger models or two at once.

---

## Repository map

```
README.md                     this page
docs/
  01-the-bandwidth-rule.md    why MoE, what can and cannot speed up generation
  02-host-prerequisites.md    GTT / UMA, BIOS, Mesa, ROCm, containers
  03-llama-cpp-builds.md      Vulkan vs ROCm vs the gfx1103 fork, env switches
  04-llama-swap.md            serving several models behind one API
  05-speculative-decoding.md  MTP, DFlash2, EAGLE-3, n-gram: what worked
  06-models.md                model picks, modified variants, 80 tok/s candidates
  07-open-webui.md            chat front end, CPU-only install, default model
  08-gotchas.md               the failures that cost the most time
  09-benchmark-method.md      how to measure comparably
results/
  um880-780m.md               every measurement from the reference box
scripts/
  check-gpu.sh                driver, GTT, clocks, RAM sanity checks
  build-llamacpp.sh           vulkan | rocm | fork builds
  bench-matrix.sh             llama-bench A/B across models (+ bench-parse.py)
  server-bench.sh             real API requests, incl. speculative decoding (+ client.py)
  qcheck.sh                   quality spot-check: GSM8K math, coding asserts, tool calls (+ qcheck.py)
  sustained.sh                10–20 minute load test with memory logging
configs/
  llama-swap/config.yaml      annotated per-model profiles
  systemd/                    llama-swap and Open WebUI units
  open-webui.env.example      Open WebUI settings
```

---

## Documentation

| Page | Read it if |
|---|---|
| [1. The bandwidth rule](docs/01-the-bandwidth-rule.md) | You want to know which models can be fast before downloading 20 GB |
| [2. Host prerequisites](docs/02-host-prerequisites.md) | A big model fails to load, or `vulkaninfo` shows llvmpipe |
| [3. llama.cpp builds](docs/03-llama-cpp-builds.md) | You're choosing between Vulkan and ROCm, or want the fork |
| [4. llama-swap](docs/04-llama-swap.md) | You want several models behind one endpoint |
| [5. Speculative decoding](docs/05-speculative-decoding.md) | You want the biggest generation gain |
| [6. Models](docs/06-models.md) | You're picking what to run |
| [7. Open WebUI](docs/07-open-webui.md) | You want a chat page for the household |
| [8. Gotchas](docs/08-gotchas.md) | Something crashed, hung, or got OOM-killed |
| [9. Benchmark method](docs/09-benchmark-method.md) | You want to compare your numbers with these |

---

## What did not help

| Tried | Result |
|---|---|
| Stock ROCm 10.2 (any build option, `HSA_ENABLE_SDMA=0`) | 6–40% slower generation than Vulkan |
| Threads, mmap/mlock, KV cache type | Within noise for generation |
| Speculative decoding on gpt-oss-20b (EAGLE-3, n-gram) | Wins on code, loses on prose and short answers |
| DSpark drafters on LFM2.5 | Slower than no drafter |
| DFlash2 on Qwen4, long DFlash2 drafts (7) on MoE | Worse than MTP / draft 3 |
| GSQ-RCO Q3_K for Qwen4 | Slightly slower than UD-IQ4_XS (IQ3_XXS was faster) |
| A newer third-party Gemma 4 MTP drafter (oneiron-dev) | Slower than unsloth's on this box |
| Very long contexts on the 35B models (256K) | Runs the host out of RAM |
| Strata engine | Built for models bigger than GPU memory; slower here, Qwen4 loader failed |
| `GGML_VK_FORCE_MMVQ` | No change |

---

## Caveats

- **Numbers age fast.** llama.cpp changes daily and Mesa monthly. Every table names its versions;
  re-measure before relying on one.
- **One box.** Everything here was measured on one mini PC with good cooling. Laptops with the
  same chip have been reported to throttle to half speed after ~8 minutes.
- **The gfx1103 fork** is one developer's unmerged branch. It's in production on the reference
  box with a stock fallback profile, but treat it as experimental.
- **Model quality is not benchmarked here**, only speed. Quality notes quote the model publishers.

---

## Credits

- [llama.cpp](https://github.com/ggml-org/llama.cpp) and its Vulkan backend contributors
- [Mesa RADV](https://docs.mesa3d.org/drivers/radv.html) and the [kisak-mesa PPA](https://launchpad.net/~kisak/+archive/ubuntu/kisak-mesa)
- [AaronWangTT's gfx1103 llama.cpp fork](https://github.com/AaronWangTT/llama.cpp/tree/QWen3.6-35B-A3B-Fast)
- [llama-swap](https://github.com/mostlygeek/llama-swap) and [Open WebUI](https://github.com/open-webui/open-webui)
- Model quantizers: [unsloth](https://huggingface.co/unsloth), [ggml-org](https://huggingface.co/ggml-org),
  [bartowski](https://huggingface.co/bartowski), [IST-DASLab](https://huggingface.co/ISTA-DASLab)
- Community 780M measurements in llama.cpp discussions
  [#32165](https://github.com/ggml-org/llama.cpp/discussions/32165),
  [#24222](https://github.com/ggml-org/llama.cpp/discussions/24222),
  [#27519](https://github.com/ggml-org/llama.cpp/discussions/27519) and
  [#10879](https://github.com/ggml-org/llama.cpp/discussions/10879)

## License

Code and configs (`scripts/`, `configs/`): [MIT](LICENSE).
Documentation (`README.md`, `docs/`, `results/`): [CC BY 4.0](LICENSE-docs).
Models, the llama.cpp fork and other linked projects keep their own licenses.
