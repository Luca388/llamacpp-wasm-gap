#!/usr/bin/env bash
# Chrome 측정용 llama-bench 웹 빌드. 컴파일 설정은 build-wasm-bench 와 같고(SIMD 커널, pthread, memory64),
# 링크 설정만 브라우저용으로 바꾼다:
#   -sNODERAWFS=1 대신 MEMFS(-sFORCE_FILESYSTEM=1)   : 페이지가 모델을 fetch 해서 메모리 파일시스템에 쓴다
#   -sPROXY_TO_PTHREAD=1                          : main() 을 워커에서 실행 (실제 웹 추론 앱과 같은 구조, 페이지 스레드 비차단)
#   -sINVOKE_RUN=0 + callMain                     : 모델을 쓴 뒤 페이지가 인자를 넘겨 실행
set -euo pipefail
cd "${LLAMA_CPP:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/llama.cpp}"
J=${JOBS:-$(nproc)}
WASM_COMMON=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_OPENMP=OFF -DLLAMA_OPENSSL=OFF -DLLAMA_CURL=OFF -DLLAMA_BUILD_HTML=OFF)
SIMD=(-DEMSCRIPTEN_SYSTEM_PROCESSOR=wasm)
PT=(-DCMAKE_C_FLAGS=-pthread -DCMAKE_CXX_FLAGS=-pthread)
WEB_LD="-pthread -sPTHREAD_POOL_SIZE=16 -sPTHREAD_POOL_SIZE_STRICT=0 -sPROXY_TO_PTHREAD=1 -sEXIT_RUNTIME=1 \
-sSTACK_SIZE=8388608 -sMAXIMUM_MEMORY=8GB -sENVIRONMENT=web,worker -sFORCE_FILESYSTEM=1 -sINVOKE_RUN=0 \
-sEXPORTED_RUNTIME_METHODS=FS,callMain"
emcmake cmake -B build-wasm-web-bench "${WASM_COMMON[@]}" "${SIMD[@]}" "${PT[@]}" -DCMAKE_EXE_LINKER_FLAGS="$WEB_LD"
cmake --build build-wasm-web-bench -j "$J" --target llama-bench
grep -q arch/wasm/quants build-wasm-web-bench/build.ninja && echo "arch/wasm/quants.c 포함" || { echo "SIMD 커널 누락"; exit 1; }
