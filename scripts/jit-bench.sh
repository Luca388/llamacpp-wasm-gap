#!/usr/bin/env bash
# JIT 영향 측정: V8 컴파일 티어별 성능 (wasm, 8스레드)
#   default        Liftoff 로 시작 -> TurboFan 으로 교체
#   liftoff-only   TurboFan 금지 (기본 컴파일러만)   node --liftoff-only
#   no-liftoff     Liftoff 금지 (최적화 컴파일러만) node --no-liftoff
source "$(cd "$(dirname "$0")" && pwd)/bench-lib.sh"
THREADS=${THREADS:-8}; REPS=${REPS:-10}; PP=${PP:-512}; TG=${TG:-128}
R=${OUTDIR:-$WS/results/jit}; mkdir -p "$R"
LB=$LL/build-wasm-bench/bin/llama-bench.js
echo "설정: threads=$THREADS reps=$REPS pp=$PP tg=$TG -> $R"; log_conditions "$R"
for model in smollm2-135m-Q4_K_M qwen2.5-0.5b-Q4_K_M tinyllama-1.1b-Q4_K_M llama3.2-1b-Q4_K_M; do
  for tier in default liftoff-only no-liftoff; do
    case $tier in default) L="$NODE";; *) L="$NODE --$tier";; esac
    run_bench "$R/$model-$tier-t$THREADS.csv" "$THREADS" "$L" "$LB" "$M/$model.gguf"
  done
done
bench_finish "$R"
