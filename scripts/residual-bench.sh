#!/usr/bin/env bash
# 커널을 넣은 뒤 남는 격차의 후보를 native 쪽에서 하나씩 바꿔 잰다 (8스레드, pp512/tg128, reps 10).
#   native-pool         기준 (gcc 13.3, -march=native)
#   native-pool-clang   컴파일러만 Emscripten 6.0.9 의 clang 24 로 (wasm 빌드와 같은 LLVM)
#   native-pool-novnni  gcc + -march=native 뒤에 -mno-avxvnni (AVX-VNNI 8비트 내적만 끔, AVX2 는 그대로)
# 빌드 (그 밖은 build-cpu-pool 과 같음, scripts/build-all.sh):
#   cmake -B build-cpu-pool-clang  ... -DCMAKE_C_COMPILER=$HOME/emsdk/upstream/bin/clang -DCMAKE_CXX_COMPILER=.../clang++
#   cmake -B build-cpu-pool-novnni ... -DCMAKE_C_COMPILER=<gcc 래퍼> (래퍼가 인자 맨 뒤에 -mno-avxvnni 를 붙인다.
#     GGML_NATIVE 의 -march=native 가 CMAKE_C_FLAGS 보다 뒤에 오므로 CMAKE_C_FLAGS 로는 끌 수 없다)
source "$(cd "$(dirname "$0")" && pwd)/bench-lib.sh"
REPS=${REPS:-10}; PP=512; TG=128
R=${OUTDIR:-$WS/results/residual}; mkdir -p "$R"; log_conditions "$R"
C=$(cpus_for 8)
# 예열 (버림): PL1(28 s 창)에 들어간 지속 상태에서 재도록 45 s 동안 부하를 건다. 한 번(약 11 s)으로는 첫 측정이 부스트 구간에 걸린다
end=$((SECONDS+45)); while [ $SECONDS -lt $end ]; do
  taskset -c "$C" "$LL/build-cpu-pool/bin/llama-bench" -m "$M/llama3.2-1b-Q4_K_M.gguf" -p 512 -n 0 -t 8 -r 8 -lm none > /dev/null 2>&1
done
B=("native-pool|$LL/build-cpu-pool/bin/llama-bench"
   "native-pool-clang|$LL/build-cpu-pool-clang/bin/llama-bench"
   "native-pool-novnni|$LL/build-cpu-pool-novnni/bin/llama-bench")
i=0
for q in smollm2-135m qwen2.5-0.5b tinyllama-1.1b llama3.2-1b Q4_0 Q4_K Q8_0; do
  case $q in Q*|IQ*) tag=pure1b-$q; path=$M/pure-llama1b-$q.gguf;; *) tag=$q; path=$M/$q-Q4_K_M.gguf;; esac
  s=$((i % 3)); order=("${B[@]:$s}" "${B[@]:0:$s}"); i=$((i+1))   # 모델마다 빌드 순서를 한 칸씩 회전
  for b in "${order[@]}"; do IFS='|' read -r l bin <<< "$b"; run_bench "$R/$l-$tag-t8.csv" 8 "" "$bin" "$path"; done
done
bench_finish "$R"
