#!/usr/bin/env bash
# e2e.cpp 를 Chrome 용으로 빌드한다. 컴파일과 링크할 라이브러리는 Node 용 e2e.js(e2e/build-e2e.sh)와 같고
# (build-wasm-bench, wasm64), 링크 설정만 브라우저용으로 바꾼다 (build-web.sh 와 같은 방식):
#   MEMFS(-sFORCE_FILESYSTEM=1), main 을 워커에서 실행(-sPROXY_TO_PTHREAD=1), 페이지가 callMain 으로 시작.
# 결과: $WASM_STUDY/e2e-bin/e2e-web.{js,wasm}
set -euo pipefail
LL=${LLAMA_CPP:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/llama.cpp}; WS=${WASM_STUDY:-$HOME/wasm-study}
SRC=$(cd "$(dirname "$0")/../e2e" && pwd); OUT=$WS/e2e-bin; mkdir -p "$OUT"
INC=(-I"$LL/include" -I"$LL/ggml/include")
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd)/env.sh"; require_linux
source "$EMSDK/emsdk_env.sh" >/dev/null 2>&1 || true
check_versions emcc
W=$LL/build-wasm-bench
em++ -pthread -O3 -DNDEBUG -std=gnu++17 -sMEMORY64=1 -DGGML_USE_CPU "${INC[@]}" -c "$SRC/e2e.cpp" -o "$OUT/e2e-web.o"
em++ -pthread -O3 -DNDEBUG -pthread -sPTHREAD_POOL_SIZE=16 -sPTHREAD_POOL_SIZE_STRICT=0 -sPROXY_TO_PTHREAD=1 \
    -sEXIT_RUNTIME=1 -sSTACK_SIZE=8388608 -sMAXIMUM_MEMORY=8GB -sMEMORY64=1 -sALLOW_MEMORY_GROWTH=1 \
    -sENVIRONMENT=web,worker -sFORCE_FILESYSTEM=1 -sINVOKE_RUN=0 -sEXPORTED_RUNTIME_METHODS=FS,callMain \
    "$OUT/e2e-web.o" -o "$OUT/e2e-web.js" \
    "$W/src/libllama.a" "$W/ggml/src/libggml.a" "$W/ggml/src/libggml-cpu.a" "$W/ggml/src/libggml-base.a" -lm
rm -f "$OUT/e2e-web.o"
ls -l "$OUT"/e2e-web.*
