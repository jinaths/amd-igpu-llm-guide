#!/usr/bin/env bash
# Start llama-server with the given model + flags, run client.py's three prompts, stop the server.
# This is how every "tg (API)" number in this repo was measured: real chat requests,
# speculative decoding included, which llama-bench cannot measure.
#
# usage: server-bench.sh MODEL.gguf "<extra llama-server flags>" [ctx]
#   env: LLB=<dir with llama-server>  MODELS=<model dir>  SAMPLE_TEMP=0  KW='{"enable_thinking":false}'
# example:
#   ./server-bench.sh Qwen3.6-35B-A3B-MTP-UD-Q4_K_XL.gguf "--spec-type draft-mtp --spec-draft-n-max 2" 32768
set -u
LLB=${LLB:-/opt/llama.cpp/build-vulkan/bin}
MODELS=${MODELS:-/models}
HERE=$(cd "$(dirname "$0")" && pwd)
MODEL=$1; FLAGS=${2:-}; CTX=${3:-16384}
LOG=$(mktemp /tmp/server-bench.XXXX.log)

# Refuse to run if something already answers on the port: otherwise the health check below
# succeeds against the OLD server and you benchmark the wrong model without noticing.
if curl -s -m 2 localhost:9999/health >/dev/null; then
  echo "  port 9999 busy: another llama-server is still running (pgrep -a llama-server)"; exit 1
fi

# shellcheck disable=SC2086  # FLAGS is intentionally word-split
"$LLB/llama-server" --port 9999 --host 127.0.0.1 -ngl 99 -t 8 --jinja -fa on -b 2048 -ub 2048 \
  --cache-ram 1024 -m "$MODELS/$MODEL" -c "$CTX" $FLAGS > "$LOG" 2>&1 &
PID=$!

for _ in $(seq 1 300); do
  kill -0 "$PID" 2>/dev/null || break            # server died while loading
  curl -s localhost:9999/health | grep -q ok && break; sleep 2
done
if ! kill -0 "$PID" 2>/dev/null || ! curl -s localhost:9999/health | grep -q ok; then
  echo "  LOAD FAIL (log: $LOG)"; tail -8 "$LOG"; kill "$PID" 2>/dev/null; exit 1
fi

python3 "$HERE/client.py"
CARD=$(ls -d /sys/class/drm/card[0-9]*/device 2>/dev/null | grep -v -- "-" | head -1)
if [ -r "$CARD/mem_info_gtt_used" ]; then
  echo "  GPU memory (GTT) in use: $(( $(cat "$CARD/mem_info_gtt_used") / 1048576 )) MiB," \
       "host MemAvailable: $(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo) MiB"
fi

kill "$PID"; while kill -0 "$PID" 2>/dev/null; do sleep 1; done
sleep 5   # let the driver release GTT before the next run
rm -f "$LOG"
