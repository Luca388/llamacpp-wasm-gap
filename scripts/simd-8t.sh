#!/usr/bin/env bash
# SIMD 커널 켬/끔, 실제 모델, 8스레드.
#   끔 = build-wasm-generic-bench (arch/wasm/quants.c 미포함) — 이 스크립트가 잰다
#   켬 = build-wasm-bench — model-bench.sh 의 wasm 결과를 쓴다
source "$(cd "$(dirname "$0")" && pwd)/bench-lib.sh"
THREADS=8; REPS=${REPS:-10}; PP=${PP:-512}; TG=${TG:-128}
R=${OUTDIR:-$WS/results/simd-8t}; mkdir -p "$R"
BIN=$LL/build-wasm-generic-bench/bin/llama-bench.js
echo "설정: reps=$REPS pp=$PP tg=$TG -> $R"; log_conditions "$R"
for q in Q4_0 Q4_1 Q5_0 Q4_K Q5_K Q6_K Q8_0 IQ4_NL IQ4_XS; do
  run_bench "$R/wasm-generic-pure1b-$q-t8.csv" 8 "$NODE" "$BIN" "$M/pure-llama1b-$q.gguf"; done
for m in smollm2-135m qwen2.5-0.5b tinyllama-1.1b llama3.2-1b; do
  run_bench "$R/wasm-generic-$m-t8.csv" 8 "$NODE" "$BIN" "$M/$m-Q4_K_M.gguf"; done
bench_finish "$R"
