# Contributing results

The most useful contribution is **measured numbers from a different AMD iGPU or memory
setup**: 760M, 880M/890M, 8060S, 680M, LPDDR5X laptops, 64/96 GB kits. Also welcome:
corrections, newer llama.cpp/Mesa versions that change the picture, and models this repo
hasn't tried.

## Adding a result file

1. Use the method in [docs/09-benchmark-method.md](docs/09-benchmark-method.md):
   `scripts/bench-matrix.sh` for llama-bench numbers and `scripts/server-bench.sh` for anything
   with speculative decoding.
2. Run `scripts/check-gpu.sh` and include its output (it shows driver, GTT size and RAM config).
3. Add `results/<device>-<igpu>.md` with:

```markdown
# Results: <device> (<CPU>, <iGPU>, <RAM config>)

| Item | Value |
|---|---|
| RAM | 2 × __ GB DDR5-____ / LPDDR5X-____ |
| GTT size | __ GiB (how set) |
| UMA carve-out | __ GB |
| OS / kernel | |
| Mesa / ROCm | |
| llama.cpp build | b_____ |
| Power mode / TDP | |

| Model (file) | Build | Flags beyond defaults | pp2048 | tg128 | Server tg code / prose / short |
|---|---|---|---|---|---|
```

4. Open a pull request. Say what you'd expect to differ from the reference box and whether it did.

## Ground rules

- Measured numbers only in result tables. Label anything else as a claim or estimate.
- Include the versions: a number without a llama.cpp build and driver version can't be compared.
- No hostnames, IPs, serial numbers or account details in configs or logs.
