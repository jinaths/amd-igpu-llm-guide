# 2. Host prerequisites: let the GPU see enough memory

The iGPU can use system RAM in two ways:

| Pool | What it is | Set where | Recommended |
|---|---|---|---|
| **UMA frame buffer** ("VRAM") | A fixed slice of RAM reserved for the GPU at boot; invisible to the OS | BIOS (often "UMA Frame Buffer Size" or "iGPU Configuration → UMA_SPECIFIED") | Small: **1 GB** (512 MB–2 GB) |
| **GTT** | Ordinary system RAM the GPU may map on demand | Linux kernel parameter | **Large**: most of RAM minus what the OS needs |

llama.cpp's Vulkan backend allocates model weights in GTT, so a large GTT is what lets a
22 GB model load at all. A large UMA carve-out just wastes RAM that the OS can never use.

## Raise the GTT limit

By default the kernel lets the GPU map about half of RAM. On a 32 GB box that is ~16 GB,
which is too small for the 35B MoE models.

The limit is set in 4 KiB pages through the `ttm` module. For **26 GiB** (32 GB box used
only for LLMs, leaving ~5 GB for the OS and services):

```
26 GiB = 26 × 1024 × 1024 × 1024 / 4096 = 6815744 pages
```

**Option A: GRUB** (most installs, including Proxmox VE on ext4/LVM):

```bash
# /etc/default/grub
GRUB_CMDLINE_LINUX_DEFAULT="quiet ttm.pages_limit=6815744 ttm.page_pool_size=6815744"
update-grub && reboot
```

**Option B: systemd-boot** (e.g. Proxmox on ZFS): append the same two parameters to
`/etc/kernel/cmdline`, then `proxmox-boot-tool refresh` (or your distro's equivalent).

**Option C: modprobe** `/etc/modprobe.d/ttm.conf` with
`options ttm pages_limit=6815744 page_pool_size=6815744`, then rebuild the initramfs.

Verify after reboot:

```bash
cat /proc/cmdline
cat /sys/class/drm/card*/device/mem_info_gtt_total   # bytes; 26 GiB = 27917287424
```

How big to go:

| Total RAM | Box also runs other services | LLM-only box |
|---|---|---|
| 32 GB | 20–22 GiB | **26 GiB** (tested) |
| 64 GB | 48 GiB | 56 GiB |
| 96 GB | 80 GiB | 88 GiB |

Setting it too high lets a big model plus its context push the host into the OOM killer.
Keep 5–6 GB for the OS even on an LLM-only box, and see [docs/08-gotchas.md](08-gotchas.md)
for the prompt-cache setting that silently eats host RAM.

`amdgpu.gttsize` is the old way and is deprecated; use `ttm` unless it does not work on your kernel.

**Recovery:** a bad value can stop the box from booting cleanly. Keep console access, and at
the GRUB menu press `e` on the entry to remove the parameters for one boot.

## BIOS settings that matter

| Setting | Value | Why |
|---|---|---|
| UMA frame buffer | 1 GB (UMA_SPECIFIED) | Leaves the rest of RAM for GTT and the OS |
| Memory | Both channels populated, rated speed (check `dmidecode -t memory`) | Single channel halves generation speed |
| IOMMU | Enabled | Needed for device passthrough and some NPU drivers; no measured speed effect |
| Power mode / TDP | Default or "Balanced" unless a 10-minute load test shows no throttling | Sustained speed matters more than burst |

A small UMA carve-out has one known side effect: with Qwen4-35B-A3B on Vulkan, the driver
filled the 1 GB carve-out and hung. The fix is an environment variable, not a bigger
carve-out; see [docs/08-gotchas.md](08-gotchas.md).

## Driver stack

- **Vulkan driver: Mesa RADV.** AMDVLK is discontinued and caps single allocations at 2 GiB.
  Check that `vulkaninfo --summary` shows `RADV` and your GPU (e.g. `RADV PHOENIX`), not
  `llvmpipe` (a CPU fallback that silently runs everything on the CPU).
- **Newer Mesa = faster prompts.** Ubuntu 24.04's Mesa 25.2.8 → Mesa 26.3.2 from the
  [kisak-mesa PPA](https://launchpad.net/~kisak/+archive/ubuntu/kisak-mesa) gave **+9–17%
  prompt speed** and +1–4% generation on every model tested (table in [results](../results/um880-780m.md)).
  ```bash
  add-apt-repository ppa:kisak/kisak-mesa && apt update && apt full-upgrade
  ```
  Keep a way back (snapshot, or `ppa-purge`): some Mesa 26.x versions broke llama.cpp for some users.
- **ROCm** is only needed for the HIP builds (stock ROCm or the gfx1103 fork). The 780M is
  gfx1103; ROCm 10.2 ships native gfx1103 packages (`amdrocm-core-dev10.2-gfx1103`), so the old
  `HSA_OVERRIDE_GFX_VERSION=11.0.0` trick is not needed. Avoid ROCm 10.1 (a gfx11 compiler bug).
- **Kernel:** tested on 7.0.14. Kernel 7.4 is reported to add an iGPU memory-path optimisation
  ("PerfOpt", +4–12% claimed on 780M); not tested here.

## Running in a container (LXC, Docker)

The GPU is usable from an unprivileged container if you pass the device nodes through and
the container's user can open them:

- Vulkan needs `/dev/dri/renderD128`; ROCm also needs `/dev/kfd`.
- Give them the group ID of the container's `render` group (check with `getent group render`
  inside the container; it was 993 on Ubuntu 24.04).
- Example for Proxmox VE: `pct set <id> --dev0 /dev/dri/renderD128,gid=993 --dev1 /dev/kfd,gid=993`.
- The GTT limit can only be set on the **host**; the container inherits it.
- `/sys/class/drm/card*/device/mem_info_*` is not visible in an unprivileged container: read
  GPU memory use on the host.
