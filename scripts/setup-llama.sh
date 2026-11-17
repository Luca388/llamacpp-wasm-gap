#!/usr/bin/env bash
# llama.cpp 서브모듈(llama.cpp/, 커밋 4cbe8b070)을 받고 측정용 패치를 적용한다.
# 여러 번 실행해도 된다 (이미 적용된 패치는 건너뛴다).
#
#   scripts/setup-llama.sh
#
# LLAMA_CPP 를 지정하면 서브모듈 대신 그 경로의 llama.cpp 에 패치를 적용한다.
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
PATCH=$ROOT/patches/llama.cpp-benchmark-enable.patch
PIN=4cbe8b070

if [ -z "${LLAMA_CPP:-}" ]; then
  git -C "$ROOT" submodule update --init llama.cpp
  LL=$ROOT/llama.cpp
else
  LL=$LLAMA_CPP
fi

head=$(git -C "$LL" rev-parse --short=9 HEAD)
[ "$head" = "$PIN" ] || echo "경고: $LL 의 커밋이 $head 이다 (측정은 $PIN)" >&2

if git -C "$LL" apply --reverse --check "$PATCH" 2>/dev/null; then
  echo "패치 이미 적용됨: $LL"
else
  git -C "$LL" apply "$PATCH"
  echo "패치 적용: $LL"
fi
git -C "$LL" diff --stat
echo "다음: scripts/build-all.sh"
