#!/usr/bin/env python3
"""Send three fixed prompts to an OpenAI-compatible llama-server and print generation speed.

Uses llama-server's per-response `timings` block, so the numbers are server-side
generation tok/s (prompt processing excluded) plus speculative-decoding acceptance.

Env vars:
  PORT          llama-server port (default 9999)
  HOST          llama-server host (default 127.0.0.1)
  MODEL         model name to send (needed when talking to llama-swap; ignored by a bare llama-server)
  SAMPLE_TEMP   sampling temperature (default 0 = greedy). Do NOT name it TEMP: see docs/08-gotchas.md
  KW            JSON for chat_template_kwargs (default turns thinking off)
  MAX_TOKENS    max tokens per answer (default 700)
"""
import json
import os
import urllib.request

kw = json.loads(os.environ.get("KW", '{"enable_thinking": false}'))
host = os.environ.get("HOST", "127.0.0.1")
port = os.environ.get("PORT", "9999")
model = os.environ.get("MODEL")

PROMPTS = {
    "code": "Write a Python function that checks whether a string is a palindrome, with docstring and 3 tests.",
    "prose": "Explain in 150 words how DNS resolution works.",
    "short": "Translate to French: The quick brown fox jumps over the lazy dog. "
             "It was a sunny day and the children played in the park until evening.",
}

for name, prompt in PROMPTS.items():
    body = {
        "messages": [{"role": "user", "content": prompt}],
        "max_tokens": int(os.environ.get("MAX_TOKENS", "700")),
        "temperature": float(os.environ.get("SAMPLE_TEMP", "0")),
        "seed": 1,
        "chat_template_kwargs": kw,
    }
    if model:
        body["model"] = model
    req = urllib.request.Request(
        f"http://{host}:{port}/v1/chat/completions",
        json.dumps(body).encode(),
        {"Content-Type": "application/json"},
    )
    try:
        data = json.load(urllib.request.urlopen(req, timeout=900))
    except Exception as exc:  # keep going so one bad prompt doesn't hide the others
        print(f"  {name:6s} ERR {str(exc)[:200]}")
        continue
    t = data.get("timings", {})
    drafted = t.get("draft_n") or 0
    acc = f"{t.get('draft_n_accepted')}/{drafted}" if drafted else "-"
    print(f"  {name:6s} tg {t.get('predicted_per_second', 0):6.1f} tok/s  "
          f"n {t.get('predicted_n', 0):4d}  draft-accept {acc}", flush=True)
