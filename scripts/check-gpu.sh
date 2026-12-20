#!/usr/bin/env bash
# Sanity checks before benchmarking anything. Each line says what "good" looks like.
# Works on bare metal or inside a container that has /dev/dri passed through.
CARD=$(ls -d /sys/class/drm/card[0-9]*/device 2>/dev/null | grep -v -- "-" | head -1)
mib() { echo $(( $(cat "$1") / 1048576 )); }

echo "== Vulkan device (want: RADV + your GPU, NOT llvmpipe = silent CPU fallback)"
vulkaninfo --summary 2>/dev/null | grep -E "deviceName|driverName|driverInfo" | sed 's/^ */  /'

if [ -n "$CARD" ] && [ -r "$CARD/mem_info_gtt_total" ]; then
  echo "== GPU memory (UMA carve-out = vram, shared system RAM = gtt)"
  echo "  vram total $(mib "$CARD/mem_info_vram_total") MiB, used $(mib "$CARD/mem_info_vram_used") MiB"
  echo "  gtt  total $(mib "$CARD/mem_info_gtt_total") MiB, used $(mib "$CARD/mem_info_gtt_used") MiB"
  echo "  (default GTT is ~half of RAM; raise it with ttm.pages_limit, see docs/02-host-prerequisites.md)"
  echo "== GPU clock states (* = current; stuck at the lowest under load = power/governor problem)"
  sed 's/^/  /' "$CARD/pp_dpm_sclk" 2>/dev/null
  echo "  power_dpm_force_performance_level: $(cat "$CARD/power_dpm_force_performance_level" 2>/dev/null)"
else
  echo "== sysfs GPU memory not visible here (normal inside an unprivileged container); check on the host"
fi

echo "== ROCm / KFD (only needed for HIP builds)"
ls -l /dev/kfd 2>/dev/null | sed 's/^/  /' || echo "  /dev/kfd missing"
command -v rocminfo >/dev/null && rocminfo 2>/dev/null | grep -m2 -E "Name: +gfx" | sed 's/^ */  /'

echo "== RAM (want both channels populated at rated speed)"
command -v dmidecode >/dev/null && dmidecode -t memory 2>/dev/null | grep -E "^\s+(Size|Configured Memory Speed):" | grep -v "No Module" | sed 's/^\s*/  /'
free -g | sed 's/^/  /'
