#!/usr/bin/env bash
# Chrome 검증 최소 세트 (RESULTS 13절). Node.js 에서 분석한 핵심 결론이 Chrome 에서도 유지되는지 본다.
#   1 simd     Llama-3.2-1B 순수 Q4_K, SIMD 커널 켬/끔 (3-2절)      순서 on off off on
#   2 wasm32   순수 Q4_K, IQ4_XS 의 wasm64 / wasm32 (9절)             순서 64 32 32 64
#              (Q4_K 의 wasm64 는 1 의 on 두 번을 같이 쓴다)
#   3 threads  Qwen2.5-0.5B 1/2/4/8 스레드 (5절)
#   4 numerics 모델 4종 greedy 128 토큰이 Node 와 같은지 (10절)
# 모두 llama-bench -p 512 -n 128 -r 10 -t 8 -lm none -o json (스레드 단계만 -t 가변). 결과: $OUTDIR/
# 필요: CHROME, puppeteer-core (이 폴더), build-web-all.sh 의 웹 빌드. SMT 끔, 다른 작업 없이.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
LL=${LLAMA_CPP:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/llama.cpp}; WS=${WASM_STUDY:-$HOME/wasm-study}; M=$WS/models
source "$HERE/../scripts/env.sh"; require_linux; check_versions node chrome
NODE=$(find_node) || exit 1
OUT=${OUTDIR:-$WS/results/chrome-validation}; mkdir -p "$OUT"
STEPS=${STEPS:-"1 2 3 4"}
P8=${PCORES:-0,2,4,6,8,10,12,14}
cpus_for() { echo "$P8" | cut -d, -f1-"$1"; }
FAILS=0
{ echo "date: $(date -Is)"; echo "smt: $(read_sys /sys/devices/system/cpu/smt/control)";
  echo "governor: $(read_sys /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor)"; echo "chrome: $($CHROME --version)";
  echo "node: $($NODE --version) v8 $($NODE -p process.versions.v8)"; echo "steps: $STEPS"; } >> "$OUT/conditions.log"

# run <출력 json> <빌드 디렉토리> <스레드> <모델>   결과가 이미 있으면 건너뛴다
run() {
  local out=$OUT/$1 bdir=$2 t=$3 model=$4
  if [ -s "$out" ]; then echo "  skip  $1"; return; fi
  local s=$SECONDS
  if BIN_DIR=$LL/$bdir/bin taskset -c "$(cpus_for "$t")" node "$HERE/run-chrome.mjs" "$model.gguf" "$out.tmp" \
       -p 512 -n 128 -r 10 -t "$t" -lm none -o json >/dev/null 2>"$out.err" && [ -s "$out.tmp" ]; then
    mv "$out.tmp" "$out"; mv "$out.tmp.meta" "$out.meta"; rm -f "$out.err"
    echo "  OK    $1 ($((SECONDS-s))s): $(python3 -c 'import json,sys
for r in json.load(open(sys.argv[1])):
    n=r["n_prompt"] or r["n_gen"]; print(("tg" if r["n_gen"] else "pp"), round(n*1e9/r["avg_ns"],2), end="  ")' "$out")"
  else
    echo "  FAIL  $1 ($((SECONDS-s))s): $(tail -c 300 "$out.err")"; FAILS=$((FAILS+1)); rm -f "$out.tmp"
  fi
}
has() { case " $STEPS " in *" $1 "*) return 0;; *) return 1;; esac; }

echo "예열"; taskset -c $P8 "$NODE" "$LL/build-wasm-bench/bin/llama-bench.js" -m "$M/tinyllama-1.1b-Q4_K_M.gguf" -p 512 -n 0 -r 4 -t 8 -lm none >/dev/null 2>&1 || true

if has 1 || has 2; then echo "== 1 SIMD 커널 켬/끔 + 2 wasm32 (Q4_K)"
  run q4k-simd-on-r1.json    build-wasm-web-bench         8 pure-llama1b-Q4_K
  run q4k-simd-off-r1.json   build-wasm-generic-web-bench 8 pure-llama1b-Q4_K
  run q4k-wasm32-r1.json     build-wasm32-web-bench       8 pure-llama1b-Q4_K
  run q4k-wasm32-r2.json     build-wasm32-web-bench       8 pure-llama1b-Q4_K
  run q4k-simd-off-r2.json   build-wasm-generic-web-bench 8 pure-llama1b-Q4_K
  run q4k-simd-on-r2.json    build-wasm-web-bench         8 pure-llama1b-Q4_K
fi
if has 2; then echo "== 2 wasm32 (IQ4_XS)"
  run iq4xs-wasm64-r1.json   build-wasm-web-bench         8 pure-llama1b-IQ4_XS
  run iq4xs-wasm32-r1.json   build-wasm32-web-bench       8 pure-llama1b-IQ4_XS
  run iq4xs-wasm32-r2.json   build-wasm32-web-bench       8 pure-llama1b-IQ4_XS
  run iq4xs-wasm64-r2.json   build-wasm-web-bench         8 pure-llama1b-IQ4_XS
fi
if has 3; then echo "== 3 스레드 (Qwen2.5-0.5B)"
  for t in 1 2 4 8; do run qwen-t$t.json build-wasm-web-bench $t qwen2.5-0.5b-Q4_K_M; done
fi
if has 4; then echo "== 4 계산 결과 (greedy)"
  if [ ! -s "$OUT/numerics/raw.jsonl" ]; then
    GREEDY=1 REPS=1 BUILDS='wasm chrome' OUTDIR=$OUT/numerics python3 "$HERE/run-e2e-chrome.py" | tail -1 || FAILS=$((FAILS+1))
  fi
fi
echo "완료 (실패 $FAILS)"; exit $((FAILS>0))
