#!/usr/bin/env bash
# Sustained-load test: back-to-back 600-word essays for N seconds, one tok/s line per request,
# while logging GPU memory (GTT) and host MemAvailable every 60 s. Catches thermal throttling,
# memory growth (e.g. the --cache-ram prompt cache) and driver errors that a 30-second
# llama-bench run never shows.
#
# usage: sustained.sh MODEL.gguf "<extra llama-server flags>" CTX SECONDS
#   env: LLB=<dir with llama-server>  MODELS=<model dir>
# afterwards also check: dmesg | grep -iE "amdgpu|ring|reset|oom"
set -u
LLB=${LLB:-/opt/llama.cpp/build-vulkan/bin}
MODELS=${MODELS:-/models}
MODEL=$1; FLAGS=$2; CTX=$3; SECS=$4
CARD=$(ls -d /sys/class/drm/card[0-9]*/device 2>/dev/null | grep -v -- "-" | head -1)
LOG=$(mktemp /tmp/sustained.XXXX.log)

( while true; do
    gtt=$(( $(cat "$CARD/mem_info_gtt_used") / 1048576 ))
    avail=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
    echo "# $(date +%T) gtt_used=${gtt}MiB host_avail=${avail}MiB"
    sleep 60
  done ) &
MON=$!

# shellcheck disable=SC2086
"$LLB/llama-server" --port 9999 --host 127.0.0.1 -ngl 99 -t 8 --jinja -fa on -b 2048 -ub 2048 \
  --cache-ram 1024 -m "$MODELS/$MODEL" -c "$CTX" $FLAGS > "$LOG" 2>&1 &
PID=$!
for _ in $(seq 1 300); do curl -s localhost:9999/health | grep -q ok && break; sleep 2; done

end=$(( $(date +%s) + SECS )); k=0
while [ "$(date +%s)" -lt "$end" ]; do
  k=$((k + 1))
  curl -s localhost:9999/v1/chat/completions -H "Content-Type: application/json" -d "{
      \"messages\": [{\"role\": \"user\", \"content\": \"Write a detailed 600-word essay about topic number $k: the history of computing.\"}],
      \"max_tokens\": 800, \"temperature\": 0.7,
      \"chat_template_kwargs\": {\"enable_thinking\": false}}" |
    python3 -c 'import json,sys,time; t=json.load(sys.stdin).get("timings",{}); print("%s %.1f tok/s" % (time.strftime("%H:%M:%S"), t.get("predicted_per_second",0)), flush=True)'
done

kill "$PID" "$MON" 2>/dev/null; wait 2>/dev/null
rm -f "$LOG"
