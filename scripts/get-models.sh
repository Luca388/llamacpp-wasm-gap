#!/usr/bin/env bash
# 측정에 쓴 GGUF 를 받는다. 리비전을 고정하고 SHA-256 을 검증한다.
#   Hugging Face 파일별 SHA-256 과 models.sha256 이 일치함을 확인했다 (2026-09).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
M=${WASM_STUDY:-$HOME/wasm-study}/models; mkdir -p "$M"
HF=https://huggingface.co
# 저장소|리비전(커밋)|원격 파일명|로컬 파일명
FILES=(
  "bartowski/SmolLM2-135M-Instruct-GGUF|09816acd5d99df7be770d85ea30822623dab342c|SmolLM2-135M-Instruct-Q4_K_M.gguf|smollm2-135m-Q4_K_M.gguf"
  "bartowski/Qwen2.5-0.5B-Instruct-GGUF|41ba88dbac95fed2528c92514c131d73eb5a174b|Qwen2.5-0.5B-Instruct-Q4_K_M.gguf|qwen2.5-0.5b-Q4_K_M.gguf"
  "TheBloke/TinyLlama-1.1B-Chat-v1.0-GGUF|52e7645ba7c309695bec7ac98f4f005b139cf465|tinyllama-1.1b-chat-v1.0.Q4_K_M.gguf|tinyllama-1.1b-Q4_K_M.gguf"
  "bartowski/Llama-3.2-1B-Instruct-GGUF|067b946cf014b7c697f3654f621d577a3e3afd1c|Llama-3.2-1B-Instruct-Q4_K_M.gguf|llama3.2-1b-Q4_K_M.gguf"
  "bartowski/Llama-3.2-1B-Instruct-GGUF|067b946cf014b7c697f3654f621d577a3e3afd1c|Llama-3.2-1B-Instruct-f16.gguf|llama3.2-1b-f16.gguf"
)
for e in "${FILES[@]}"; do
  IFS='|' read -r repo rev remote local <<< "$e"
  if [ ! -s "$M/$local" ]; then
    curl -L --fail --retry 3 -o "$M/$local.part" "$HF/$repo/resolve/$rev/$remote"
    mv "$M/$local.part" "$M/$local"
  fi
done
echo "=== SHA-256 검증 ==="
( cd "$M" && grep -E "  ($(printf '%s|' smollm2-135m-Q4_K_M qwen2.5-0.5b-Q4_K_M tinyllama-1.1b-Q4_K_M llama3.2-1b-Q4_K_M llama3.2-1b-f16 | sed 's/|$//'))\.gguf$" "$HERE/../models.sha256" | sha256sum -c - )
echo "다음: scripts/make-pure-quants.sh 로 순수 양자화 9종 생성"
