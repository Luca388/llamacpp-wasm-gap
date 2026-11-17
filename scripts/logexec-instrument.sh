#!/usr/bin/env bash
# Emscripten 빌드 산출물(X.js + X.wasm) 을 명령어 실행 계측본(X-inst.js + X-inst.wasm) 으로 만든다.
#
#   logexec-instrument.sh <빌드 bin 디렉토리> <이름>        예) ... build-wasm-prof/bin llama-bench
#
# 결과:
#   <이름>-inst.wasm, <이름>-inst.js       실행하면 LOGEXEC_OUT 에 블록별 실행 횟수가 남는다
#   <이름>-inst-disasm.txt                  디스어셈블리
#   <이름>-inst-regions.csv                 블록별 명령어 구성표 (logexec-join.py 입력)
#
# 필요: emsdk (wasm-opt), wabt (wasm-objdump). 빌드 시 --profiling-funcs 를 주면 함수 이름이 남는다.
set -euo pipefail
DIR=$1; NAME=$2
HERE=$(cd "$(dirname "$0")" && pwd)
WASM_OPT=${WASM_OPT:-$HOME/emsdk/upstream/bin/wasm-opt}
OBJDUMP=${OBJDUMP:-$HOME/wabt/bin/wasm-objdump}
cd "$DIR"
"$WASM_OPT" -g --log-execution "$NAME.wasm" -o "$NAME-inst.wasm" \
  --enable-simd --enable-memory64 --enable-bulk-memory --enable-nontrapping-float-to-int \
  --enable-sign-ext --enable-mutable-globals --enable-reference-types --enable-multivalue \
  --enable-exception-handling --enable-threads
IDX=$("$OBJDUMP" -x "$NAME-inst.wasm" | grep -oP 'func\[\K\d+(?=\] sig=\d+ <[^>]*log_execution)')
[ -n "$IDX" ] || { echo "log_execution import 를 못 찾음"; exit 1; }
python3 "$HERE/logexec-patch-js.py" "$NAME.js" "$NAME.wasm" "$NAME-inst.wasm" "$NAME-inst.js"
"$OBJDUMP" -d "$NAME-inst.wasm" > "$NAME-inst-disasm.txt"
python3 "$HERE/logexec-regions.py" "$NAME-inst-disasm.txt" "$IDX" > "$NAME-inst-regions.csv"
echo "완료: log_execution 함수 인덱스 = $IDX"
echo "실행 예: LOGEXEC_OUT=out.csv node $DIR/$NAME-inst.js <인자...>"
echo "분석 예: python3 $HERE/logexec-join.py $DIR/$NAME-inst-regions.csv out.csv"
