# llamacpp-wasm-gap

[English](README.md) | **한국어**

**네이티브 대비 WebAssembly 기반 llama.cpp CPU 추론의 성능 손실 요인 분석** — 측정 코드와 데이터.

네이티브 llama.cpp 와 WebAssembly 로 컴파일한 llama.cpp 의 CPU 추론 성능을 비교하고,
성능 손실이 어디서 발생하는지 요인별로 분해했다. 대상은 소형 LLM 4종 (SmolLM2-135M \~ Llama-3.2-1B), GPU 미사용.
원인 분석은 Node.js 24 (V8 13.6), 핵심 결론 확인은 Chrome 154 (V8 15.4) 에서 했다.

- 논문: (게재 후 추가)

벤치마크 실행 파일 자체(`llama-bench`, `test-backend-ops`)는 llama.cpp 의 것이고, 이 저장소의 스크립트는 그것을 측정 조건에 맞게
빌드·실행·기록한다. 엔드투엔드 측정 프로그램(`e2e/e2e.cpp`)과 wasm 명령어 계측 도구(`scripts/logexec-*`)는 직접 작성했다.

## 빠른 시작

**결과만 볼 때** (측정 없이): 전체 분석은 `RESULTS.md`, 수치는 `data/*.csv`
(읽는 순서: 이 README -> `docs/SCHEMA.md` -> `RESULTS.md`).

**측정을 재현할 때**: Linux x86-64, git, cmake, gcc, python3, curl, 디스크 약 15 GB (모델 12 GB + 빌드 1 GB).
측정 환경은 Intel i7-14700F, Ubuntu 24.04 ([`env/system-info.txt`](env/system-info.txt)). Chrome 측정에는 Chrome for Testing 154.0.8037.57 과 `browser/` 에서 `npm ci` (puppeteer-core 25.12.0) 가 추가로 필요하다.

```bash
git clone https://github.com/Luca388/llamacpp-wasm-gap && cd llamacpp-wasm-gap
scripts/setup-llama.sh                   # llama.cpp 서브모듈 받기 (커밋 4cbe8b070) + 측정용 패치 적용
# Emscripten 6.0.9 (Node 24.19.0 포함). 기본 위치 ~/emsdk, 다른 곳이면 EMSDK=<경로>
git clone https://github.com/emscripten-core/emsdk ~/emsdk
~/emsdk/emsdk install 6.0.9 && ~/emsdk/emsdk activate 6.0.9 && source ~/emsdk/emsdk_env.sh
scripts/build-all.sh                     # 측정에 쓴 빌드 (llama.cpp/build-* 에 생김)
scripts/get-models.sh && scripts/make-pure-quants.sh   # 모델 다운로드, SHA-256 검증
scripts/model-bench.sh                   # 대표 측정: native vs wasm, 8스레드 (i7-14700F 에서 약 50분, ONLY='smollm2-135m' 처럼 모델 이름 전체로 일부만)
scripts/compare-gap.py                   # 내 결과의 native/wasm 격차를 이 저장소 측정값과 나란히 출력
```

CPU 가 다르면 처리량(tok/s) 절대값은 달라진다. 비교할 것은 격차(native-pool / wasm 배수)다.
측정 스크립트는 i7-14700F 의 P코어 물리코어 8개(`0,2,4,…,14`)에 고정한다. **다른 CPU 에서는 `PCORES` 에
서로 다른 물리코어 8개를 지정해야 한다** (예: SMT 를 끈 8코어 이상 CPU 는 `PCORES=0,1,2,3,4,5,6,7`, `lscpu -e` 로 확인).

모델과 측정 결과는 `~/wasm-study/` 아래(`models/`, `results/`)에 쌓인다 (`WASM_STUDY=<경로>` 로 변경).
나머지 측정의 전체 순서와 측정 조건은 아래 [재현](#재현) 절에 있다.

### 측정에 쓴 버전

| 항목 | 버전 | 고정 방법 |
|---|---|---|
| llama.cpp | 커밋 `4cbe8b070` + `patches/` | 서브모듈 (`scripts/setup-llama.sh`) |
| 모델 5종 | Hugging Face 리비전 커밋 | `scripts/get-models.sh` 가 리비전 지정 + SHA-256 검증 (`models.sha256`) |
| Emscripten | 6.0.9 (clang 24.0.0git, Node 24.19.0 포함) | 빌드 스크립트가 확인 |
| Node.js (wasm 실행) | 24.19.0 (V8 13.6) | 측정 스크립트가 확인 |
| gcc (native) | 13.3.0 (Ubuntu 24.04 기본) | 빌드 스크립트가 확인 |
| Chrome | Chrome for Testing 154.0.8037.57 (V8 15.4) | Chrome 측정 스크립트가 확인 |
| puppeteer-core | 25.12.0 | `browser/package-lock.json`. 측정 때 버전은 기록하지 않았고, Chrome 154.0.8037.57 을 대상으로 하는 릴리스로 고정했다 |
| cmake | 3.28.3 | 확인하지 않음 (`env/system-info.txt`) |

빌드·측정 스크립트는 시작할 때 이 버전들을 확인하고, 다르면 경고만 하고 진행한다. 멈추게 하려면 `STRICT=1`.
버전 목록과 확인 코드는 `scripts/env.sh` 에 있다. 측정은 Linux x86-64 전용이다 (`taskset` 코어 고정, `/sys` 의 SMT·전력 상태).

## 수치는 어디에 있나

같은 수치를 여러 곳에 옮겨 적지 않는다. 이 README 에는 결과 수치를 적지 않는다.

| 무엇 | 어디 |
|---|---|
| 전체 결과와 분석 (수치의 원천) | [`RESULTS.md`](RESULTS.md) |
| 정리된 데이터 | `data/*.csv`, 컬럼 설명은 [`docs/SCHEMA.md`](docs/SCHEMA.md) |
| 측정 원본 | `data/raw/` (원본 파일을 남기지 않은 측정은 `data/raw/session-logs/` 에 당시 터미널 출력) |

수치를 고칠 때는 CSV -> RESULTS.md 순으로 맞춘다.

## 디렉토리

```
llama.cpp/    llama.cpp 서브모듈 (커밋 4cbe8b070 고정, scripts/setup-llama.sh 로 패치 적용)
RESULTS.md    결과 분석 문서 (수치의 원천)
data/         정리된 결과 CSV 와 측정 원본 (raw/)
docs/
  SCHEMA.md   각 CSV 와 원본 폴더 설명
scripts/      측정·빌드·분석 스크립트
e2e/          엔드투엔드 측정 도구 (e2e.cpp, 드라이버, 요약, 계산 결과 검증)
browser/      Chrome 측정 도구 (웹 빌드, 페이지, puppeteer 드라이버)
tools/        GGUF 파일 검증, 메모리 대역폭 측정
patches/      llama.cpp 수정분
env/          측정 환경 정보
logs/         초기 배치 실행 로그
models.sha256 측정에 쓴 GGUF 14개의 SHA-256
```

## 데이터 파일

| 파일 | 행 | 내용 (RESULTS 절) |
|---|---|---|
| `data/model_bench.csv` | 78 | 실제 모델 성능, native-omp / native-pool / wasm (1\~2절) |
| `data/thread_scaling.csv` | 48 | 스레드 1/2/4/8 확장성 (5절) |
| `data/jit_tiers.csv` | 24 | V8 JIT 티어별 성능 (4절) |
| `data/simd_8t.csv` | 26 | SIMD 커널 켬/끔, 실제 모델 8스레드 (3-2절) |
| `data/microbench_mulmat.csv` | 2668 | 행렬곱 부품 벤치 (3-1절) |
| `data/kernel_opcodes.csv` | 25 | 커널별 정적 명령어 구성 (6절) |
| `data/kernel_vs_performance.csv` | 24 | 커널 구성 x 부품 벤치 성능 (3-1, 6절) |
| `data/opcode_measured.csv` | 64 | 실행된 명령어 분포, 계측 (상한 추정) (6절) |
| `data/logexec-regions-*.csv`, `data/logexec-raw*/` | — | 계측 블록 구성표와 실행 횟수 원본 (6절) |
| `data/hot_functions.csv` | 75 | V8 `--prof` 함수별 시간 점유 (6절 참고) |
| `data/gguf_composition.csv` | 74 | 배포판 모델 파일의 실제 양자화 구성 (2절) |
| `data/e2e_summary.csv`, `data/e2e_warmup.csv` | 20, 16 | 엔드투엔드 단계별 시간, JIT 워밍업 진단 (8절) |
| `data/decode_depth.csv` | 16 | decode, 컨텍스트 depth 0 / 480 (8-3절) |
| `data/wasm32_vs_64.csv` | 13 | wasm64 / wasm32 / native-pool (9절) |
| `data/numerics_check.csv` | 12 | native / wasm64 / wasm32 계산 결과 비교 (10절) |
| `data/chrome_vs_node.csv` | 16 | Node / Chrome 정상상태 처리량 (11절) |
| `data/e2e_chrome_summary.csv`, `data/e2e_chrome_warmup.csv` | 20, 20 | Chrome 엔드투엔드, 워밍업 진단 (12절) |
| `data/chrome_validation.csv`, `data/chrome_numerics.csv` | 26, 4 | Chrome 교차 확인 최소 세트 (13절) |
| `data/repack.csv` | 13 | native repack GEMM 켬/끔 (14절) |
| `data/kv_depth.csv` | 64 | KV 캐시 f16/f32 x flash attention x depth (15절) |
| `data/residual.csv` | 14 | clang 으로 빌드한 native, AVX-VNNI 를 끈 native (16절) |
| `data/simd-8t-raw/`, `data/raw/` | — | 측정 원본 (폴더별 설명은 `docs/SCHEMA.md`) |

```python
import pandas as pd
df = pd.read_csv('data/model_bench.csv')
p = df[df.quant == 'Q4_K_M(배포판)'].pivot_table(index=['model', 'test'], columns='build', values='tok_per_sec')
p['gap'] = p['native-pool'] / p['wasm']   # 기준선은 native-pool
```

주의:
- 기준선은 `build == 'native-pool'` (wasm 과 같은 ggml 자체 스레드풀). `native-omp` 는 참고용.
- `microbench_mulmat.csv` 는 `valid == 'yes'` 인 행만 쓴다.

## 측정 조건

Intel i7-14700F, Ubuntu 24.04, gcc 13.3.0, Emscripten 6.0.9, Node 24.19.0, llama.cpp `4cbe8b070` (상세: [env/system-info.txt](env/system-info.txt)).

- P코어 8개 물리코어에 고정 (`taskset -c 0,2,4,6,8,10,12,14`), SMT 끔
- 측정하는 동안 다른 프로세스는 E코어(16\~27)에서만 돌린다 (decode 는 스핀 배리어를 써서 P코어에 다른 작업이 끼면 편차가 커진다)
- mmap 끔 (`-lm none`) 으로 native/wasm 적재 조건 통일, 반복 10회
- 값은 전력 제한(PL1 65 W) 지속 상태 기준. 유휴 직후 첫 실행은 고클럭 구간에 걸려 버리거나 다시 잰다 (RESULTS 1절, "측정 신뢰성과 한계")

## 스크립트

| 스크립트 | 용도 | 산출 |
|---|---|---|
| `scripts/setup-llama.sh` | llama.cpp 서브모듈 받기, 측정용 패치 적용 (여러 번 실행해도 됨) | |
| `scripts/build-all.sh` | 측정에 쓴 빌드 재현 (native, wasm, wasm32 등) | `build-*` |
| `scripts/get-models.sh`, `make-pure-quants.sh` | 모델 다운로드(리비전 고정), Llama-3.2-1B `--pure` 단일 양자화 9종 생성, SHA-256 검증 | 모델 |
| `scripts/compare-gap.py` | model-bench 결과의 native-pool / wasm 격차를 `data/raw/model-bench` 와 비교 | 표 (화면) |
| `scripts/env.sh` | 측정에 쓴 버전, 도구 위치 찾기(Node, wasm-objdump, wasm-opt), Linux 확인, 버전 확인 | |
| `scripts/bench-lib.sh` | 측정 스크립트 공통 함수 (결과 완결성 검사, 조건 지문 `.meta`, 조건 기록) | |
| `scripts/model-bench.sh` | native/wasm 모델 성능. `ORDER=interleaved`, `SEL='wasm wasm32'`, `ONLY=` 지원 | `model_bench.csv`, `wasm32_vs_64.csv` |
| `scripts/thread-sweep.sh` | 스레드 1/2/4/8 | `thread_scaling.csv` |
| `scripts/jit-bench.sh` | V8 JIT 티어 3종 | `jit_tiers.csv` |
| `scripts/simd-8t.sh` | SIMD 커널 끔 빌드로 8스레드 측정 | `simd_8t.csv` |
| `scripts/run-all.sh` | 스레드·모델·JIT 측정을 순서대로 | |
| `scripts/repack-bench.sh` | native repack 켬/끔 | `repack.csv` |
| `scripts/build-residual.sh`, `residual-bench.sh` | 컴파일러를 clang 으로 바꾼 native, AVX-VNNI 를 끈 native 빌드와 측정 (RESULTS 16절) | `residual.csv` |
| `scripts/build-kvf32-bench.sh`, `kv-depth.sh` | f32 KV 를 받는 llama-bench 빌드, KV 타입 x flash attention x depth 측정 | `kv_depth.csv` |
| `scripts/logexec-instrument.sh`, `logexec-patch-js.py`, `logexec-regions.py` | 빌드를 명령어 실행 계측본으로 변환, 블록 구성표 생성 | `*-inst.js/.wasm`, 구성표 |
| `scripts/logexec-join.py`, `logexec-analyze.py` | 구성표 + 실행 횟수 -> 명령어 분포 | `opcode_measured.csv` |
| `scripts/logexec-skip-bound.py` | 계측의 과대계상 상한 | `raw/logexec-bound/` |
| `scripts/opcode-run.sh`, `prof-to-weights.py`, `opcode-hist.py` | V8 `--prof` 시간 프로파일 | `hot_functions.csv` |
| `e2e/build-e2e.sh`, `run-e2e.py`, `summarize-e2e.py` | 엔드투엔드 측정 (새 프로세스, 구성 회전, 조건 기록) | `e2e_*.csv` |
| `e2e/verify-numerics.py`, `compare-tokens.py` | native / wasm 계산 결과 비교 (greedy, teacher forcing) | `numerics_check.csv` |
| `browser/` | Chrome 정상상태·엔드투엔드·교차 확인 (사용법은 `browser/README.md`) | `chrome_*.csv`, `e2e_chrome_*.csv` |
| `tools/gguf_types.py`, `gguf_dims.py` | GGUF 실제 양자화 구성 / 텐서 차원 | `gguf_composition.csv` |
| `tools/membw.c` | 메모리 읽기 대역폭 | `raw/session-logs/06` |

경로는 환경변수로 바꿀 수 있다:

| 변수 | 기본값 | 용도 |
|---|---|---|
| `LLAMA_CPP` | `llama.cpp/` (서브모듈) | llama.cpp 소스와 빌드(`build-*`) 위치. 다른 체크아웃을 쓰려면 지정 |
| `PCORES` | `0,2,4,6,8,10,12,14` | 고정할 코어 (쉼표 구분). 스레드 N 이면 앞에서 N개 |
| `WASM_STUDY` | `~/wasm-study` | 모델(`models/`), 측정 결과(`results/`), e2e 바이너리 |
| `EMSDK` | `~/emsdk` | Emscripten (빌드, emsdk 의 clang·Node·wasm-opt) |
| `NODE_BIN` | emsdk 의 Node 24.19.0, 없으면 `EMSDK_NODE`, PATH 의 `node` | wasm 실행 |
| `OBJDUMP` | `~/wabt/bin/wasm-objdump`, 없으면 PATH | 명령어 계측, 프로파일 (wabt) |
| `WASM_OPT` | emsdk 의 `wasm-opt`, 없으면 PATH | 명령어 계측 |
| `STRICT` | `0` | `1` 이면 도구 버전이 측정 때와 다를 때 멈춘다 |

## 재현

아래 명령은 저장소 루트에서 실행한다.
측정 결과는 `$WASM_STUDY/results/<측정>/` 에 원본(llama-bench CSV, `.meta`, `conditions.log`)으로 쌓인다.
이 저장소의 `data/raw/` 가 논문 측정 때 같은 방식으로 모은 원본이다.

```bash
# 1) llama.cpp 서브모듈 받기 + 패치 적용 (커밋 4cbe8b070)
scripts/setup-llama.sh

# 2) emsdk 6.0.9 (Node 24.19.0 포함)
git clone https://github.com/emscripten-core/emsdk ~/emsdk
~/emsdk/emsdk install 6.0.9 && ~/emsdk/emsdk activate 6.0.9 && source ~/emsdk/emsdk_env.sh

# 3) 빌드, 모델
scripts/build-all.sh
scripts/get-models.sh && scripts/make-pure-quants.sh

# 4) 정상상태 측정 (SMT 끔: echo off | sudo tee /sys/devices/system/cpu/smt/control)
scripts/model-bench.sh
scripts/thread-sweep.sh
scripts/jit-bench.sh
scripts/simd-8t.sh
ORDER=interleaved SEL='wasm wasm32' OUTDIR=~/wasm-study/results/wasm32 scripts/model-bench.sh
scripts/repack-bench.sh
scripts/build-kvf32-bench.sh && scripts/kv-depth.sh
scripts/build-residual.sh && scripts/residual-bench.sh     # 16절: clang native, AVX-VNNI 끈 native

# 5) 엔드투엔드, 계산 결과 검증
e2e/build-e2e.sh
e2e/run-e2e.py && e2e/summarize-e2e.py ~/wasm-study/results/e2e
e2e/verify-numerics.py
```

패치 내용 (llama.cpp):
- `tests/test-backend-ops.cpp` — `-t N` 옵션 추가 (wasm 에서 스레드 수 지정용)
- `tools/CMakeLists.txt` — Emscripten 빌드에 `llama-bench` 포함

wasm 빌드의 필수 옵션:

```
-DEMSCRIPTEN_SYSTEM_PROCESSOR=wasm   # 없으면 SIMD 커널이 빌드에서 제외됨
-sSTACK_SIZE=8388608                 # 기본 64KB 로는 모델 로드 중 스택 오버플로우
-sNODERAWFS=1                        # 모델 파일 접근 (Node)
-pthread -sPTHREAD_POOL_SIZE=16      # 멀티스레드
```

측정 스크립트는 결과를 임시 파일에 쓰고 prefill·decode 두 행이 모두 있을 때만 확정한다. 각 CSV 옆에 조건 지문 `<csv>.meta`
(측정 인자, 런처와 Node 버전, 바이너리·라이브러리·모델 SHA-256, CPU·전력·SMT·환경 변수)를 남기고, 지문이 같을 때만 기존 결과를 재사용한다.

## 다른 wasm 프로그램에 명령어 계측을 쓰려면

Emscripten 으로 빌드한 어떤 프로그램에도 쓸 수 있다.

```bash
scripts/logexec-instrument.sh <빌드 bin 디렉토리> <이름>     # 함수 이름을 남기려면 --profiling-funcs 로 빌드
LOGEXEC_OUT=counts.csv node <bin>/<이름>-inst.js <인자...>
python3 scripts/logexec-join.py <bin>/<이름>-inst-regions.csv counts.csv
python3 scripts/logexec-skip-bound.py <bin>/<이름>-inst-disasm.txt <log 함수 번호> counts.csv   # 과대계상 상한
```

- `--log-execution` 은 함수 진입과 loop 머리에만 기록을 넣는다. 루프 안에서 건너뛴 명령까지 세므로 상한 추정이다.
- pthread 빌드도 된다 (스레드별 카운터를 따로 두고 종료 시 합산). 스레드 대기 루프의 명령어 수는 타이밍에 따라 변하므로 단독으로 여러 번 잴 것.

## wasm 벤치마크를 처음 한다면

1. **스레드 수가 양쪽 같은지 확인** — 도구가 wasm 에서 스레드를 1로 하드코딩하는 경우가 있다.
2. **환경변수는 wasm 에 전달되지 않는다** — Emscripten 은 호스트 환경변수를 읽지 못한다. 설정은 명령행 인자로.
3. **크래시하면 `-sASSERTIONS=2 -g2` 로 다시 빌드** — 그냥 빌드하면 `memory access out of bounds` 만 나온다. 스택 부족인 경우가 많다.
4. **SIMD 커널이 실제로 빌드에 들어갔는지 확인** — `build.ninja` 에 `arch/wasm/quants.c` 가 있는지 본다.
5. **코어를 고정하고 SMT 를 끌 것, 유휴 직후 첫 실행은 버릴 것.**

한계와 해석의 범위는 RESULTS.md "측정 신뢰성과 한계" 를 본다.

## 인용

(게재 후 추가)

## 라이선스

[MIT](LICENSE). 측정 스크립트, 도구, `data/` 의 측정값 모두 해당한다.
llama.cpp 서브모듈은 llama.cpp 의 라이선스(MIT)를 따르고, `scripts/get-models.sh` 가 받는 모델은 각 모델의 라이선스를 따른다 (저장소에 포함하지 않음).
