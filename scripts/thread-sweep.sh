#!/usr/bin/env bash
# 스레드 확장성 (실제 모델, 스레드 1/2/4/8). SMT 끈 상태에서 측정했다.
source "$(cd "$(dirname "$0")" && pwd)/bench-lib.sh"
REPS=${REPS:-10}; PP=${PP:-512}; TG=${TG:-128}
R=${OUTDIR:-$WS/results/thread}; mkdir -p "$R"
BUILDS=(
  "native-pool|$LL/build-cpu-pool/bin/llama-bench|"
  "native-omp|$LL/build-cpu/bin/llama-bench|"
  "wasm|$LL/build-wasm-bench/bin/llama-bench.js|$NODE"
)
echo "설정: reps=$REPS pp=$PP tg=$TG -> $R"; log_conditions "$R"
for T in 1 2 4 8; do
  echo "=== 스레드 $T ==="
  for b in "${BUILDS[@]}"; do
    IFS='|' read -r label bin launcher <<< "$b"
    for mdl in smollm2-135m-Q4_K_M qwen2.5-0.5b-Q4_K_M; do
      run_bench "$R/$label-$mdl-t$T.csv" "$T" "$launcher" "$bin" "$M/$mdl.gguf"
    done
  done
done
bench_finish "$R"
