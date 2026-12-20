# 4. Serving several models with llama-swap

[llama-swap](https://github.com/mostlygeek/llama-swap) is a small Go proxy with an
OpenAI-compatible API. Each model name in its YAML maps to a full `llama-server` command
line. On the first request for a model it starts that server, waits for it to be healthy,
and forwards the request; asking for another model stops the first one. With 32 GB of RAM
only one 20+ GB model fits at a time, so this is exactly the behaviour you want.

Why llama-swap over the alternatives:

| Option | Why not (for this box) |
|---|---|
| Ollama | Hides the llama.cpp flags this guide is about (MTP, batch size, cache limits); measured far slower on 780M by others |
| LM Studio | Desktop app; awkward as a headless server, and you can't pick a custom fork build per model |
| Bare `llama-server` | One model per port; clients must know which port has which model |
| llama-swap | Any binary per model (Vulkan for most, the ROCm fork for one), per-model env vars, hot-reload of the config |

## Install

```bash
# pick the latest linux_amd64 release from https://github.com/mostlygeek/llama-swap/releases
mkdir -p /opt/llama-swap /etc/llama-swap
curl -sSL -o /tmp/ls.tgz https://github.com/mostlygeek/llama-swap/releases/download/v<ver>/llama-swap_<ver>_linux_amd64.tar.gz
tar xzf /tmp/ls.tgz -C /opt/llama-swap && rm /tmp/ls.tgz
cp configs/llama-swap/config.yaml /etc/llama-swap/config.yaml
cp configs/systemd/llama-swap.service /etc/systemd/system/
systemctl daemon-reload && systemctl enable --now llama-swap
curl -s localhost:8080/v1/models
```

## Config patterns used here

See the full annotated file: [configs/llama-swap/config.yaml](../configs/llama-swap/config.yaml).

- **Macros** hold the flags every model shares (`-ngl 99 -fa on -b 2048 -ub 2048 --cache-ram ...`),
  so each model line only adds its file, context and speculative-decoding flags.
- **Per-model `env`** keeps a workaround scoped to the model that needs it
  (`GGML_VK_PREFER_HOST_MEMORY=1` for Qwen4, `LD_LIBRARY_PATH` for the ROCm fork).
- **Different binaries per model**: the fork's `llama-server` for Qwen3.6, the Vulkan one for the rest.
- **`ttl: 1800`** unloads a model after 30 idle minutes, which frees RAM and lets the GPU clock down.
- **`--host 127.0.0.1`** on every `llama-server`: only llama-swap is exposed on the network.
- **The first model in the list is not automatically the default** for clients. Open WebUI keeps
  its own default (see [07-open-webui](07-open-webui.md)).

## Calling it

Any OpenAI-compatible client works. The `model` field picks the profile:

```bash
curl http://<llm-host>:8080/v1/chat/completions -H 'Content-Type: application/json' -d '{
  "model": "qwen3.6-35b-fast",
  "messages": [{"role": "user", "content": "Hello"}],
  "chat_template_kwargs": {"enable_thinking": false}
}'
```

The response's `timings` block has the server-side speeds (`prompt_per_second`,
`predicted_per_second`) and, with speculative decoding, `draft_n` / `draft_n_accepted`.

The first request to a model waits for the load: 10–40 s for a 12–23 GB file from NVMe.

## Security

llama-swap has no authentication by default. Keep port 8080 on a trusted LAN segment or
behind a firewall rule that only allows your client machines; do not port-forward it.
llama-swap supports API keys in its config if you need them.
