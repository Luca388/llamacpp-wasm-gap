#!/usr/bin/env bash
# 측정에 쓴 빌드 10종을 그대로 재현한다. 설정은 각 빌드의 CMakeCache.txt 에서 옮겼다.
#
# 준비:
#   scripts/setup-llama.sh   (llama.cpp 서브모듈, 커밋 4cbe8b070 + patches/llama.cpp-benchmark-enable.patch)
#   emsdk: ./emsdk install 6.0.9 && ./emsdk activate 6.0.9   (Node 24.19.0 이 함께 설치됨)
#   시작할 때 gcc, emcc, Node 버전을 측정 때와 비교한다 (scripts/env.sh). 다르면 경고, STRICT=1 이면 멈춘다.
#
# 공통: CMAKE_BUILD_TYPE=Release -> -O3 -DNDEBUG (gcc, emcc 모두). LTO 끔(GGML_LTO=OFF).
#       GGML_CPU_REPACK=ON, GGML_LLAMAFILE=ON (기본값).
# native: gcc 13.3.0, GGML_NATIVE=ON -> -march=native (i7-14700F: AVX2, AVX-VNNI, F16C, FMA)
# wasm  : emcc 6.0.9, -msimd128 (ggml-cpu 에 자동 적용), LLAMA_WASM_MEM64=ON -> -sMEMORY64=1 (wasm64),
#         -sALLOW_MEMORY_GROWTH=1 (자동). 각 플랫폼이 쓸 수 있는 최선의 SIMD 로 빌드한 것이다.
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"
require_linux
command -v emcc >/dev/null || source "$EMSDK/emsdk_env.sh" >/dev/null 2>&1 || true
check_versions gcc emcc node
cd "${LLAMA_CPP:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/llama.cpp}"
J=${JOBS:-$(nproc)}

# ---- native ----
# native-omp: llama.cpp 기본 빌드 (OpenMP)
cmake -B build-cpu -G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_NATIVE=ON -DLLAMA_CURL=OFF
cmake --build build-cpu -j "$J" --target llama-bench test-backend-ops llama-quantize llama-cli
# native-pool: OpenMP 끔 -> ggml 자체 스레드풀 (wasm 과 같은 스레드 코드). 논문 기준선
cmake -B build-cpu-pool -G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_NATIVE=ON -DGGML_OPENMP=OFF -DLLAMA_CURL=OFF
cmake --build build-cpu-pool -j "$J" --target llama-bench test-backend-ops

# ---- wasm ----
WASM_COMMON=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_OPENMP=OFF -DLLAMA_OPENSSL=OFF -DLLAMA_CURL=OFF -DLLAMA_BUILD_HTML=OFF)
SIMD=(-DEMSCRIPTEN_SYSTEM_PROCESSOR=wasm)   # 없으면 arch/wasm/quants.c 가 빠지고 GGML_CPU_GENERIC 로 떨어진다
PT=(-DCMAKE_C_FLAGS=-pthread -DCMAKE_CXX_FLAGS=-pthread)
BENCH_LD="-pthread -sPTHREAD_POOL_SIZE=16 -sPTHREAD_POOL_SIZE_STRICT=0 -sNODERAWFS=1 -sEXIT_RUNTIME=1 -sSTACK_SIZE=8388608 -sMAXIMUM_MEMORY=8GB"

# 마이크로벤치 (test-backend-ops, 단일 스레드)
emcmake cmake -B build-wasm      "${WASM_COMMON[@]}"                   # SIMD 커널 없음 (llama.cpp 공식 설정)
cmake --build build-wasm -j "$J" --target test-backend-ops
emcmake cmake -B build-wasm-simd "${WASM_COMMON[@]}" "${SIMD[@]}"      # SIMD 커널 있음
cmake --build build-wasm-simd -j "$J" --target test-backend-ops
# 마이크로벤치 스레드 (test-backend-ops, pthread) — t=1,2 만 유효 (t>=4 는 메모리 부족)
emcmake cmake -B build-wasm-mt "${WASM_COMMON[@]}" "${SIMD[@]}" "${PT[@]}" \
  -DCMAKE_EXE_LINKER_FLAGS="-pthread -sPTHREAD_POOL_SIZE=16 -sPTHREAD_POOL_SIZE_STRICT=0"
cmake --build build-wasm-mt -j "$J" --target test-backend-ops

# 모델 측정 (llama-bench, pthread) — model_bench / thread_scaling / jit_tiers
emcmake cmake -B build-wasm-bench "${WASM_COMMON[@]}" "${SIMD[@]}" "${PT[@]}" -DCMAKE_EXE_LINKER_FLAGS="$BENCH_LD"
cmake --build build-wasm-bench -j "$J" --target llama-bench
# wasm32: build-wasm-bench 와 같고 memory64 만 끔 (4GB 한도) — wasm32_vs_64
emcmake cmake -B build-wasm32-bench "${WASM_COMMON[@]}" "${SIMD[@]}" "${PT[@]}" -DLLAMA_WASM_MEM64=OFF \
  -DCMAKE_EXE_LINKER_FLAGS="${BENCH_LD/MAXIMUM_MEMORY=8GB/MAXIMUM_MEMORY=4GB}"
cmake --build build-wasm32-bench -j "$J" --target llama-bench
# SIMD 커널 끔 + pthread — simd_8t
emcmake cmake -B build-wasm-generic-bench "${WASM_COMMON[@]}" "${PT[@]}" -DCMAKE_EXE_LINKER_FLAGS="$BENCH_LD"
cmake --build build-wasm-generic-bench -j "$J" --target llama-bench
# 함수 이름 보존 — hot_functions, 8스레드 명령어 계측
emcmake cmake -B build-wasm-prof "${WASM_COMMON[@]}" "${SIMD[@]}" "${PT[@]}" -DCMAKE_EXE_LINKER_FLAGS="$BENCH_LD --profiling-funcs"
cmake --build build-wasm-prof -j "$J" --target llama-bench
# 단일 스레드 + 함수 이름 — 1스레드 명령어 계측
emcmake cmake -B build-wasm-inst "${WASM_COMMON[@]}" "${SIMD[@]}" \
  -DCMAKE_EXE_LINKER_FLAGS="-sNODERAWFS=1 -sEXIT_RUNTIME=1 -sSTACK_SIZE=8388608 -sMAXIMUM_MEMORY=4GB --profiling-funcs"
cmake --build build-wasm-inst -j "$J" --target llama-bench

echo "완료. SIMD 커널 포함 여부 확인:"
for d in build-wasm build-wasm-simd build-wasm-bench build-wasm32-bench build-wasm-generic-bench; do
  if grep -q arch/wasm/quants "$d/build.ninja"; then k=포함; else k=없음; fi
  printf "  %-26s arch/wasm/quants.c %s\n" "$d" "$k"
done
