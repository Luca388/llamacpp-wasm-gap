#!/usr/bin/env bash
# e2e.cpp 를 측정에 쓴 라이브러리와 같은 빌드에 링크한다.
#   native: build-cpu-pool 의 공유 라이브러리 (논문 기준선)
#   wasm  : build-wasm-bench 의 정적 라이브러리, llama-bench.js 와 같은 컴파일·링크 옵션 (wasm64)
#   wasm32: build-wasm32-bench, 같은 옵션에서 memory64 만 끔 (4GB 한도)
# 결과: $WASM_STUDY/e2e-bin/{e2e-native, e2e.js/.wasm, e2e32.js/.wasm}
set -euo pipefail
LL=${LLAMA_CPP:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/llama.cpp}; WS=${WASM_STUDY:-$HOME/wasm-study}
SRC=$(cd "$(dirname "$0")" && pwd); OUT=$WS/e2e-bin; mkdir -p "$OUT"
INC=(-I"$LL/include" -I"$LL/ggml/include")

N=$LL/build-cpu-pool/bin
c++ -O3 -DNDEBUG -std=gnu++17 -DGGML_BACKEND_SHARED -DGGML_SHARED -DLLAMA_SHARED "${INC[@]}" \
    "$SRC/e2e.cpp" -o "$OUT/e2e-native" -Wl,-rpath,"$N" \
    "$N/libllama.so" "$N/libggml.so" "$N/libggml-cpu.so" "$N/libggml-base.so"

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd)/env.sh"; require_linux
source "$EMSDK/emsdk_env.sh" >/dev/null 2>&1 || true
check_versions gcc emcc
W=$LL/build-wasm-bench
em++ -pthread -O3 -DNDEBUG -std=gnu++17 -sMEMORY64=1 -DGGML_USE_CPU "${INC[@]}" -c "$SRC/e2e.cpp" -o "$OUT/e2e.o"
em++ -pthread -O3 -DNDEBUG -pthread -sPTHREAD_POOL_SIZE=16 -sPTHREAD_POOL_SIZE_STRICT=0 -sNODERAWFS=1 \
    -sEXIT_RUNTIME=1 -sSTACK_SIZE=8388608 -sMAXIMUM_MEMORY=8GB -sMEMORY64=1 -sALLOW_MEMORY_GROWTH=1 \
    --pre-js "$SRC/pre.js" "$OUT/e2e.o" -o "$OUT/e2e.js" \
    "$W/src/libllama.a" "$W/ggml/src/libggml.a" "$W/ggml/src/libggml-cpu.a" "$W/ggml/src/libggml-base.a" -lm
rm -f "$OUT/e2e.o"

W32=$LL/build-wasm32-bench
em++ -pthread -O3 -DNDEBUG -std=gnu++17 -DGGML_USE_CPU "${INC[@]}" -c "$SRC/e2e.cpp" -o "$OUT/e2e32.o"
em++ -pthread -O3 -DNDEBUG -pthread -sPTHREAD_POOL_SIZE=16 -sPTHREAD_POOL_SIZE_STRICT=0 -sNODERAWFS=1 \
    -sEXIT_RUNTIME=1 -sSTACK_SIZE=8388608 -sMAXIMUM_MEMORY=4GB -sALLOW_MEMORY_GROWTH=1 \
    --pre-js "$SRC/pre.js" "$OUT/e2e32.o" -o "$OUT/e2e32.js" \
    "$W32/src/libllama.a" "$W32/ggml/src/libggml.a" "$W32/ggml/src/libggml-cpu.a" "$W32/ggml/src/libggml-base.a" -lm
rm -f "$OUT/e2e32.o"
ls -l "$OUT"
