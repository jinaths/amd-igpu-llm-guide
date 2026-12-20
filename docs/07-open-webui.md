# 7. Open WebUI as the chat front end

[Open WebUI](https://github.com/open-webui/open-webui) gives every machine on the LAN a
ChatGPT-style page in the browser, talking to llama-swap's OpenAI-compatible API.

It can run on the LLM box or anywhere else on the network. On a 32 GB box, running it
elsewhere frees ~1–3 GB of RAM for model context.

## Install with uv (no Docker), CPU-only

```bash
useradd -r -m -d /opt/open-webui -s /usr/sbin/nologin openwebui
curl -LsSf https://astral.sh/uv/install.sh | sh     # or: pipx install uv
cd /opt/open-webui
# Open WebUI targets Python 3.11; uv downloads it, the distro's python is not touched
sudo -u openwebui uv venv --python 3.11 venv
# IMPORTANT: install the CPU build of torch FIRST. Otherwise the resolver pulls the CUDA
# build: ~3 GB of nvidia-* wheels plus triton (~7 GB with caches), useless on an AMD box.
sudo -u openwebui VIRTUAL_ENV=/opt/open-webui/venv uv pip install torch --index-url https://download.pytorch.org/whl/cpu
sudo -u openwebui VIRTUAL_ENV=/opt/open-webui/venv uv pip install open-webui
uv cache clean   # as each user that ran uv
```

The install-CPU-torch-first order is the intended shortcut but was not the path tested on
the reference box. What was tested is the repair: if the CUDA build got in (check with
`uv pip list | grep -iE "nvidia|triton"`), `uv pip uninstall` every `nvidia-*` package and
`triton`, reinstall the **same** torch version from the CPU index, and clean the uv cache.

With the CPU torch the install is ~2.6 GB instead of ~10 GB.

Then:

```bash
cp configs/open-webui.env.example /etc/open-webui.env && chmod 600 /etc/open-webui.env
# edit OPENAI_API_BASE_URL and WEBUI_SECRET_KEY (openssl rand -hex 32)
cp configs/systemd/open-webui.service /etc/systemd/system/
systemctl daemon-reload && systemctl enable --now open-webui
```

First start takes a minute or two (it downloads a small embedding model). Then open
`http://<webui-host>:8080`.

## First-run checklist

1. **Create your account immediately.** The first account created becomes the admin.
2. Admin Panel → Settings → General: turn **off** new sign-ups (or set default role to pending).
3. Admin Panel → Settings → Connections: the OpenAI connection should list your llama-swap models.
   Turn off the Ollama connection (`ENABLE_OLLAMA_API=False` does it at install).
4. Set the default model (below).

## Setting the default model

Open WebUI ignores the order of models in llama-swap. Set it in Admin Panel → Settings →
Models (or Interface) → Default model. For automation: the value lives in the `config`
table of `webui.db` under `ui.default_models`; the `DEFAULT_MODELS` env var is only read
on a fresh database.

## Thinking / reasoning models

Qwen3.6/Qwen4 think by default. Per model in Open WebUI (Workspace → Models → Advanced
params) you can pass `chat_template_kwargs` `{"enable_thinking": false}` for a fast,
non-thinking variant. On Qwen4, combining `enable_thinking` with `reasoning_effort` throws
"Conflicting thinking settings": use one or the other.

## Measured end-to-end

Through Open WebUI → llama-swap with thinking on, the default Qwen3.6-35B profile (gfx1103
fork) streamed at ~44.5 tok/s; the Vulkan profile at ~37.1 tok/s. These include the
model's thinking tokens.
