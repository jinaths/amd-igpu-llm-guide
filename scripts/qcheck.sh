#!/bin/bash
# Start llama-server with MODEL + flags (4 slots, 32K ctx), run qcheck.py's quality spot-check, stop.
# usage: qcheck.sh MODEL.gguf "<extra llama-server flags>"   env: KW='{"enable_thinking": true}'  MODELS=/models  LLB=<bin dir>
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
if curl -s -m 2 localhost:9999/health >/dev/null; then echo "  port busy"; exit 1; fi
LOG=$(mktemp /tmp/qcheck.XXXX.log)
"${LLB:-/opt/llama.cpp/build-vulkan/bin}/llama-server" --port 9999 --host 127.0.0.1 -ngl 99 -t 8 --jinja -fa on -b 2048 -ub 2048 --cache-ram 1024 -m "${MODELS:-/models}/$1" -c 32768 -np 4 ${2:-} > "$LOG" 2>&1 &
PID=$!
for _ in $(seq 1 300); do kill -0 $PID 2>/dev/null || break; curl -s localhost:9999/health | grep -q ok && break; sleep 2; done
if ! curl -s localhost:9999/health | grep -q ok; then echo "  LOAD FAIL"; tail -5 "$LOG"; kill $PID 2>/dev/null; exit 1; fi
T0=$(date +%s); python3 "$HERE/qcheck.py"; echo "  wall $(( $(date +%s) - T0 )) s"
kill $PID; while kill -0 $PID 2>/dev/null; do sleep 1; done; sleep 5; rm -f "$LOG"
