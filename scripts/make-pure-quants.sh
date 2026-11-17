#!/usr/bin/env bash
# Llama-3.2-1B f16 에서 "순수" 단일 양자화 모델 9종을 만든다 (llama-quantize --pure).
#   배포 GGUF 는 이름과 달리 여러 양자화가 섞여 있어 양자화별 비교에 쓸 수 없다.
#   Llama-3.2-1B 는 텐서 행 길이가 전부 256 의 배수(2048, 8192)라 K-quant 가 대체 없이 적용된다.
#   (Qwen2.5-0.5B 는 896 이라 --pure 를 줘도 78.8% 가 다른 타입으로 대체된다 — 쓰지 않는다)
# 같은 llama.cpp 커밋(4cbe8b070)에서 결과는 바이트 단위로 재현된다 (models.sha256 으로 검증).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
M=${WASM_STUDY:-$HOME/wasm-study}/models
Q=${LLAMA_CPP:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/llama.cpp}/build-cpu/bin/llama-quantize
SRC=$M/llama3.2-1b-f16.gguf
[ -f "$SRC" ] || { echo "$SRC 없음 — scripts/get-models.sh 먼저"; exit 1; }
for t in Q4_0 Q4_1 Q5_0 Q4_K Q5_K Q6_K Q8_0 IQ4_NL IQ4_XS; do
  out=$M/pure-llama1b-$t.gguf
  [ -s "$out" ] && { echo "skip $t"; continue; }
  "$Q" --pure "$SRC" "$out" "$t" > /dev/null
  echo "OK   $t"
done
echo "=== SHA-256 검증 ==="
( cd "$M" && grep "  pure-llama1b-" "$HERE/../models.sha256" | sha256sum -c - )
