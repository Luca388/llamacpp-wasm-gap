#!/usr/bin/env bash
# Node.js vs Chrome: 같은 소스·컴파일 설정의 llama-bench 를 두 실행 환경에서 교차(ABBA) 순서로 잰다.
#   Node  : build-wasm-bench (NODERAWFS)        ~/emsdk 의 Node 24.19.0
#   Chrome: build-wasm-web-bench (MEMFS, PROXY_TO_PTHREAD), Chrome for Testing headless
# 필요: CHROME=<chrome 실행 파일>, puppeteer-core 가 설치된 node_modules (NODE_PATH 또는 이 폴더)
# 조건: SMT 끔 권장, P코어 8개 고정. 결과: $OUTDIR/<env>-<model>-r<round>.json (+ .meta)
# 주의: decode 는 스핀 배리어라 벤치 코어에 다른 프로세스가 끼면 크게 흔들린다. 다른 작업(htop 등)을 멈추고 돌릴 것.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
LL=${LLAMA_CPP:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/llama.cpp}; M=${MODELS:-$HOME/wasm-study/models}
source "$HERE/../scripts/env.sh"; require_linux; check_versions node chrome
NODE=$(find_node) || exit 1
OUTDIR=${OUTDIR:-$HOME/wasm-study/results/chrome}; mkdir -p "$OUTDIR"
CPUS=${PCORES:-0,2,4,6,8,10,12,14}
ARGS=(-p ${PP:-512} -n ${TG:-128} -r ${REPS:-10} -t 8 -lm none -o json)   # json: 반복별 값(samples_ns)이 남는다
MODELS_LIST=${ONLY:-"smollm2-135m-Q4_K_M qwen2.5-0.5b-Q4_K_M tinyllama-1.1b-Q4_K_M llama3.2-1b-Q4_K_M"}
{ echo "date: $(date -Is)"; echo "smt: $(read_sys /sys/devices/system/cpu/smt/control)"; echo "governor: $(read_sys /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor)";
  echo "node: $($NODE --version) v8 $($NODE -p process.versions.v8)"; echo "args: ${ARGS[*]}"; } >> "$OUTDIR/conditions.log"
run_node()   { taskset -c $CPUS "$NODE" "$LL/build-wasm-bench/bin/llama-bench.js" -m "$M/$1.gguf" "${ARGS[@]}" 2>/dev/null | grep -v "search path" > "$2"; }
run_chrome() { taskset -c $CPUS node "$HERE/run-chrome.mjs" "$1.gguf" "$2" "${ARGS[@]}"; }
# 예열: 전력 제한(PL1) 지속 상태로 만든다 (결과 버림)
echo "예열"; taskset -c $CPUS "$NODE" "$LL/build-wasm-bench/bin/llama-bench.js" -m "$M/tinyllama-1.1b-Q4_K_M.gguf" -p 512 -n 0 -r 4 -t 8 -lm none >/dev/null 2>&1 || true
for m in $MODELS_LIST; do
  for step in "node 1" "chrome 1" "chrome 2" "node 2"; do
    set -- $step; out="$OUTDIR/$1-$m-r$2.json"; s=$SECONDS
    if [ "$1" = node ]; then run_node "$m" "$out"; else run_chrome "$m" "$out"; fi
    echo "  $1 $m r$2 ($((SECONDS-s))s): $(python3 -c 'import json,sys,statistics as st
for r in json.load(open(sys.argv[1])):
    t=r["n_gen"] and "tg" or "pp"; v=[ (r["n_prompt"] or r["n_gen"])*1e9/x for x in r["samples_ns"]]
    print(f"{t} mean {st.mean(v):.1f} cv {100*st.stdev(v)/st.mean(v):.1f}% med {st.median(v):.1f}", end="  ")' "$out")"
  done
done
echo 완료
