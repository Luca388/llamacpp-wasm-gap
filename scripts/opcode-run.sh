#!/usr/bin/env bash
# wasm 명령어 분포 본측정: 프로파일 수집 -> 함수별 비중 -> 정적분포 가중합산
set -u
LL=${LLAMA_CPP:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/llama.cpp}
M=${WASM_STUDY:-$HOME/wasm-study}/models
P=${WASM_STUDY:-$HOME/wasm-study}/prof
S=$(cd "$(dirname "$0")" && pwd)
OUT=${WASM_STUDY:-$HOME/wasm-study}/results/opcode; mkdir -p "$OUT" "$P"
source "$S/env.sh"; require_linux
NODE=$(find_node) || exit 1
OBJDUMP=$(find_objdump) || exit 1
WASM=$LL/build-wasm-prof/bin/llama-bench.wasm
JS=$LL/build-wasm-prof/bin/llama-bench.js
T=${THREADS:-8}; PP=${PP:-512}; TG=${TG:-128}; REPS=${REPS:-3}

# 정적 디스어셈블리는 한 번만
[ -s "$P/disasm.txt" ] || { echo "디스어셈블 중..."; "$OBJDUMP" -d "$WASM" > "$P/disasm.txt" 2>/dev/null; }

for mdl in smollm2-135m-Q4_K_M qwen2.5-0.5b-Q4_K_M llama3.2-1b-Q4_K_M pure-llama1b-Q4_K pure-llama1b-IQ4_XS; do
  [ -f "$M/$mdl.gguf" ] || continue
  [ -s "$OUT/$mdl.txt" ] && { echo "skip $mdl"; continue; }
  d=$P/run-$mdl; rm -rf "$d"; mkdir -p "$d"; cd "$d"
  taskset -c ${PCORES:-0,2,4,6,8,10,12,14} "$NODE" --prof "$JS" -m "$M/$mdl.gguf" \
      -p $PP -n $TG -t $T -r $REPS -lm none >/dev/null 2>&1
  BIG=$(ls -S isolate-*.log 2>/dev/null | head -1)
  [ -n "$BIG" ] || { echo "FAIL $mdl (프로파일 없음)"; continue; }
  $NODE --prof-process "$BIG" > prof.txt 2>/dev/null
  python3 $S/prof-to-weights.py prof.txt > weights.csv 2> tier.txt
  { cat tier.txt; echo; echo "[상위 함수]";
    grep -E "JS: \*?[a-zA-Z_]" prof.txt | head -12; echo;
    python3 $S/opcode-hist.py --weights weights.csv < $P/disasm.txt; } > "$OUT/$mdl.txt"
  echo "OK   $mdl"
  cd /
done
echo "완료 -> $OUT"
