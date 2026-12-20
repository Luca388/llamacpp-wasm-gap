#!/usr/bin/env bash
# llama-bench 는 -ctk/-ctv 로 f32 를 받지 않는다 (ggml_type_from_name 목록에 없음).
# 기존 측정 빌드를 건드리지 않도록 llama-bench.cpp 만 복사해 f32 를 추가하고,
# 측정에 쓴 build-cpu-pool / build-wasm-bench 의 라이브러리에 그대로 링크한 별도 바이너리를 만든다.
# 결과: $WASM_STUDY/kvf32-bin/{llama-bench-native, llama-bench.js, llama-bench.wasm}
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"; require_linux
source "$EMSDK/emsdk_env.sh" >/dev/null 2>&1 || true
check_versions gcc emcc
LL=${LLAMA_CPP:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/llama.cpp}; WS=${WASM_STUDY:-$HOME/wasm-study}
OUT=$WS/kvf32-bin; mkdir -p "$OUT"
SRC=$OUT/llama-bench.cpp
cp "$LL/tools/llama-bench/llama-bench.cpp" "$SRC"
python3 - "$SRC" <<'PY'
import sys
f=sys.argv[1]; s=open(f).read()
a='static ggml_type ggml_type_from_name(const std::string & s) {\n'
assert s.count(a)==1
s=s.replace(a, a+'    if (s == "f32") {\n        return GGML_TYPE_F32;\n    }\n')
open(f,'w').write(s)
PY
INC=(-I"$LL/tools/llama-bench" -I"$LL/common/." -I"$LL/vendor/nlohmann/.." -I"$LL/vendor/sheredom/.." -I"$LL/include" -I"$LL/ggml/include")

N=$LL/build-cpu-pool
c++ -DGGML_BACKEND_SHARED -DGGML_SHARED -DGGML_USE_CPU -DLLAMA_SHARED -DLLAMA_SUBPROCESS "${INC[@]}" -O3 -DNDEBUG -fPIC \
    -c "$SRC" -o "$OUT/llama-bench-native.o"
c++ -O3 -DNDEBUG "$N/tools/llama-bench/CMakeFiles/llama-bench.dir/main.cpp.o" "$OUT/llama-bench-native.o" -o "$OUT/llama-bench-native" \
    -Wl,-rpath,"$N/bin" "$N/bin/libllama-common.so.0.3.0" "$N/common/libllama-common-base.a" "$N/bin/libllama.so.0.3.0" \
    "$N/bin/libggml.so.0.22.0" "$N/bin/libggml-cpu.so.0.22.0" "$N/bin/libggml-base.so.0.22.0"

source "$EMSDK/emsdk_env.sh" >/dev/null 2>&1 || true
W=$LL/build-wasm-bench
em++ -DGGML_USE_CPU "${INC[@]}" -pthread -O3 -DNDEBUG -std=gnu++17 -sMEMORY64=1 -c "$SRC" -o "$OUT/llama-bench-wasm.o"
em++ -pthread -O3 -DNDEBUG -pthread -sPTHREAD_POOL_SIZE=16 -sPTHREAD_POOL_SIZE_STRICT=0 -sNODERAWFS=1 -sEXIT_RUNTIME=1 \
    -sSTACK_SIZE=8388608 -sMAXIMUM_MEMORY=8GB -sMEMORY64=1 -sALLOW_MEMORY_GROWTH=1 \
    "$W/tools/llama-bench/CMakeFiles/llama-bench.dir/main.cpp.o" "$OUT/llama-bench-wasm.o" -o "$OUT/llama-bench.js" \
    "$W/common/libllama-common.a" "$W/common/libllama-common-base.a" "$W/vendor/cpp-httplib/libcpp-httplib.a" \
    "$W/src/libllama.a" "$W/ggml/src/libggml.a" "$W/ggml/src/libggml-cpu.a" "$W/ggml/src/libggml-base.a" -lm
rm -f "$OUT"/*.o
ls -l "$OUT"
