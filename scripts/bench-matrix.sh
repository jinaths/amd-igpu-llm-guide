#!/usr/bin/env bash
# llama-bench A/B: run the same pp/tg test over several models with one build/env, so two
# builds (or two env settings) can be compared row by row. Raw CSV is kept next to the summary.
#
# usage: [ENV=val ...] bench-matrix.sh LABEL BINDIR "model1.gguf model2.gguf ..." [extra llama-bench args]
# example:
#   bench-matrix.sh vulkan /opt/llama.cpp/build-vulkan/bin "gpt-oss-20b-MXFP4.gguf gemma-4-26B-A4B-it-qat-UD-Q4_K_XL.gguf"
#   RADV_PERFTEST=nogttspill bench-matrix.sh nogttspill /opt/llama.cpp/build-vulkan/bin "gpt-oss-20b-MXFP4.gguf"
#   bench-matrix.sh depth32k /opt/llama.cpp/build-vulkan/bin "gpt-oss-20b-MXFP4.gguf" -d 32768
set -u
LABEL=$1; BIN=$2; LIST=$3; shift 3
MODELS=${MODELS:-/models}
OUT=${OUT:-$HOME/bench-raw}
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$OUT"

for m in $LIST; do
  csv="$OUT/${LABEL}_${m%.gguf}.csv"
  "$BIN/llama-bench" -m "$MODELS/$m" -ngl 99 -t 8 -fa 1 -ub 2048 -b 2048 -p 2048 -n 128 -r 3 \
    -o csv "$@" > "$csv" 2> "${csv%.csv}.err"
  python3 "$HERE/bench-parse.py" "$LABEL" "${m:0:28}" "$csv"
done
