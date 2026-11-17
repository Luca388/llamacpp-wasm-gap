#!/usr/bin/env bash
# native repack GEMM 의 몫: native-pool 을 GGML_CPU_REPACK=OFF 로 빌드한 것과 번갈아 잰다 (8스레드, pp512/tg128, reps 10).
# 빌드: cmake -B build-cpu-pool-norepack -DGGML_CPU_REPACK=OFF (그 밖은 build-cpu-pool 과 같음, scripts/build-all.sh)
source "$(cd "$(dirname "$0")" && pwd)/bench-lib.sh"
REPS=${REPS:-10}; PP=512; TG=128
R=${OUTDIR:-$WS/results/repack}; mkdir -p "$R"; log_conditions "$R"
C=$(cpus_for 8)
taskset -c "$C" "$LL/build-cpu-pool/bin/llama-bench" -m "$M/llama3.2-1b-Q4_K_M.gguf" -p 512 -n 0 -t 8 -r 8 -lm none > /dev/null 2>&1  # 예열 (버림)
B=("native-pool|$LL/build-cpu-pool/bin/llama-bench" "native-pool-norepack|$LL/build-cpu-pool-norepack/bin/llama-bench")
i=0
for q in Q4_0 Q4_1 Q5_0 Q4_K Q5_K Q6_K Q8_0 IQ4_NL IQ4_XS smollm2-135m qwen2.5-0.5b tinyllama-1.1b llama3.2-1b; do
  case $q in Q*|IQ*) tag=pure1b-$q; path=$M/pure-llama1b-$q.gguf;; *) tag=$q; path=$M/$q-Q4_K_M.gguf;; esac
  order=("${B[@]}"); [ $((i % 2)) -eq 1 ] && order=("${B[1]}" "${B[0]}"); i=$((i+1))   # 모델마다 순서를 바꾼다
  for b in "${order[@]}"; do IFS='|' read -r l bin <<< "$b"; run_bench "$R/$l-$tag-t8.csv" 8 "" "$bin" "$path"; done
done
bench_finish "$R"
