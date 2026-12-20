#!/usr/bin/env bash
# Chrome 검증용 웹 빌드 (RESULTS 13절). 컴파일 설정은 대응하는 Node 빌드와 같고 링크만 브라우저용.
#   build-wasm-web-bench          <- build-wasm-bench          (build-web.sh)
#   build-wasm32-web-bench        <- build-wasm32-bench        (memory64 끔, 4GB)
#   build-wasm-generic-web-bench  <- build-wasm-generic-bench  (SIMD 커널 없음)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
cd "${LLAMA_CPP:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/llama.cpp}"
J=${JOBS:-$(nproc)}
source "$HERE/../scripts/env.sh"; require_linux
source "$EMSDK/emsdk_env.sh" >/dev/null 2>&1 || true
check_versions emcc
WASM_COMMON=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_OPENMP=OFF -DLLAMA_OPENSSL=OFF -DLLAMA_CURL=OFF -DLLAMA_BUILD_HTML=OFF)
SIMD=(-DEMSCRIPTEN_SYSTEM_PROCESSOR=wasm)
PT=(-DCMAKE_C_FLAGS=-pthread -DCMAKE_CXX_FLAGS=-pthread)
WEB_LD="-pthread -sPTHREAD_POOL_SIZE=16 -sPTHREAD_POOL_SIZE_STRICT=0 -sPROXY_TO_PTHREAD=1 -sEXIT_RUNTIME=1 \
-sSTACK_SIZE=8388608 -sMAXIMUM_MEMORY=8GB -sENVIRONMENT=web,worker -sFORCE_FILESYSTEM=1 -sINVOKE_RUN=0 \
-sEXPORTED_RUNTIME_METHODS=FS,callMain"

bash "$HERE/build-web.sh"
emcmake cmake -B build-wasm32-web-bench "${WASM_COMMON[@]}" "${SIMD[@]}" "${PT[@]}" -DLLAMA_WASM_MEM64=OFF \
  -DCMAKE_EXE_LINKER_FLAGS="${WEB_LD/MAXIMUM_MEMORY=8GB/MAXIMUM_MEMORY=4GB}"
cmake --build build-wasm32-web-bench -j "$J" --target llama-bench
emcmake cmake -B build-wasm-generic-web-bench "${WASM_COMMON[@]}" "${PT[@]}" -DCMAKE_EXE_LINKER_FLAGS="$WEB_LD"
cmake --build build-wasm-generic-web-bench -j "$J" --target llama-bench
echo "SIMD 커널 포함 여부:"
for d in build-wasm-web-bench build-wasm32-web-bench build-wasm-generic-web-bench; do
  if grep -q arch/wasm/quants "$d/build.ninja"; then k=포함; else k=없음; fi
  printf "  %-30s arch/wasm/quants.c %s\n" "$d" "$k"
done
