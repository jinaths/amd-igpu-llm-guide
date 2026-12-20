#!/usr/bin/env bash
# Build llama.cpp for an AMD iGPU. Three variants, each in its own build dir so they can
# live side by side and be A/B tested:
#
#   build-llamacpp.sh vulkan        # recommended default: Vulkan (Mesa RADV)
#   build-llamacpp.sh rocm  gfx1103 # stock ROCm/HIP build (slower than Vulkan for generation on 780M)
#   build-llamacpp.sh fork  gfx1103 # AaronWangTT gfx1103 fork, Qwen3.6-35B-A3B fast paths (experimental)
#
# env: SRC=/opt/llama.cpp (upstream checkout)  FORK_SRC=/opt/llama-fast  REF=<tag or commit to pin>
# Pin a commit and re-run your baselines after every upgrade: Vulkan regressions of ~30%
# between builds have been recorded upstream.
set -euo pipefail
VARIANT=${1:?vulkan|rocm|fork}
ARCH=${2:-gfx1103}      # 780M/760M = gfx1103, 890M/880M = gfx1150, 8060S (Strix Halo) = gfx1151
SRC=${SRC:-/opt/llama.cpp}
FORK_SRC=${FORK_SRC:-/opt/llama-fast}
JOBS=$(nproc)

rocm_env() {
  # ROCm 10.x installs under /opt/rocm/core-<ver>; older layouts use /opt/rocm
  R=$(ls -d /opt/rocm/core-* 2>/dev/null | sort -V | tail -1 || true)
  R=${R:-/opt/rocm}
  export PATH=$R/bin:$PATH ROCM_PATH=$R HIPCXX=$R/lib/llvm/bin/clang++
  echo "ROCm at $R"
}

case "$VARIANT" in
  vulkan)
    # deps (Ubuntu 24.04): build-essential cmake git ccache libvulkan-dev glslc mesa-vulkan-drivers
    [ -d "$SRC" ] || git clone https://github.com/ggml-org/llama.cpp "$SRC"
    cd "$SRC"; [ -n "${REF:-}" ] && git fetch --tags && git checkout "$REF"
    cmake -S . -B build-vulkan -DCMAKE_BUILD_TYPE=Release -DGGML_VULKAN=ON -DGGML_NATIVE=ON
    cmake --build build-vulkan --target llama-server llama-bench llama-cli -j "$JOBS"
    ;;
  rocm)
    rocm_env
    [ -d "$SRC" ] || git clone https://github.com/ggml-org/llama.cpp "$SRC"
    cd "$SRC"; [ -n "${REF:-}" ] && git fetch --tags && git checkout "$REF"
    cmake -S . -B build-rocm -G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_HIP=ON \
      -DAMDGPU_TARGETS="$ARCH" -DCMAKE_PREFIX_PATH="$ROCM_PATH"
    cmake --build build-rocm --target llama-server llama-bench -j "$JOBS"
    ;;
  fork)
    # Only pays off for qwen35 / qwen35moe models (Qwen3.6-35B-A3B) on a native gfx1103 build.
    # Other models run the fork's generic HIP path, which is slower than Vulkan.
    rocm_env
    [ -d "$FORK_SRC" ] || git clone -b QWen3.6-35B-A3B-Fast https://github.com/AaronWangTT/llama.cpp "$FORK_SRC"
    cd "$FORK_SRC"; [ -n "${REF:-}" ] && git checkout "$REF"
    cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_HIP=ON \
      -DGPU_TARGETS="$ARCH" -DCMAKE_HIP_ARCHITECTURES="$ARCH" -DGGML_NATIVE=ON -DLLAMA_CURL=OFF \
      -DCMAKE_PREFIX_PATH="$ROCM_PATH"
    cmake --build build --target llama-server llama-bench -j "$JOBS"
    echo "Run with LD_LIBRARY_PATH=$ROCM_PATH/lib, and never export TEMP (see docs/08-gotchas.md)."
    ;;
  *) echo "unknown variant $VARIANT"; exit 1 ;;
esac
