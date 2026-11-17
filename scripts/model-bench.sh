#!/usr/bin/env bash
# 실제 모델 벤치마크: Native vs Wasm (llama-bench, 8스레드)
#
#   ./model-bench.sh                  # 논문 조건: 8스레드, 반복 10, pp512/tg128
#   ORDER=interleaved ./model-bench.sh  # 모델마다 세 빌드를 번갈아 실행
#   ONLY='llama3.2-1b|pure1b-Q4_K' ./model-bench.sh  # 모델 태그 정규식으로 일부만
#   SEL='wasm wasm32' ./model-bench.sh     # 빌드 일부만 (기본: native-omp native-pool wasm)
#   OUTDIR=... REPS=... PP=... TG=... 로 조정
#
# ORDER=blocked (기본) 은 빌드별로 묶어 실행한다 (native-omp 전체 -> native-pool 전체 -> wasm 전체).
# 논문 데이터(data/raw/model-bench)는 이 순서로 수집했다. 시간에 따른 드리프트가 빌드 차이와
# 섞일 수 있으므로 새로 잰다면 interleaved 를 권한다.
source "$(cd "$(dirname "$0")" && pwd)/bench-lib.sh"
THREADS=${THREADS:-8}; REPS=${REPS:-10}; PP=${PP:-512}; TG=${TG:-128}
ORDER=${ORDER:-blocked}
R=${OUTDIR:-$WS/results/model-bench}; mkdir -p "$R"

BUILDS=(
  "native-omp|$LL/build-cpu/bin/llama-bench|"
  "native-pool|$LL/build-cpu-pool/bin/llama-bench|"
  "wasm|$LL/build-wasm-bench/bin/llama-bench.js|$NODE"
  "wasm32|$LL/build-wasm32-bench/bin/llama-bench.js|$NODE"   # wasm 과 같고 memory64 만 끔
)
SEL=${SEL:-native-omp native-pool wasm}
B=(); for b in "${BUILDS[@]}"; do [[ " $SEL " == *" ${b%%|*} "* ]] && B+=("$b"); done; BUILDS=("${B[@]}")
# 양자화 스윕: Llama-3.2-1B 를 --pure 로 재양자화한 단일 타입 (make-pure-quants.sh)
# 모델 크기 스윕: 배포판 Q4_K_M 그대로 (get-models.sh)
MODELS=()
for q in Q4_0 Q4_1 Q5_0 Q4_K Q5_K Q6_K Q8_0 IQ4_NL IQ4_XS; do MODELS+=("pure1b-$q|$M/pure-llama1b-$q.gguf"); done
for m in smollm2-135m qwen2.5-0.5b tinyllama-1.1b llama3.2-1b; do MODELS+=("$m|$M/$m-Q4_K_M.gguf"); done

echo "설정: threads=$THREADS reps=$REPS pp=$PP tg=$TG order=$ORDER -> $R"
log_conditions "$R"
one() { IFS='|' read -r label bin launcher <<< "$1"; IFS='|' read -r tag path <<< "$2"
        [[ -z "${ONLY:-}" || "$tag" =~ ^($ONLY)$ ]] || return 0
        run_bench "$R/$label-$tag-t$THREADS.csv" "$THREADS" "$launcher" "$bin" "$path"; }
if [ "$ORDER" = interleaved ]; then
  for m in "${MODELS[@]}"; do for b in "${BUILDS[@]}"; do one "$b" "$m"; done; done
else
  for b in "${BUILDS[@]}"; do echo "=== ${b%%|*} ==="; for m in "${MODELS[@]}"; do one "$b" "$m"; done; done
fi
bench_finish "$R"
