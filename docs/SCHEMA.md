# CSV 스키마

모든 CSV 는 UTF-8, 헤더 1행. 처리량 단위는 tokens/sec (클수록 빠름).

---

## model_bench.csv  (78행) — 실제 모델 성능

Native 와 Wasm 의 추론 성능 비교. 주 결과.

| 컬럼 | 설명 |
|---|---|
| experiment | 항상 `model_bench` |
| build | `native-omp` / `native-pool` / `wasm` (아래 빌드 설명 참고) |
| runtime | `native` 또는 `node24-v8` |
| model | 모델 이름 |
| quant | 양자화. `Q4_K_M(배포판)` 은 혼합, 나머지는 `--pure` 로 만든 단일 타입 |
| threads | 스레드 수 (전부 8) |
| test | `pp` = prefill(프롬프트 처리), `tg` = decode(토큰 생성) |
| n_tokens | pp 면 프롬프트 길이(512), tg 면 생성 길이(128) |
| **tok_per_sec** | **평균 처리량. 주 측정값** |
| stddev | 표준편차 |
| cv_pct | 변동계수 = stddev/avg*100. **3% 넘으면 해석 주의** |
| reps | 반복 횟수 (10) |
| model_size_mb, n_params_m | 모델 크기, 파라미터 수(백만) |
| source_file | 원본 파일명 |

분석 예: `build` 별로 피벗해서 native/wasm 비율을 구하면 격차가 나온다.

값은 전력 제한(PL1 65 W) 지속 상태 기준이다. 배치 첫 항목 `native-omp pure1b-Q4_0 pp` 는
28 s 제한 창을 걸쳐 실행되어 cv 18.3% 이며, 원인이 확인된 이상치다 (RESULTS.md 1절).

**기준선은 `native-pool` 을 쓸 것.** `native-omp` (OpenMP, 기본 설정) 는 libgomp 의 passive 대기 정책
때문에 decode 스레드 확장이 t=4 에서 포화되어 작은 모델에서 유독 느리고, prefill 이 실행 간 최대 21% 흔들린다.
`OMP_WAIT_POLICY=active` 를 주면 native-pool 과 같아진다 (RESULTS.md 1절).
omp 기준으로 격차를 계산하면 "모델이 커질수록 decode 격차가 커진다" 는 가짜 추세가 생긴다.

---

## thread_scaling.csv  (48행) — 스레드 확장성

`model_bench.csv` 와 같은 스키마. 차이점:
- `threads` 가 1, 2, 4, 8
- `reps` = 10, pp512 / tg128
- **하이퍼스레딩 비활성화 상태에서 측정** (`echo off > /sys/devices/system/cpu/smt/control`)

분석 예: 병렬 효율 = (t스레드 처리량 / 1스레드 처리량) / t

---

## jit_tiers.csv  (24행) — JIT 컴파일 티어 영향

`model_bench.csv` 스키마 + `jit_tier` 컬럼.

| jit_tier | V8 플래그 | 의미 |
|---|---|---|
| `tiered(기본)` | (없음) | Liftoff 로 시작해 TurboFan 으로 교체 |
| `liftoff만(기본컴파일러)` | `--liftoff-only` | 최적화 컴파일러 금지 |
| `turbofan만(최적화)` | `--no-liftoff` | 기본 컴파일러 금지 |

분석 예: `turbofan만 / liftoff만` = JIT 최적화가 주는 이득

---

## microbench_mulmat.csv  (2668행) — 행렬곱 단위 성능

`test-backend-ops perf -o MUL_MAT` 결과. 모델 없이 행렬곱만 측정.

| 컬럼 | 설명 |
|---|---|
| build | `native-omp` / `native-pool` / `wasm-generic` / `wasm-simd` / `wasm-mt` |
| threads | 스레드 수 |
| **valid** | **`no` 인 행은 쓰지 말 것** (사유는 `note` 컬럼) |
| type_a | 가중치 양자화 타입 (q4_K, iq4_xs, f16 ...) |
| type_b | 활성값 타입 (보통 f32) |
| m, n, k | 행렬 크기. `n=1` 이면 decode 형태, `n>=8` 이면 prefill 형태 |
| test | `tg(decode)` / `pp(prefill)` — n 으로부터 파생 |
| runs, us_per_run, mflop_per_run | 반복 횟수, 1회 소요시간, 연산량 |
| **gflops** | **처리량. 주 측정값** |
| note | valid=no 인 사유 |
| case | 원본 테스트 케이스 문자열 |

`wasm-generic` vs `wasm-simd` 비교 = SIMD 커널 활성화 효과 (둘 다 1스레드)

---

## kernel_opcodes.csv  (25행) — 커널별 정적 명령어 구성

wasm 바이너리를 디스어셈블해 행렬곱 커널 함수의 명령어를 센 값.
**정적 카운트이므로 가중치 추정과 무관하다.**

| 컬럼 | 설명 |
|---|---|
| kernel | 함수 이름 |
| quant | 해당 양자화 타입 |
| **wasm_simd_kernel** | `yes` = 손으로 작성한 wasm SIMD 커널 존재, `no` = 범용 C 코드 |
| total_insns | 함수의 총 명령어 수 |
| **simd_pct** | **SIMD 명령어 비중** |
| simd, local, int, mem, ctrl, float, call, other | 분류별 개수 |

`wasm_simd_kernel=no` 인 커널도 `-msimd128` 자동 벡터화로 SIMD 명령이 생길 수 있다 (예: tq2_0 63.1%, iq2_s 50.5%). iq4_xs 처럼 0 인 것도 있다.

---

## hot_functions.csv  (75행) — 함수별 실행 시간 점유

V8 `--prof` 샘플링 프로파일러 결과. **시간 기준**이다 (명령어 수 기준은 `opcode_measured.csv`).
조건: 8스레드, pp512/tg128, reps 3, `build-wasm-prof`, **SMT 켜진 상태** (다른 표와 조건 다름).
V8 가 같은 함수를 `*` 유무로 두 줄에 나누는 것은 합산했다. 작은 모델(SmolLM2)은 스레드 대기
(`ggml_graph_compute_thread`)가 시간의 절반을 차지한다.

| 컬럼 | 설명 |
|---|---|
| model | 측정 모델 |
| function | wasm 함수 이름 |
| ticks | 샘플 수 |
| time_pct | 시간 점유 비율 |

---

## gguf_composition.csv  (74행) — 모델 파일의 실제 양자화 구성

**GGUF 파일 이름과 내용물이 다르다는 것을 보여주는 데이터.**

| 컬럼 | 설명 |
|---|---|
| file | GGUF 파일명 |
| tensor_type | 실제 텐서 타입 |
| n_tensors, n_params_m | 텐서 개수, 파라미터 수(백만) |
| share_pct | 파라미터 기준 비중 |
| row_lengths | 해당 타입 텐서의 행 길이 |
| **all_div_256** | **행 길이가 전부 256의 배수인가** (K-quant 사용 가능 조건) |

예: `qwen2.5-0.5b-Q4_K_M.gguf` 에서 Q4_K 비중은 10.6% 뿐이다.
원인은 은닉 차원 896 이 256 으로 나눠떨어지지 않아 K-quant 를 쓸 수 없기 때문.

---

## 빌드 구분

| build | 설명 | 왜 필요한가 |
|---|---|---|
| `native-omp` | 네이티브, AVX2, OpenMP | llama.cpp 기본 빌드. 네이티브 최고 성능 |
| `native-pool` | 네이티브, AVX2, 자체 스레드풀 | **wasm 과 스레드 관리 방식을 맞춘 공정 비교군** |
| `wasm-generic` | wasm, SIMD 커널 비활성 | llama.cpp 공식 wasm 설정 그대로 (버그 상태) |
| `wasm-simd` | wasm, SIMD 커널 활성 | 버그 수정본 |
| `wasm` / `wasm-mt` | wasm + SIMD + pthread | 모델 측정용 |

`native-omp` 만 기준으로 삼으면 wasm 확장성이 과대평가된다 (RESULTS.md 5절 참고).

---

## kernel_vs_performance.csv  (24행) — 커널 구성과 성능의 관계

`kernel_opcodes.csv` 의 정적 명령어 구성과 `microbench_mulmat.csv` 의 성능을 조인한 표.

| 컬럼 | 설명 |
|---|---|
| quant | 양자화 타입 |
| **wasm_simd_kernel** | 손으로 작성한 wasm SIMD 커널 존재 여부 |
| kernel_insns, kernel_simd, kernel_simd_pct | 커널의 명령어 수, SIMD 수, 비중 |
| native_gflops_tg / wasm_gflops_tg / **gap_tg** | decode 형태(n=1) 성능과 격차 |
| native_gflops_pp / wasm_gflops_pp / gap_pp | prefill 형태 성능과 격차. 마이크로벤치에서 가장 큰 배치인 n=8 케이스 하나 |
| simd_fix_speedup_tg / _pp | SIMD 커널 활성화로 얻은 배율 (wasm-simd / wasm-generic). tg 는 n=1, pp 는 n=8 케이스 |

`native_*` 는 native-omp 1스레드 두 실행(`native-1t-mulmat.txt`, `native-omp-t1-mulmat.txt`)의 평균, `wasm_*` 는 `wasm-simd-mulmat.txt` 값이다.
prefill 을 n=2\~8 다섯 케이스 평균으로 바꾸면 값이 달라진다. SIMD 배율은 조금 (예: q8_0 3.89 -> 3.80), IQ 계열 gap_pp 는 크게 (native 가 n=8 에서만 빨라지므로 예: iq4_xs 24.6 -> 15.2) 작아진다.

핵심 결과:
- `kernel_simd_pct` 와 `gap_tg` 의 상관계수는 **+0.02** — 커널별 정적 SIMD 비중만으로는 격차를 예측하지 못한다 (서로 다른 커널 간 비교이며, 자동 벡터화를 켜고 끈 통제 실험은 아님)
- `wasm_simd_kernel` 로 나누면 평균 격차가 **3.8x vs 10.9x** 로 갈린다

---

## simd_8t.csv  (26행) — SIMD 커널 켬/끔, 실제 모델, 8스레드

`build-wasm-generic-bench` (SIMD 커널 미포함, `GGML_CPU_GENERIC`) 와 `build-wasm-bench` (포함) 를
같은 조건(8스레드, SMT off, reps=10, pp512/tg128)으로 비교.

| 컬럼 | 설명 |
|---|---|
| wasm_simd_kernel | `yes` / `no` / `mixed`(배포판 혼합 양자화) |
| simd_off_tok_per_sec, simd_on_tok_per_sec | 커널 끔 / 켬 처리량 |
| **simd_gain** | on / off 배율 |

핵심: 커널 있음 7종은 prefill 1.11\~4.46x, decode 1.14\~4.02x. 커널 없음 2종은 1.03\~1.08x (대조군).
`Q6_K` 는 커널이 있어도 1.11\~1.14x 로 사실상 효과가 없다. 원본은 `data/simd-8t-raw/`.

---

## opcode_measured.csv  (64행) — 실행된 명령어 분포 (계측 실측)

`wasm-opt --log-execution` 으로 함수 진입과 loop 머리에 카운터를 심어 실행 횟수를 세고, 영역(기록 지점부터 그 블록의 end 까지)의 명령 구성을 곱한 값.
영역 안에서 건너뛴 명령까지 세는 상한 추정이다 (과대계상 상한: 주요 실행 0.4\~2.2%, `raw/logexec-bound/bound.txt`).

| 컬럼 | 설명 |
|---|---|
| model, quant | Llama-3.2-1B 순수 Q4_K / IQ4_XS, SmolLM2 배포판, `Q4_K(pure, SIMD 커널 제외)` (build-wasm-generic-bench) |
| threads | 8 (주 결과) 또는 1 (대조군) |
| role | `주 결과` / `대조군(동기화 비용 분리)` / `대조군(SIMD 커널 제외, 동일 양자화)` |
| n_prompt, n_gen | pp128 + tg32 (SmolLM2 는 pp256 + tg64) |
| total_insns | 총 실행 명령어 수 |
| category, share_pct, insns | 대분류와 비중·개수 (LOCAL / INT / SIMD / MEM / CTRL / FLOAT / CALL / OTHER). `insns` 는 계측 원본의 정수 합계 |
| pp_tok_per_sec, tg_tok_per_sec | **계측 없는** 처리량 (pp512/tg128, 계측 실행과 토큰 수가 다름). 8스레드 주 결과는 `model_bench.csv` 의 wasm 값, 8스레드 SIMD 커널 제외는 `simd_8t.csv` 의 `simd_off` 값. 1스레드 행의 값은 원본 파일이 남아 있지 않아 인용하지 않는다 |

대분류: SIMD = `v128.*` `i8x16.*` … `f64x2.*` 전부, MEM = load/store/`memory.*`, LOCAL = `local.*` `global.*`,
CTRL = `block` `loop` `if` `br*` `select` `end` 등, INT/FLOAT = 나머지 정수/실수 연산.

주의: 8스레드 값에는 스레드 대기 루프의 명령어가 포함되고 그 양은 실행마다 달라질 수 있다 (1회 단독 측정).
연산 커널 부분은 결정적이다 (SIMD 명령어 수가 1스레드와 0.009% 차이).

## logexec-regions-8t.csv / -1t.csv — 계측 블록별 명령어 구성표

| 컬럼 | 설명 |
|---|---|
| block_id | 로깅 지점 번호 (`logexec-raw*` 의 block_id 와 대응) |
| function | 소속 함수 |
| LOCAL … OTHER, total | 그 블록이 한 번 실행될 때의 대분류별 명령어 수 |

`8t` 는 `build-wasm-prof`(pthread), `1t` 는 `build-wasm-inst`(단일 스레드) 계측본 기준. 블록 번호가 다르므로 짝을 맞출 것.
`logexec-regions-generic.csv` 는 SIMD 커널을 뺀 빌드의 계측본 구성표이고, 짝이 되는 실행 횟수 원본은 `logexec-raw-generic/pure-llama1b-Q4_K-{8t,1t}.csv` 다 (RESULTS 6절 "SIMD 커널만 제외").
`python3 scripts/logexec-join.py data/logexec-regions-8t.csv data/logexec-raw-8t/pure-llama1b-Q4_K.csv` 로
`opcode_measured.csv` 값이 그대로 재현된다.

---

## e2e_summary.csv  (20행) — 엔드투엔드 단계별 시간

`e2e/summarize-e2e.py` 가 `raw/e2e/raw.jsonl` 에서 만든다. 행 = 모델 x 구성 (20행), 값은 reps 10 의 중앙값, `<지표>_cv` 는 변동계수(%).
시간 단위는 ms (따로 적은 것 제외). 비어 있는 칸은 그 구성에 해당 없음 (native 의 js_* 등).

| 컬럼 | 뜻 |
|---|---|
| `model`, `build` | 모델, 구성 (`native-pool-mmap`, `native-pool-nommap`, `wasm`, `wasm-eager-turbofan`, `wasm32`) |
| `n` | 유효 실행 수 (워밍업 제외) |
| `n_prompt` | 프롬프트 토큰 수 (같은 텍스트라도 토크나이저마다 다름) |
| `startup` | 실행 -> `main()` 진입. wasm 은 node 부팅 + 컴파일·인스턴스화 + 워커 풀 적재 |
| `proc_exec`, `node_boot`, `glue_eval`, `worker_new`, `pre_inst`, `wasm_inst`, `pool_load`, `to_main` | wasm 만: 시작 시간을 빠짐없이 나눈 구간 (합 = `startup`). 순서대로 실행 -> node 시작, node 부팅, 글루 평가, 워커 16개 생성, 인스턴스화 전(`.wasm` 읽기 포함), `WebAssembly.instantiate`, 워커 풀 적재, main 진입 |
| `wasm_read` | wasm 만: `.wasm` 파일 읽기 (`pre_inst` 안에 포함) |
| `js_boot` | wasm 만: 실행 -> JS 시작 (= `proc_exec` + `node_boot`, 이전 형식 호환) |
| `model_load`, `tokenize`, `ctx_init` | 모델 적재, 토큰화, 컨텍스트 + 스레드풀 생성 |
| `prefill`, `first_sample` | 프롬프트 처리, 첫 토큰 샘플링 |
| `ttft` | 실행 -> 첫 토큰 (= startup + main 안의 첫 토큰까지) |
| `prefill_tps` | 프롬프트 토큰 / prefill 초 |
| `dec_first` | 첫 decode 토큰 시간 |
| `dec_steady_tps` | 마지막 64 토큰 decode 평균의 역수 (컨텍스트 \~510\~620 토큰) |
| `sample_ms`, `sample_pct` | 토큰당 샘플링 시간, 생성 구간(decode+샘플링)에서 샘플링 비율 % |
| `total` | 실행 -> 프로세스 종료 (128 토큰 생성 포함) |

## e2e_warmup.csv  (16행) — JIT 워밍업 진단

같은 형식. 한 프로세스에서 prefill 을 5번 반복 (`PREFILL_REPS=5`, reps 3, 생성 64 토큰).
`pf1`\~`pf5` = i 번째 prefill 의 tok/s. 이 파일의 `ttft`, `prefill` 은 반복을 포함하므로 쓰지 않는다.
구성에 `wasm-liftoff-only` (`--liftoff-only`) 가 추가된다.

## decode_depth.csv  (16행) — decode 와 컨텍스트 길이

`llama-bench -p 0 -n 128 -d 0,480 -t 8 -r 10 -lm none`. `n_depth` = decode 전에 KV 캐시에 채운 토큰 수.
`tok_per_sec`, `stddev` = llama-bench 의 `avg_ts`, `stddev_ts`. 원본은 `raw/decode-depth/`.
prefill 없이 tg 만 재서 전력 상태가 `model_bench.csv` 와 다르다. 같은 파일 안의 depth 비교에만 쓴다.

## wasm32_vs_64.csv  (13행) — memory64 의 비용

`ORDER=interleaved SEL='wasm wasm32' model-bench.sh` 결과. 모델 13종 (pure 9종 + 배포판 4종), 8스레드, reps 10.
`native_pool_*` 은 `model_bench.csv` 의 native-pool 값 (같은 조건의 다른 실행).
`wasm64_*`, `wasm32_*` = tok/s, `wasm32_gain_*_pct` = wasm32 / wasm64 - 1 (%), `gap64_*`, `gap32_*` = native / wasm.
`*_pp` = prefill 512, `*_tg` = decode 128. 원본은 `raw/wasm32/`, decode depth 0 / 480 은 `raw/wasm32-depth/`.

## repack.csv  (13행) — native repack GEMM 켬/끔

`scripts/repack-bench.sh` 결과 (8스레드, pp512/tg128, reps 10, 모델마다 순서를 바꿔 번갈아 측정). 원본 `raw/repack/`.
`native_repack_*` = `build-cpu-pool`, `native_norepack_*` = `build-cpu-pool-norepack` (`-DGGML_CPU_REPACK=OFF`), `wasm_*` = `model_bench.csv` 의 wasm.
`repack_gain_*` = repack 켬 / 끔, `gap_repack_*`, `gap_norepack_*` = native / wasm. `*_pp` prefill, `*_tg` decode.

## kv_depth.csv  (64행) — KV 캐시 타입 x flash attention x 컨텍스트 깊이

`scripts/kv-depth.sh` 결과. `llama-bench -p 0 -n 128 -d 0,480 -r 10 -lm none -ctk/-ctv <kv_type> -fa <flash_attn>`, 8스레드.
바이너리는 `scripts/build-kvf32-bench.sh` 로 만든 것 (llama-bench 에 f32 KV 만 추가, 라이브러리는 측정 빌드 그대로). 원본 `raw/kv-depth/`.
| 컬럼 | 뜻 |
|---|---|
| model, build | 배포판 Q4_K_M 4종, `native-pool` / `wasm` |
| kv_type | `f16` (기본) / `f32` |
| flash_attn | `on` / `off`. `on` 은 기본값 `auto` 로 잰 8-3절 값과 Llama-3.2-1B 에서 1% 이내로 같다 |
| n_depth | decode 전에 KV 캐시에 채운 토큰 수 (0 / 480) |
| tok_per_sec, stddev | decode 128 토큰 tok/s 와 표준편차 |

## residual.csv  (14행) — 남는 격차의 후보: 컴파일러·AVX-VNNI (RESULTS 16절)

| 열 | 뜻 |
|---|---|
| model, quant, test | 모델, 양자화(배포판 또는 pure), pp/tg |
| native_gcc(_sd) | 기준 native-pool (gcc 13.3) tok/s 와 표준편차 |
| native_clang(_sd) | 컴파일러만 Emscripten clang 24 로 바꾼 native |
| native_novnni(_sd) | gcc + `-mno-avxvnni` (AVX2 유지) |
| clang_over_gcc, novnni_over_gcc | 기준 대비 배율 (1 보다 크면 빨라짐) |
| wasm | 같은 모델의 wasm tok/s (`model_bench.csv`) |
| gap_gcc, gap_clang, gap_novnni | 각 native 대비 wasm 격차 |

원본: `raw/residual/` (llama-bench CSV + `.meta`, `conditions.log`, VNNI 끄는 컴파일러 래퍼). 생성: `scripts/residual-bench.sh`.

## numerics_check.csv  (12행) — 계산 결과 검증

`e2e/verify-numerics.py`. 모델 4종 x 빌드 3종 (`native`, `wasm64`, `wasm32`), 기준은 native.

| 컬럼 | 뜻 |
|---|---|
| `deterministic` | greedy 128 토큰을 두 번 생성해 같은가 |
| `greedy_same_prefix` | greedy 생성이 native 와 처음부터 같은 토큰 수 |
| `forced_top1_agree` | native 의 greedy 토큰열을 강제로 넣었을 때 단계마다 1위 토큰이 native 와 같은 비율 (%) |
| `forced_mismatch_steps` | 1위가 다른 단계 번호 |
| `native_margin_at_mismatch` | 그 단계에서 native 의 1위 - 2위 logit 차 |
| `native_margin_median_all` | 전 단계 native 1위 - 2위 logit 차의 중앙값 (비교 기준) |
| `forced_logit_absdiff_mean`, `_max` | 강제 토큰의 logit 차 (native 대비) 평균, 최대 |

## raw/ — 측정 원본

정리된 CSV 들의 출처. 분석은 정리된 CSV 로 충분하고, 실행 시각·CPU 정보·llama-bench 전체 컬럼이 필요할 때 본다.
모델 경로는 `models/...` 로, 호스트명은 `<host>` 로 바꿨다.

| 폴더 | 내용 | 정리된 CSV |
|---|---|---|
| `raw/model-bench/` | `{빌드}-{모델}-t8.csv` 39개. llama-bench `-o csv` 원본 (41컬럼) | `model_bench.csv` |
| `raw/thread/` | `{빌드}-{모델}-Q4_K_M-t{1,2,4,8}.csv` 24개 | `thread_scaling.csv` |
| `raw/jit/` | `{모델}-Q4_K_M-{default,liftoff-only,no-liftoff}-t8.csv` 12개 | `jit_tiers.csv` |
| `raw/microbench/` | `test-backend-ops perf -o MUL_MAT` 출력 로그 16개 | `microbench_mulmat.csv` |
| `simd-8t-raw/` | SIMD 끔 빌드 13개 | `simd_8t.csv` |
| `raw/recheck-2026-09-24/` | 수정한 스크립트로 재측정 12개 (+ `.meta`, `conditions.log`, `run.log`) | RESULTS "측정 신뢰성과 한계" |
| `raw/e2e/` | `raw.jsonl` (실행 220회 = 11 x 4모델 x 5구성, 워밍업 포함. 토큰별 decode/샘플링 시간, 생성 토큰, 첫 위치 top5 logit 포함. `model_pos`/`build_pos` = 그 rep 안의 실행 순서), `summary.csv`, `conditions.log`, `run.log` | `e2e_summary.csv` |
| `raw/e2e-v1/` | 첫 실행 (고정 순서, 구성 4종, 176회). 교차 확인용 | - |
| `raw/e2e-warmup/` | 같은 형식, prefill 5회 반복 진단 (실행 64회) | `e2e_warmup.csv` |
| `raw/decode-depth/` | `{native-pool,wasm}-{모델}-t8.csv` 8개, `conditions.log` | `decode_depth.csv` |
| `raw/wasm32/` | `{wasm,wasm32}-{모델}-t8.csv` 26개 + `.meta`, `conditions.log`, `run.log` | `wasm32_vs_64.csv` |
| `raw/wasm32-depth/` | `{wasm,wasm32}-{모델}-t8.csv` 8개 (depth 0 / 480) | RESULTS 9절 |
| `raw/numerics/` | `raw.jsonl` (greedy 토큰, top5, 강제 모드 logit), `{모델}-native-greedy.txt` (강제 토큰열), `numerics_check.csv` | `numerics_check.csv` |
| `raw/bounds-check/` | `{w64,w32}-{default,nochecks,notrap,enforce}-{모델}.csv` 12개 (llama-bench, V8 플래그별, SMT 끔), `recheck{1..4}-*.csv` (Llama 기본 두 구성을 예열 후 번갈아 재측정, 표에 쓴 값), `conditions.log`, `m32-turbofan.txt`, `m64-turbofan.txt` (시험 루프의 TurboFan 기계어, 이 함수만 추출), `m32.wat`/`m64.wat` | RESULTS 9-1 |
| `raw/chrome/` | `{chrome,node}-{모델}-Q4_K_M-r{1,2}.json` 16개 + `.meta` (브라우저·V8 버전 등). llama-bench `-o json` (반복별 `samples_ts` 포함), `conditions.log` | `chrome_vs_node.csv` |
| `raw/e2e-chrome/` | `raw.jsonl` (실행 220회, `raw/e2e/` 와 같은 형식에 Chrome 페이지 시각 `page` 필드 추가), `conditions.log` | `e2e_chrome_summary.csv` |
| `raw/e2e-chrome-warmup/` | `raw.jsonl` (실행 80회, prefill 5회 반복 진단, `PREFILL_REPS=5 REPS=3 NGEN=64`), `conditions.log` | `e2e_chrome_warmup.csv` |
| `raw/chrome-validation/` | `{구성}-r{1,2}.json` + `.meta` (SIMD 켬/끔, wasm32/wasm64, 스레드), `numerics/raw.jsonl` (greedy 토큰 비교), `conditions.log` | `chrome_validation.csv`, `chrome_numerics.csv` |
| `raw/session-logs/` | 원본 파일을 남기지 않은 측정의 당시 명령과 터미널 출력 발췌 (OMP 대기 정책, 전력 제한 추적, omp 재현성, 독립 재실행, 계측 방법 검증·오버헤드, 메모리 대역폭, 28코어 예비 시험, `.wasm` 읽기, 정적 명령어 비교, RAM). 파일별 대응은 그 폴더의 `README.md` | RESULTS 각 절 |
| `raw/repack/` | `{native-pool,native-pool-norepack}-{모델}-t8.csv` 26개 + `.meta`, `conditions.log`, `run.log` | `repack.csv` |
| `raw/kv-depth/` | `{native-pool,wasm}-{모델}-kv{f16,f32}-fa{on,off}.csv` 32개 (depth 0 / 480 두 행씩), `conditions.log`, `run.log` | `kv_depth.csv` |

llama-bench CSV 의 주요 컬럼: `n_prompt`(>0 이면 prefill), `n_gen`(>0 이면 decode), `n_threads`,
`avg_ts`(평균 tokens/s), `stddev_ts`, `avg_ns`(1회 평균 시간), `test_time`(테스트 시작 시각).
**반복별 개별 값은 CSV 에 없다** (llama-bench 의 csv 출력이 기록하지 않음. `-o json` 이면 `samples_ns` 로 남는다).
반복 횟수는 `test_time` 간격과 `avg_ns` 로 역산할 수 있다 (RESULTS "측정 신뢰성과 한계": 중앙값 10.1\~10.2회).

`raw/microbench/` 파일별 조건 (SMT 켜진 상태):

| 파일 | 조건 | 사용 |
|---|---|---|
| `native-1t-mulmat.txt` | native OpenMP 빌드, 1스레드, `taskset -c 0` | 3-1절 native 기준 |
| `wasm-generic-mulmat.txt` | wasm, SIMD 커널 없음, 1스레드 | 3-1절 SIMD 끔 |
| `wasm-simd-mulmat.txt` | wasm, SIMD 커널 있음, 1스레드 | 3-1절 SIMD 켬 |
| `native-{omp,pool}-t{1,2,4,8}-mulmat.txt` | native, P코어 고정 | 스레드 참고 |
| `wasm-mt-t{1,2}-mulmat.txt` | wasm pthread | 스레드 참고 |
| **`native-mulmat.txt`** | **무효** — native 28스레드 vs wasm 1스레드 불일치 | 쓰지 말 것 |
| **`wasm-mt-t{4,8}-mulmat.txt`** | **무효** — 메모리 부족으로 중간 종료 (불완전) | 쓰지 말 것 |

`native-1t` 와 `native-omp-t1` 은 같은 조건을 독립적으로 두 번 잰 것이다 (184케이스 중앙값 차이 0.3%, 재현성 근거).

초기에 측정했다가 폐기한 결과(반복 5회·SMT 켜짐 모델 측정, 반복 3회 스레드 측정)는 올리지 않았다.

---

## chrome_vs_node.csv  (16행) — Node.js / Chrome 정상상태 처리량

같은 소스·컴파일 설정의 llama-bench 를 Node.js 24 (`build-wasm-bench`) 와 Chrome 154 (`build-wasm-web-bench`) 에서 ABBA 교차로 잰 값 (RESULTS 11절).

| 컬럼 | 설명 |
|---|---|
| model, runtime, test | 모델 (Q4_K_M 배포판), `node` / `chrome`, `pp`(512) / `tg`(128) |
| n_samples | 표본 수 (실행 2회 x 반복 10회 = 20) |
| tok_per_sec_mean, tok_per_sec_median, cv_pct | 20개 표본의 평균·중앙값·변동계수 |
| round_means | 실행별 평균 (1회차 / 2회차) |
| native_pool_ref | 1절 native-pool 값 (격차 계산 기준, 다른 세션 측정) |
| gap_vs_native | native_pool_ref / tok_per_sec_mean |
| paper_node_wasm | 1절 wasm(Node) 값 (세션 간 드리프트 확인용) |

---

## e2e_chrome_summary.csv  (20행) — Chrome 엔드투엔드 (RESULTS 12절)

`e2e_summary.csv` 와 같은 형식 (`e2e/summarize-e2e.py` 로 `raw/e2e-chrome/raw.jsonl` 에서 생성). 행 = 모델 x 구성.
구성: `native-pool-mmap`, `wasm`(Node), `chrome`(새 프로필 첫 방문), `chrome-eager`(`--no-liftoff --no-wasm-lazy-compilation`), `chrome-revisit`(같은 브라우저 두 번째 방문).

Chrome 행의 `startup` 은 **페이지 이동 시작 -> main()** 이고, 아래 단계로 빠짐없이 나뉜다:
`page_boot`(페이지 -> 측정 스크립트), `glue_eval`, `worker_new`, `pre_inst`, `wasm_inst`(.wasm 다운로드+컴파일+인스턴스화),
`pool_load`, `model_fetch`(모델·프롬프트 다운로드), `model_write`(메모리 파일시스템 쓰기), `to_main`.
`wasm_cached` = .wasm 이 HTTP 캐시에서 왔으면 1. `total` 은 페이지 이동 시작 -> main 종료.

`e2e_chrome_warmup.csv` (20행) 은 같은 형식으로 `PREFILL_REPS=5 REPS=3 NGEN=64` 진단을 요약한 것이다. `pf1`\~`pf5` 가 i 번째 prefill 의 tok/s (8절 `e2e_warmup.csv` 와 같은 뜻).

---

## chrome_validation.csv  (26행) — Chrome 검증 최소 세트 (RESULTS 13절)

`browser/summarize-validation.py` 가 `raw/chrome-validation/` 에서 만든다.

| 컬럼 | 설명 |
|---|---|
| check | `simd_gain`(켬/끔), `wasm32_gain_pct`(wasm32/wasm64 - 1, %), `gap_vs_native`(native-pool / Chrome), `thread_gap`, `thread_eff_pct` |
| config, test | 대상 (Q4_K, IQ4_XS, Qwen t=N) 과 pp / tg |
| chrome | Chrome 에서의 값 (반복별 표본 평균으로 계산) |
| node | 같은 항목의 Node 값 (`simd_8t.csv`, `wasm32_vs_64.csv`, `model_bench.csv`, `thread_scaling.csv`) |
| chrome_over_node | chrome / node |
| chrome_cv_pct, n_samples | Chrome 표본 변동계수와 개수. 쌍 비교는 20 (새 브라우저 2회 x 내부 반복 10회, 독립 실행 20회가 아님), 스레드는 10 (1회 x 10) |

## chrome_numerics.csv  (4행) — Chrome / Node 계산 결과 비교

greedy 128 토큰 (`GREEDY=1 REPS=1`, 모델당 Node 2회·Chrome 2회). `tokens_identical`, `first_divergence`(다르면 처음 갈라진 위치),
`top5_ids_identical`, `top5_logit_absdiff_max`(prefill 뒤 top-5 logit 차 최대, 기록 정밀도 소수점 6자리).

