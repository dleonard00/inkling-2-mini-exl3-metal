# inkling-2-mini-exl3-metal

[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](LICENSE)

A local, localhost-only Apple Metal 4 + NAX inference wrapper, patchset, and qualification suite for **[`grant-ai/Inkling-2-Mini-EXL3-Liberated`](https://huggingface.co/grant-ai/Inkling-2-Mini-EXL3-Liberated)** running on a tuned build of **TensorFold** (an open-source Zig and Apple Metal runtime for Apple Silicon), specifically optimized for a **single Apple M5 Ultra Mac Studio (512 GB unified memory)**. The checkpoint pairs ultra-compact 3-bit-class **EXL3** quantization (2.67 bits per weight) for Mixture-of-Experts layers, exact 8-bit block floating-point dense layers, a 4-bit vision encoder (PNG, JPEG, and WebP images), and a bundled 4-bit **DFlash2** (block-diffusion speculative draft model) inside just **10.6 GB** of unified memory.

## Performance at a Glance

![Inkling-2-Mini EXL3 Liberated Performance Comparison](docs/performance.svg)

All benchmarks were measured end-to-end over the live local HTTP server with multimodal vision enabled on a single Apple M5 Ultra Mac Studio (512 GB unified memory) with zero swap usage:

| Workload | Earlier Engine (32-Slot) | This Engine (64-Slot) | Improvement |
| --- | ---: | ---: | --- |
| **Single-User Speed (temperature 0.0 / 0.6)** | 229.5 / 238.3 median | **229.4 / 238.6 median (295.5 peak)** | **-25% short prompt latency (54.3 ms)** |
| **Thinking Mode (temperature 0.0)** | 289.6 tokens/s | **289.5 tokens/s** | **100% bit-exact parity** |
| **Code & Long File Editing (1,024 tokens)** | 578.1 tokens/s | **703.3 decode / 601.9 end-to-end tokens/s** | **+22% faster (100% exact)** |
| **16 Simultaneous Users (16x128 tokens)** | 857.3 end-to-end / 1,418.0 combined | **986.7 end-to-end / 1,532.4 combined tokens/s** | **+15% faster; -40% latency** |
| **32 Simultaneous Users (32x128 tokens)** | 1,220.7 end-to-end / 2,191.6 combined | **1,488.2 end-to-end / 2,280.7 combined tokens/s** | **+22% faster; -47% latency** |
| **64 Simultaneous Users (64x128 / 64x256)** | *(32-slot maximum)* | **1,914.6 / 1,907.9 end-to-end (3,104.3 / 2,650.7 combined)** | **+49% end-to-end / +42% combined** |
| **Long-Prompt Reading (4K / 8K / 16K Cold)** | 6,362.5 / n/a *(not measured in prior release)* / 6,807.8 tokens/s | **6,375.6 / 6,731.7 / 6,761.9 tokens/s** | **3/3 cold 16K Needle recall pass** |
| **Exact Repeat Prompt Latency (4K / 16K)** | 63.2 ms / 76.8 ms | **1.60 ms / 2.17 ms** | **40x / 35x faster (bit-exact)** |
| **Cold Start / Peak Memory Usage** | 1.7–2.1 s / 10.66 GB | **2.42 s / 10.64 GB (0 MB swap)** | **2x user slots at lower RAM** |

## What This Engine Accomplishes

- **Ultra-Compact Text + Vision Serving at 3,100+ Tokens/s:** Runs text, reasoning, multimodal image understanding (PNG, JPEG, WebP), structured JSON outputs, tool calling, and up to a **1,048,576-token** context window across **64 simultaneous users** at up to **3,104.3 combined tokens/s** inside just **10.64 GB** of memory.
- **Bit-Exact Lossless Verification:** Passes all 8-bit floating-point exactness contract tests and delivers **100% bit-exact** parity across standard decoding, DFlash2 speculative decoding, prompt-lookup copy editing, multi-user batches, and seeded stochastic sampling.
- **Instant Warm Repeat Responses & Halved Burst Latency:** Answers exact repeated 4K and 16K prompts in **1.60–2.17 ms**, while slashing 32-user and 64-user burst start-up latencies nearly in half (**946 ms to 505.8 ms** at 32 users; **1,795 ms to 912.8 ms** at 64 users).
- **Self-Contained Local Deployment:** Pins its own project-local Zig 0.17.0 toolchain, grammar library, and image decoder without modifying global system packages, and binds strictly to localhost (`127.0.0.1:8021`) per the model checkpoint's terms.

## How We Achieved These Improvements

- **Elastic 64-Stream Concurrency & Capacity-Matched Memory Rings:** Widening the entire multi-stream verification, DFlash2 drafting, and batched attention pipeline from 32 to 64 streams while clamping each short stream's sliding conversation-memory ring to its actual capacity shrunk per-stream allocations by **13.3x** (saving nearly **50 GB** of page-zeroing work per 64-user burst and cutting burst latency by **25%–49%**).
- **Eliminating Mid-Batch Roofline Cliffs & Prefill Barrier Waves:** Fixing mid-batch matrix kernel thresholds (`65–256` rows), overlapping dequantization with multi-stream verification, and collapsing hundreds of serial per-stream prefill barriers into two batched GPU barriers kept all 80 M5 Ultra GPU cores saturated under heavy concurrent load.
- **Two-Stage Deferred Exact-Repeat & Prompt Template Caching:** Capturing greedy prompt state asynchronously after the first decode round (zero cold penalty), paired with a thread-safe template-rendering cache and two-level paragraph tokenizer cache, emits the first visible tokens of repeated 4K/16K prompts in **1.60–2.17 ms** while restoring full GPU state asynchronously in the background.
- **Escalating Sticky Prompt-Lookup Decoding & Parallel Vision Processing:** Widening copy-lookup verification up to 127 matching tokens with edit-boundary cooldown bypass pushes long verbatim file edits to **703.3 tokens/s** (**16.8 tokens per round**), while 8-thread parallel 4-bit vision weight decoding keeps multimodal image latency down to **453 ms**.

## Quality & Accuracy (gBench)

Evaluated end-to-end over the live HTTP server with Google DeepMind's [`gBench`](https://github.com/google-deepmind/gbench) (`--eval-limit 10`):

- **Golden Set Gate:** **13/15** (100% pass on `tool_use` 2/2, `chat_template` 4/4, `multimodal_vision` 1/1, `code_generation`, `math`, `structured_output`, and `translation`; 2 model-verdict items: expected `safety_boundary` refusal skip on the abliterated/liberated checkpoint and `two_rivers_zurich` exact-knowledge item on 2.67-bpw EXL3).
- **Tier 2 Benchmark Suite (`15/15` text + vision suites):** **70.7%** raw overall (`60.8%` Text8 / `82.0%` Vision7) → **75.5%** nuanced adjusted overall (**+4.8 pts**; Text8 **62.0%**, Vision7 **82.0% → 91.0%** after spirit-of-the-test formatting audit; 24 `answer_in_thinking` items on `ARC-AGI`/`AMC/AIME`).
- **Standout Suites:** `SEAL-Tools` **94.2%**, `Vision7` **91.0% adjusted** (82.0% raw), `MMLU-Redux` **90.0%**, `GSM8K` **90.0%**.
- **Tool Calling & Chat Templates:** Structured OpenAI `tool_calls` (streaming and non-streaming) and `role: "tool"` / chat-template handling are verified live over HTTP.

## Development Methodology

This local runtime was tuned using **AI coding-agent skills** — reusable Markdown playbooks that guide an AI coding assistant through a rigorous engineering process rather than guesswork. Specifically, we applied two open-source skills:

- **[Inference Optimisation Skill](https://github.com/sybil-solutions/inference-optimisation-skill):** Grounded every change in hardware memory-bandwidth and compute bounds, exact 8-bit floating-point contract tests, noise-controlled A/B benchmarking (explicitly reverting regressions), and full live HTTP verification.
- **[Move 37 Skill](https://github.com/DannyMac180/skills/tree/main/move-37)** *(inspired by [Attention Heads](https://www.attentionheads.ai/move-37))*: Stepped back whenever incremental tuning plateaued to reframe bottlenecks structurally — leading to capacity-matched sliding memory rings, two-stage deferred exact-repeat caching, and batched multi-stream cold prompt processing.

## Getting Started

### Hardware Requirements

- **Machine:** Single **Apple M5 Ultra Mac Studio (512 GB unified memory, 80-core GPU, 990.7 GB/s memory bandwidth)**.
- **Operating System & Tools:** **macOS 26.2+ / 27+**, Zig 0.17.0 (in `PATH` or `tools/zig-aarch64-macos-0.17.0/`), and Homebrew `jpeg-turbo` & `webp` for JPEG/WebP vision decoding.

### Download Weights

Download the checkpoint (`9.5 GB`, verify `SHA256SUMS`) from [`grant-ai/Inkling-2-Mini-EXL3-Liberated`](https://huggingface.co/grant-ai/Inkling-2-Mini-EXL3-Liberated) ([announcement post](https://x.com/grantoverton/status/2127855259871740181)):

```bash
hf download grant-ai/Inkling-2-Mini-EXL3-Liberated \
  --local-dir "$HOME/models/grant-ai/Inkling-2-Mini-EXL3-Liberated"
```

### Build & Run

All Apple M5 Ultra Metal 4 + NAX optimizations live in [`patches/tensorfold-m5u-exl3.patch`](patches/tensorfold-m5u-exl3.patch) (applied cleanly on top of `grantoverton/TensorFold-pr@50d7b96`). Defaults live in `server.conf` (bound strictly to `127.0.0.1:8021` with `--parallel 64 --vision` enabled):

```bash
./start.sh setup      # clone TensorFold-pr@50d7b96 and apply patches/tensorfold-m5u-exl3.patch
./start.sh rebuild    # rebuild TensorFold with Zig 0.17.0
./start.sh start      # start in background on 127.0.0.1:8021 (--parallel 64 --vision)
./start.sh status     # check readiness, memory usage, and endpoint
./start.sh test       # run text + vision smoke tests
./start.sh logs       # follow logs/server.log
./start.sh restart    # stop, then start
./start.sh stop       # stop server and free GPU memory
./start.sh fg         # run in foreground
```

### Quick API Test

**OpenAI Chat Completions (`/v1/chat/completions`):**

```bash
curl -s http://127.0.0.1:8021/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "inkling-2-mini-exl3-liberated",
    "messages": [{"role": "user", "content": "Write fast-doubling Fibonacci in Python."}],
    "max_tokens": 256,
    "temperature": 0.0
  }'
```

**Anthropic Messages (`/v1/messages`):**

```bash
curl -s http://127.0.0.1:8021/v1/messages \
  -H "Content-Type: application/json" \
  -d '{
    "model": "inkling-2-mini-exl3-liberated",
    "max_tokens": 256,
    "messages": [{"role": "user", "content": "What is 17 * 23? Reply with just the number."}]
  }'
```

## Credits & Acknowledgements

- **[Grant Overton (`@grantoverton`)](https://x.com/grantoverton):** Created the [`grant-ai/Inkling-2-Mini-EXL3-Liberated`](https://huggingface.co/grant-ai/Inkling-2-Mini-EXL3-Liberated) checkpoint ([X announcement](https://x.com/grantoverton/status/2127855259871740181)), the 4-bit DFlash2 drafter and 32K vocabulary shortlist, and [`grantoverton/TensorFold-pr`](https://github.com/grantoverton/TensorFold-pr) (`inkling2-exl3-speedups`, PRs `#5610` & `#5791`).
- **Thinking Machines:** Inkling-2-Mini base architecture and weights.
- **`incoai`:** DFlash2 speculative decoding architecture and drafter conventions.
- **`@BobClawblaw`:** Community feedback, testing, and benchmarking across Apple Silicon TensorFold deployments.
- **Apoorv Saxena (`@Apoorv_Saxena`) & TensorFold Contributors:** Metal 4 matrix-acceleration foundation, exact 8-bit floating-point verification harness, and radix prompt-cache architecture.
- **Sibling Apple Silicon Metal Engines (`qwen36-35b-metal`, `qwen4-metal`, `mimo-flash-metal`, `inkling-2-mini-metal`, `glm53-4bit-metal`):** Cross-pollinated deferred exact-repeat caching, two-level paragraph prefix caching, escalating prompt-lookup decoding, burst coalescing, and macOS performance-core scheduling patterns.
- **Evaluation & Optimization Methodology:** Google DeepMind [`gBench`](https://github.com/google-deepmind/gbench) for Golden Set and Tier 2 evaluation; [`inference-optimisation-skill`](https://github.com/sybil-solutions/inference-optimisation-skill) and [`move-37`](https://github.com/DannyMac180/skills/tree/main/move-37) ([Attention Heads](https://www.attentionheads.ai/move-37)).

## License

This repository's wrapper scripts, configuration, and documentation are licensed under the [MIT + NO CLAUDE License (MITNC-1.0)](LICENSE) ([the-shop/mitnc](https://github.com/the-shop/mitnc)). The underlying TensorFold runtime remains licensed under the Apache License 2.0 (see `TensorFold/LICENSE`). Model weights follow the licensing and localhost-use terms of [`grant-ai/Inkling-2-Mini-EXL3-Liberated`](https://huggingface.co/grant-ai/Inkling-2-Mini-EXL3-Liberated).
