# 8. Gotchas: things that cost hours

Each of these happened on the reference box. Symptom first, so you can search for it.

## llama-server is OOM-killed after 10–20 minutes of normal use

**Cause:** `--cache-ram` (host-RAM prompt cache) defaults to **8192 MiB** in current
llama.cpp. It grows by tens of MB with every new conversation. With a 23 GB model in
GPU-mapped RAM on a 32 GB box, the cache alone ran the host out of memory after 14.5
minutes of distinct requests.

**Fix:** cap it on every profile: `--cache-ram 2048` (Vulkan) or `--cache-ram 1024` on the
ROCm build, which already uses more RAM. Run [scripts/sustained.sh](../scripts/sustained.sh)
for 20 minutes and watch `host_avail` stay flat.

## "ROCm error: out of memory" at startup with plenty of free memory

```
ggml_cuda_init: ... hipStreamCreateWithFlags ... ROCm error: out of memory
```

**Cause:** an environment variable named **`TEMP`** (here: a benchmark script exporting the
sampling temperature as `TEMP=0.7`). The HIP runtime reads `TEMP` as a directory and fails
with a misleading out-of-memory error.

**Fix:** never export `TEMP` (or `TMP`/`TMPDIR` pointing somewhere odd) into a ROCm
llama-server's environment. The scripts here use `SAMPLE_TEMP`.

## Qwen4-35B-A3B hangs the GPU on Vulkan; only a reboot helps

```
amdgpu: Couldn't update BO_VA (-12)
llama-server: graph_compute ... -1
```

then the next model load hangs in uninterruptible sleep (D state) in `drm_suballoc_new`.

**Cause:** with a small UMA carve-out (1 GB), ggml put some buffers in the carve-out
("device-local" memory) until it was 100% full.

**Fix:** `GGML_VK_PREFER_HOST_MEMORY=1` for that model only (in llama-swap: the profile's
`env`). VRAM use then stays ~80 MB and loads are clean. `GGML_VK_DISABLE_HOST_VISIBLE_VIDMEM=1`
alone was not enough. The variable costs other models 3–6% prompt speed, so don't set it globally.

**Alternative fix (tested 2026-12-21):** set the BIOS UMA frame buffer to **2 GB**. Qwen4 then loads
cleanly without the variable (3 loads, no BO_VA errors) and is ~2% faster, but the host has 1 GB
less RAM for everything else. Pick one: 1 GB UMA + the variable, or 2 GB UMA without it.

## `dmesg` inside an unprivileged LXC returns nothing

`dmesg: read kernel buffer failed: Operation not permitted`, so a script that counts
`BO_VA` or amdgpu errors inside the container always reports 0. Check the kernel log on the
Proxmox host.

## `LD_LIBRARY_PATH` doesn't switch the fork to another ROCm

`libggml-hip.so` is linked with an RPATH (not RUNPATH) pointing at the ROCm it was built
against, and RPATH wins over `LD_LIBRARY_PATH`. Check with `ldd`. To A/B another ROCm,
copy the `bin` folder and `patchelf --force-rpath --set-rpath <copy>:<other-rocm>/lib` on
every `.so` and `llama-server` in the copy.

## GUI hardware monitors can crash the GPU

Tools that poll the SMU's power and temperature sensors through sysfs/hwmon during
GPU compute can stall the SMU on Phoenix APUs and cause amdgpu ring timeouts (reported in
[llama.cpp #32165](https://github.com/ggml-org/llama.cpp/discussions/32165)). Use `amd-smi`
or `nvtop`.

## Qwen4 needs its n-gram table kept off the GPU

Qwen4-35B-A3B GGUFs come as two files; the second is a ~11–41 GB n-gram ("Engram") lookup
table read one row per token. Load with `--load-mode mmap -ot per_layer_token_embd=CPU`
(or `--ple <table.gguf>` on builds that have it) so it stays on the SSD and only ~20 GB
goes to GPU memory.

## Open WebUI install pulls 7 GB of CUDA

`pip install open-webui` resolves to the CUDA build of PyTorch. Install
`torch --index-url https://download.pytorch.org/whl/cpu` first. See [07-open-webui](07-open-webui.md).

## Context size: the 35B models fit, but not at any context

Host RAM left free with Qwen3.6-35B loaded (32 GB box, GTT 26 GiB):

| Setup | GPU memory used | Host RAM free |
|---|---|---|
| Vulkan, 64K context | 23.5 GB | 5.9 GB |
| Vulkan, 128K | 25.4 GB | 3.9 GB |
| Vulkan, 256K | 25.7 GB | **0.2 GB → "Not enough memory for command submission"** |
| gfx1103 fork (ROCm), 64K | — | 2.4 GB |
| gfx1103 fork (ROCm), 32K | — | 3.6 GB |

Keep 3+ GB free for the OS, the prompt cache and your shell.

## Benchmark loops keep running after you disconnect

Stopping an SSH session (or a tool that ran a command over SSH) does not stop a loop running
on the remote box. Two overlapping `llama-bench` runs loaded two 20 GB models at once and
the host OOM-killed both, plus a system service. Run benchmarks under `tmux`/`nohup` with a
PID file, and check `pgrep -a llama` before starting the next one.

Also: `pgrep -f name` / `pkill -f name` match their own command line when called from a
script whose arguments contain `name`. Use `pgrep -x` for exact process names.

## A benchmark measured the wrong model

The previous `llama-server` was still shutting down when the next test started. The new
server could not bind the port and exited, but the old one still answered the health check,
so the "Gemma" run actually measured Qwen. `scripts/server-bench.sh` now refuses to start
if the port already answers and checks that its own server process is alive.

Related: never overwrite a bash script while it is running. Bash reads scripts incrementally,
so the running copy executes a mix of old and new lines (here: `che-ram: command not found`).

## Container memory numbers lie about GPU memory pressure

Inside an LXC container, `/proc/meminfo` and `free` show the container's own limit, so
`MemAvailable` looked like 24 GB while the **host** was down to 900 MB and swapping: GTT
pages are host kernel memory, not charged to the container. Watch host memory
(`free -m` on the host) when sizing context, slots and drafters.

## Things that look like tuning but are not

- `-t` (threads): irrelevant once all layers are on the GPU.
- `--mlock` / `--no-mmap`: no generation difference.
- `power_dpm_force_performance_level=high`: one report fixed a GPU stuck at 800 MHz with it;
  on this box the clock was not stuck, so it changed nothing. Check `pp_dpm_sclk` under load first.
- 30-second benchmarks: run 10–20 minutes before trusting a number. Laptops with 780Ms have
  been reported to fall from 22–30 to 11–17 tok/s after ~8 minutes. The reference mini PC
  stayed flat (45–56 W package, 57–76 °C).

## PolyStrata on gfx1103: what it took

Built from commit e61f117 against ROCm 10.2 in about 8 minutes; all experts fit in GPU memory. Run its
server with a virtualenv made from `terminal/requirements.txt`, a tokenizer pack made with
`terminal/tools/strata_tokenizer.py --gguf MODEL --out DIR`, and `--window 5` for Qwen4. Benchmark
through the server: the bare engine showed 40 / 34 tok/s on Qwen4, the server 38 / 31. Its docs
discuss `amdgpu.cwsr_enable=0` for GPU resets on this chip; we ran without it and saw none in these
short tests. Numbers: [results section 13](../results/um880-780m.md).

## Open WebUI makes a simple question take minutes

Measured 2026-12-21, Open WebUI 0.14.3, Qwen3.6-35B, one 468-character question: about 4 minutes to
the end of the answer, at a healthy 46 tok/s. Where it went:

| Request | Prompt tokens | Output tokens | Duration |
|---|---|---|---|
| Chat title (runs at the same time as the answer) | 377 | 976 | 68 s, including model load |
| **The question** | **11,174** | **10,071, mostly thinking (204 s)** | 252 s, including model load |
| Follow-up suggestions (after the answer) | 724 | 2,502 | 52 s |
| Chat tags (after the answer) | 999 | 2,560 | 61 s |

- **Thinking:** the model thinks by default, on the background jobs too. A no-thinking variant in
  llama-swap fixes both; it shares the loaded process, so switching costs nothing. A small math
  question took 2.3 s without thinking and 7–16 s with it.
- **11,051 of the 11,174 prompt tokens were 32 built-in tool definitions**; the question and chat
  template were 123. The largest are `manage_canvas` (1,485), `manage_artifact` (1,423),
  `manage_automation` (1,384), `manage_note` (729), `manage_calendar_event` (553) and `manage_model`
  (511). They cost about 13 s on the first message.

```yaml
includeAliasesInList: true
models:
  "qwen3.6-35b-fast-sl":
    # cmd as usual
    filters:
      setParamsByID:
        "qwen3.6-35b-nothink":
          chat_template_kwargs:
            enable_thinking: false
```

To see this yourself: llama-swap keeps recent requests. `GET /api/metrics/activity` lists them, and
`GET /api/captures/{capture_id}` returns the full body, including the tool definitions.

**Turning the tools off:** in Open WebUI, Settings → Admin → Models → pick the model → Capabilities → untick the
**Builtin Tools** capability (stored as `capabilities.builtin_tools: false` on the model). It is per model.
The model then loses chat search, notes, calendar, canvas and memory tools inside chats.

Confirmed on a real chat afterwards: a short question sent 25 prompt tokens instead of 11,000+, with the title, tags and follow-up jobs taking 1.3–2.0 s each without thinking.
