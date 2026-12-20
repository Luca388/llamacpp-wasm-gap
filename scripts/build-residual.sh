#!/usr/bin/env bash
# RESULTS 16절의 native 비교 빌드 2종을 만든다 (scripts/residual-bench.sh 가 쓴다). 그 밖의 설정은 build-cpu-pool 과 같다.
#   build-cpu-pool-clang   컴파일러만 Emscripten 6.0.9 의 clang 24.0.0git (wasm 빌드와 같은 LLVM, x86-64 대상)
#   build-cpu-pool-novnni  gcc 래퍼(scripts/cc-novnni-*.sh)로 -march=native 뒤에 -mno-avxvnni. AVX2 는 그대로
# 끝에 libggml-cpu.so 의 AVX-VNNI 명령(vpdpbusd) 개수를 센다. 측정 때: gcc 389, clang 495, novnni 0.
#
#   scripts/build-all.sh && scripts/build-residual.sh && scripts/residual-bench.sh
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$HERE/env.sh"; require_linux
check_versions gcc emcc
CLANG=$EMSDK/upstream/bin/clang
[ -x "$CLANG" ] || { echo "Emscripten 의 clang 이 없다: $CLANG (EMSDK=<emsdk 경로>)" >&2; exit 1; }
cd "${LLAMA_CPP:-$HERE/../llama.cpp}"
J=${JOBS:-$(nproc)}
POOL=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_NATIVE=ON -DGGML_OPENMP=OFF -DLLAMA_CURL=OFF)   # build-cpu-pool 과 같음

cmake -B build-cpu-pool-clang "${POOL[@]}" -DCMAKE_C_COMPILER="$CLANG" -DCMAKE_CXX_COMPILER="$CLANG++"
cmake --build build-cpu-pool-clang -j "$J" --target llama-bench
cmake -B build-cpu-pool-novnni "${POOL[@]}" -DCMAKE_C_COMPILER="$HERE/cc-novnni-gcc.sh" -DCMAKE_CXX_COMPILER="$HERE/cc-novnni-g++.sh"
cmake --build build-cpu-pool-novnni -j "$J" --target llama-bench

echo "AVX-VNNI 명령 개수 (libggml-cpu.so 의 vpdpbusd, 측정 때: gcc 389 / clang 495 / novnni 0):"
for d in build-cpu-pool build-cpu-pool-clang build-cpu-pool-novnni; do
  f=$(ls "$d"/bin/libggml-cpu.so* 2>/dev/null | head -1)
  if [ -n "$f" ]; then printf "  %-24s %s\n" "$d" "$(objdump -d "$f" | grep -c vpdpbusd)"; else printf "  %-24s 빌드 없음\n" "$d"; fi
done
