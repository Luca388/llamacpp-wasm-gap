# llamacpp-wasm-gap

**English** | [한국어](README.ko.md)

**Analysis of Performance Loss Factors in WebAssembly-Based llama.cpp CPU Inference Compared with Native Execution** — measurement code and data.

We compare the CPU inference performance of native llama.cpp with llama.cpp compiled to WebAssembly,
and break the performance loss down by cause. Targets are four small LLMs (SmolLM2-135M to Llama-3.2-1B); no GPU is used.
Root-cause analysis was done on Node.js 24 (V8 13.6), and the key conclusions were re-checked on Chrome 154 (V8 15.4).

- Paper: (to be added after publication; written in Korean)

The benchmark executables themselves (`llama-bench`, `test-backend-ops`) are llama.cpp's; the scripts in this repository build,
run and record them under controlled conditions. The end-to-end measurement program (`e2e/e2e.cpp`) and the wasm instruction
counting tool (`scripts/logexec-*`) were written for this study.

> **Language note.** This README is available in English and Korean. The detailed analysis ([`RESULTS.md`](RESULTS.md)),
> the data dictionary ([`docs/SCHEMA.md`](docs/SCHEMA.md)), code comments and script messages are in Korean.
> Numbers, table headers and CSV column names are language-neutral.

## Quick start

**To read the results** (no measurement): the full analysis is in `RESULTS.md`, the numbers are in `data/*.csv`
(suggested order: this README -> `docs/SCHEMA.md` -> `RESULTS.md`).

**To reproduce the measurements**: Linux x86-64, git, cmake, gcc, python3, curl, about 15 GB of disk (12 GB models + 1 GB builds).
The original machine was an Intel i7-14700F on Ubuntu 24.04 ([`env/system-info.txt`](env/system-info.txt)). Chrome measurements
additionally need Chrome for Testing 154.0.8037.57 and `npm ci` in `browser/` (puppeteer-core 25.12.0).

```bash
git clone https://github.com/Luca388/llamacpp-wasm-gap && cd llamacpp-wasm-gap
scripts/setup-llama.sh                   # fetch the llama.cpp submodule (commit 4cbe8b070) and apply the measurement patch
# Emscripten 6.0.9 (ships Node 24.19.0). Default location ~/emsdk; set EMSDK=<path> otherwise
git clone https://github.com/emscripten-core/emsdk ~/emsdk
~/emsdk/emsdk install 6.0.9 && ~/emsdk/emsdk activate 6.0.9 && source ~/emsdk/emsdk_env.sh
scripts/build-all.sh                     # the builds used for measurement (created under llama.cpp/build-*)
scripts/get-models.sh && scripts/make-pure-quants.sh   # download models, verify SHA-256
scripts/model-bench.sh                   # main measurement: native vs wasm, 8 threads (~50 min on i7-14700F; ONLY='smollm2-135m' for a subset)
scripts/compare-gap.py                   # print your native/wasm gap next to this repository's numbers
```

On a different CPU the absolute throughput (tok/s) will differ; what you should compare is the gap (native-pool / wasm ratio).
The scripts pin work to the eight physical P-cores of the i7-14700F (`0,2,4,…,14`). **On another CPU, set `PCORES`
to eight distinct physical cores** (for example `PCORES=0,1,2,3,4,5,6,7` on a CPU with 8+ cores and SMT off; check with `lscpu -e`).

Models and results are stored under `~/wasm-study/` (`models/`, `results/`); change it with `WASM_STUDY=<path>`.
The full order of all other measurements and their conditions is in [Reproduce](#reproduce) below.

### Versions used for measurement

| Item | Version | How it is pinned |
|---|---|---|
| llama.cpp | commit `4cbe8b070` + `patches/` | git submodule (`scripts/setup-llama.sh`) |
| 5 models | Hugging Face revision commits | `scripts/get-models.sh` pins revisions and verifies SHA-256 (`models.sha256`) |
| Emscripten | 6.0.9 (clang 24.0.0git, ships Node 24.19.0) | checked by build scripts |
| Node.js (runs wasm) | 24.19.0 (V8 13.6) | checked by measurement scripts |
| gcc (native) | 13.3.0 (Ubuntu 24.04 default) | checked by build scripts |
| Chrome | Chrome for Testing 154.0.8037.57 (V8 15.4) | checked by Chrome measurement scripts |
| puppeteer-core | 25.12.0 | `browser/package-lock.json`. The version used was not recorded; pinned to the release that targets Chrome 154.0.8037.57 |
| cmake | 3.28.3 | not checked (`env/system-info.txt`) |

Build and measurement scripts check these versions on start and only warn on a mismatch; set `STRICT=1` to stop instead.
The version list and checks live in `scripts/env.sh`. Measurement is Linux x86-64 only (`taskset` core pinning, SMT and power state from `/sys`).

## Where the numbers are

Numbers are not copied into several places; this README contains no results.

| What | Where |
|---|---|
| Full results and analysis (source of truth for numbers) | [`RESULTS.md`](RESULTS.md) |
| Processed data | `data/*.csv`, columns described in [`docs/SCHEMA.md`](docs/SCHEMA.md) |
| Raw measurements | `data/raw/` (for runs that kept no raw files, the terminal output is in `data/raw/session-logs/`) |

When a number changes, update the CSV first, then RESULTS.md.

## Layout

```
llama.cpp/    llama.cpp submodule (pinned to 4cbe8b070; patched by scripts/setup-llama.sh)
RESULTS.md    results and analysis (source of truth for numbers)
data/         processed CSVs and raw measurements (raw/)
docs/
  SCHEMA.md   description of each CSV and raw folder
scripts/      measurement, build and analysis scripts
e2e/          end-to-end measurement (e2e.cpp, driver, summary, numerical checks)
browser/      Chrome measurement (web builds, pages, puppeteer driver)
tools/        GGUF inspection, memory bandwidth
patches/      changes to llama.cpp
env/          measurement environment
logs/         early batch run logs
models.sha256 SHA-256 of the 14 GGUF files used
```

## Data files

| File | Rows | Content (RESULTS section) |
|---|---|---|
| `data/model_bench.csv` | 78 | model throughput, native-omp / native-pool / wasm (§1–2) |
| `data/thread_scaling.csv` | 48 | 1/2/4/8-thread scaling (§5) |
| `data/jit_tiers.csv` | 24 | throughput per V8 JIT tier (§4) |
| `data/simd_8t.csv` | 26 | wasm SIMD kernels on/off, real models, 8 threads (§3-2) |
| `data/microbench_mulmat.csv` | 2668 | matrix-multiply microbenchmark (§3-1) |
| `data/kernel_opcodes.csv` | 25 | static instruction mix per kernel (§6) |
| `data/kernel_vs_performance.csv` | 24 | kernel instruction mix x microbenchmark speed (§3-1, §6) |
| `data/opcode_measured.csv` | 64 | executed instruction mix, instrumented (upper-bound estimate) (§6) |
| `data/logexec-regions-*.csv`, `data/logexec-raw*/` | — | instrumented block tables and raw execution counts (§6) |
| `data/hot_functions.csv` | 75 | V8 `--prof` time share per function (§6) |
| `data/gguf_composition.csv` | 74 | actual quantization mix of the released model files (§2) |
| `data/e2e_summary.csv`, `data/e2e_warmup.csv` | 20, 16 | end-to-end time per phase, JIT warm-up diagnosis (§8) |
| `data/decode_depth.csv` | 16 | decode at context depth 0 / 480 (§8-3) |
| `data/wasm32_vs_64.csv` | 13 | wasm64 / wasm32 / native-pool (§9) |
| `data/numerics_check.csv` | 12 | native / wasm64 / wasm32 numerical agreement (§10) |
| `data/chrome_vs_node.csv` | 16 | Node vs Chrome steady-state throughput (§11) |
| `data/e2e_chrome_summary.csv`, `data/e2e_chrome_warmup.csv` | 20, 20 | Chrome end-to-end, warm-up diagnosis (§12) |
| `data/chrome_validation.csv`, `data/chrome_numerics.csv` | 26, 4 | minimal Chrome cross-check (§13) |
| `data/repack.csv` | 13 | native repack GEMM on/off (§14) |
| `data/kv_depth.csv` | 64 | KV cache f16/f32 x flash attention x depth (§15) |
| `data/residual.csv` | 14 | native built with clang, native without AVX-VNNI (§16) |
| `data/simd-8t-raw/`, `data/raw/` | — | raw measurements (per-folder notes in `docs/SCHEMA.md`) |

```python
import pandas as pd
df = pd.read_csv('data/model_bench.csv')
# 'Q4_K_M(배포판)' = the Q4_K_M file as released on Hugging Face (mixed quantization)
p = df[df.quant == 'Q4_K_M(배포판)'].pivot_table(index=['model', 'test'], columns='build', values='tok_per_sec')
p['gap'] = p['native-pool'] / p['wasm']   # the baseline is native-pool
```

Notes:
- The baseline is `build == 'native-pool'` (the same ggml thread pool as wasm). `native-omp` (OpenMP) is for reference only.
- In `microbench_mulmat.csv`, use only rows with `valid == 'yes'`.

## Measurement conditions

Intel i7-14700F, Ubuntu 24.04, gcc 13.3.0, Emscripten 6.0.9, Node 24.19.0, llama.cpp `4cbe8b070` (details: [env/system-info.txt](env/system-info.txt)).

- Pinned to the 8 physical P-cores (`taskset -c 0,2,4,6,8,10,12,14`), SMT off
- Other processes run only on the E-cores (16–27) during measurement (decode uses a spin barrier, so any other work on the P-cores inflates variance)
- mmap off (`-lm none`) so native and wasm load models the same way; 10 repetitions
- Values are for the sustained power-limit state (PL1 65 W). The first run after idle hits the turbo window and is discarded or re-measured (RESULTS §1, "측정 신뢰성과 한계" / reliability and limitations)

## Scripts

| Script | Purpose | Output |
|---|---|---|
| `scripts/setup-llama.sh` | fetch the llama.cpp submodule and apply the measurement patch (idempotent) | |
| `scripts/build-all.sh` | reproduce the builds used (native, wasm, wasm32, …) | `build-*` |
| `scripts/get-models.sh`, `make-pure-quants.sh` | download models (pinned revisions), create 9 single-type `--pure` quantizations of Llama-3.2-1B, verify SHA-256 | models |
| `scripts/compare-gap.py` | compare the native-pool / wasm gap of your model-bench run with `data/raw/model-bench` | table (stdout) |
| `scripts/env.sh` | versions used, tool lookup (Node, wasm-objdump, wasm-opt), Linux check, version check | |
| `scripts/bench-lib.sh` | shared helpers (result completeness check, condition fingerprint `.meta`, condition log) | |
| `scripts/model-bench.sh` | native/wasm model throughput; supports `ORDER=interleaved`, `SEL='wasm wasm32'`, `ONLY=` | `model_bench.csv`, `wasm32_vs_64.csv` |
| `scripts/thread-sweep.sh` | 1/2/4/8 threads | `thread_scaling.csv` |
| `scripts/jit-bench.sh` | three V8 JIT tiers | `jit_tiers.csv` |
| `scripts/simd-8t.sh` | 8-thread run of the build without wasm SIMD kernels | `simd_8t.csv` |
| `scripts/run-all.sh` | thread, model and JIT measurements in sequence | |
| `scripts/repack-bench.sh` | native repack on/off | `repack.csv` |
| `scripts/build-residual.sh`, `residual-bench.sh` | native built with clang and native without AVX-VNNI: builds and measurement (RESULTS §16) | `residual.csv` |
| `scripts/build-kvf32-bench.sh`, `kv-depth.sh` | llama-bench build accepting f32 KV; KV type x flash attention x depth | `kv_depth.csv` |
| `scripts/logexec-instrument.sh`, `logexec-patch-js.py`, `logexec-regions.py` | turn a build into an instruction-counting build; block tables | `*-inst.js/.wasm`, tables |
| `scripts/logexec-join.py`, `logexec-analyze.py` | block tables + execution counts -> instruction mix | `opcode_measured.csv` |
| `scripts/logexec-skip-bound.py` | upper bound of over-counting | `raw/logexec-bound/` |
| `scripts/opcode-run.sh`, `prof-to-weights.py`, `opcode-hist.py` | V8 `--prof` time profile | `hot_functions.csv` |
| `e2e/build-e2e.sh`, `run-e2e.py`, `summarize-e2e.py` | end-to-end measurement (fresh process, rotated order, condition log) | `e2e_*.csv` |
| `e2e/verify-numerics.py`, `compare-tokens.py` | native vs wasm numerical agreement (greedy, teacher forcing) | `numerics_check.csv` |
| `browser/` | Chrome steady state, end-to-end and cross-check (usage in `browser/README.md`) | `chrome_*.csv`, `e2e_chrome_*.csv` |
| `tools/gguf_types.py`, `gguf_dims.py` | actual GGUF quantization mix / tensor shapes | `gguf_composition.csv` |
| `tools/membw.c` | memory read bandwidth | `raw/session-logs/06` |

Paths and options are set through environment variables:

| Variable | Default | Purpose |
|---|---|---|
| `LLAMA_CPP` | `llama.cpp/` (submodule) | llama.cpp source and builds (`build-*`); set to use another checkout |
| `PCORES` | `0,2,4,6,8,10,12,14` | cores to pin to (comma-separated); N threads use the first N |
| `WASM_STUDY` | `~/wasm-study` | models (`models/`), results (`results/`), e2e binaries |
| `EMSDK` | `~/emsdk` | Emscripten (builds; emsdk's clang, Node, wasm-opt) |
| `NODE_BIN` | emsdk's Node 24.19.0, else `EMSDK_NODE`, else `node` on PATH | runs wasm |
| `OBJDUMP` | `~/wabt/bin/wasm-objdump`, else PATH | instruction counting, profiling (wabt) |
| `WASM_OPT` | emsdk's `wasm-opt`, else PATH | instruction counting |
| `STRICT` | `0` | `1` stops when a tool version differs from the one used for measurement |

## Reproduce

Run the commands below from the repository root.
Results are written to `$WASM_STUDY/results/<measurement>/` as raw files (llama-bench CSV, `.meta`, `conditions.log`);
`data/raw/` in this repository holds the raw files collected the same way for the paper.

```bash
# 1) llama.cpp submodule + patch (commit 4cbe8b070)
scripts/setup-llama.sh

# 2) emsdk 6.0.9 (ships Node 24.19.0)
git clone https://github.com/emscripten-core/emsdk ~/emsdk
~/emsdk/emsdk install 6.0.9 && ~/emsdk/emsdk activate 6.0.9 && source ~/emsdk/emsdk_env.sh

# 3) builds, models
scripts/build-all.sh
scripts/get-models.sh && scripts/make-pure-quants.sh

# 4) steady-state measurements (SMT off: echo off | sudo tee /sys/devices/system/cpu/smt/control)
scripts/model-bench.sh
scripts/thread-sweep.sh
scripts/jit-bench.sh
scripts/simd-8t.sh
ORDER=interleaved SEL='wasm wasm32' OUTDIR=~/wasm-study/results/wasm32 scripts/model-bench.sh
scripts/repack-bench.sh
scripts/build-kvf32-bench.sh && scripts/kv-depth.sh
scripts/build-residual.sh && scripts/residual-bench.sh     # §16: clang native, native without AVX-VNNI

# 5) end-to-end, numerical checks
e2e/build-e2e.sh
e2e/run-e2e.py && e2e/summarize-e2e.py ~/wasm-study/results/e2e
e2e/verify-numerics.py
```

Patch to llama.cpp:
- `tests/test-backend-ops.cpp` — adds a `-t N` option (to set the thread count under wasm)
- `tools/CMakeLists.txt` — includes `llama-bench` in Emscripten builds

Required options for the wasm build:

```
-DEMSCRIPTEN_SYSTEM_PROCESSOR=wasm   # without it the wasm SIMD kernels are left out of the build
-sSTACK_SIZE=8388608                 # the default 64 KB overflows while loading a model
-sNODERAWFS=1                        # access to model files (Node)
-pthread -sPTHREAD_POOL_SIZE=16      # multithreading
```

Measurement scripts write to a temporary file and commit a result only when both the prefill and decode rows are present.
Next to each CSV they keep a condition fingerprint `<csv>.meta` (arguments, launcher and Node version, SHA-256 of binaries,
libraries and model, CPU / power / SMT state, environment variables) and reuse an existing result only if the fingerprint matches.

## Using the instruction counter on other wasm programs

It works for any program built with Emscripten.

```bash
scripts/logexec-instrument.sh <build bin dir> <name>     # build with --profiling-funcs to keep function names
LOGEXEC_OUT=counts.csv node <bin>/<name>-inst.js <args...>
python3 scripts/logexec-join.py <bin>/<name>-inst-regions.csv counts.csv
python3 scripts/logexec-skip-bound.py <bin>/<name>-inst-disasm.txt <log function index> counts.csv   # over-counting upper bound
```

- `--log-execution` only instruments function entries and loop headers, so instructions skipped inside a loop are still counted: the result is an upper bound.
- pthread builds work (per-thread counters, summed at exit). The instruction count of thread wait loops depends on timing, so run it alone and repeat.

## If you are new to wasm benchmarking

1. **Check that both sides use the same thread count** — some tools hard-code one thread under wasm.
2. **Environment variables do not reach wasm** — Emscripten programs cannot read host environment variables; pass settings as arguments.
3. **On a crash, rebuild with `-sASSERTIONS=2 -g2`** — a plain build only says `memory access out of bounds`. It is often a stack overflow.
4. **Check that the SIMD kernels are actually in the build** — look for `arch/wasm/quants.c` in `build.ninja`.
5. **Pin cores, turn SMT off, and discard the first run after idle.**

For limitations and the scope of interpretation, see "측정 신뢰성과 한계" (reliability and limitations) in RESULTS.md.

## Citation

(to be added after publication)

## License

[MIT](LICENSE), covering the measurement scripts, tools and the measured values in `data/`.
The llama.cpp submodule is under llama.cpp's license (MIT), and the models fetched by `scripts/get-models.sh` are under their own licenses (not included in this repository).
