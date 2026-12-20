#!/usr/bin/env bash
# 측정 환경 공통: 측정에 쓴 도구 버전, 도구 위치 찾기, 플랫폼·버전 확인. 다른 스크립트에서 source 한다.
#
#   STRICT=1  버전이 측정 때와 다르면 경고 대신 멈춘다
#   NODE_BIN, OBJDUMP, WASM_OPT, EMSDK  도구 위치를 직접 지정

# ---- 측정 때 버전 (env/system-info.txt, data/raw/*/conditions.log) ----
PIN_LLAMA_CPP=4cbe8b070
PIN_EMSDK=6.0.9          # clang 24.0.0git, Node 24.19.0 이 함께 설치된다
PIN_NODE=v24.19.0
PIN_GCC=13.3.0           # Ubuntu 24.04 기본
PIN_CHROME=154.0.8037.57 # Chrome for Testing

EMSDK=${EMSDK:-$HOME/emsdk}

# wasm 실행용 Node: NODE_BIN -> emsdk 의 Node 24.19.0 -> emsdk_env.sh 가 정한 EMSDK_NODE -> PATH 의 node
find_node() {
  local c
  for c in "${NODE_BIN:-}" "$EMSDK/node/${PIN_NODE#v}_64bit/bin/node" "${EMSDK_NODE:-}" "$(command -v node 2>/dev/null)"; do
    [ -n "$c" ] && [ -x "$c" ] && { echo "$c"; return 0; }
  done
  echo "Node 를 찾지 못했다. emsdk $PIN_EMSDK 를 설치하거나 NODE_BIN=<node 경로> 를 지정할 것" >&2
  return 1
}

# 도구 찾기: <변수에 지정된 값> <기본 경로> <PATH 에서 찾을 이름>
find_tool() {
  local c
  for c in "$1" "$2" "$(command -v "$3" 2>/dev/null)"; do
    [ -n "$c" ] && [ -x "$c" ] && { echo "$c"; return 0; }
  done
  echo "$3 를 찾지 못했다" >&2
  return 1
}
find_objdump()  { find_tool "${OBJDUMP:-}"  "$HOME/wabt/bin/wasm-objdump" wasm-objdump; }
find_wasm_opt() { find_tool "${WASM_OPT:-}" "$EMSDK/upstream/bin/wasm-opt" wasm-opt; }

# 측정은 Linux x86-64 전용: taskset 으로 코어를 고정하고 /sys 에서 SMT·전력 상태를 읽는다
require_linux() {
  if [ "$(uname -s)" != Linux ] || [ "$(uname -m)" != x86_64 ]; then
    echo "이 측정 스크립트는 Linux x86-64 전용이다 (현재: $(uname -s) $(uname -m))." >&2
    echo "코어 고정(taskset)과 SMT·전력 상태(/sys)가 필요하다. 결과만 볼 때는 RESULTS.md 와 data/ 를 보면 된다." >&2
    exit 1
  fi
  command -v taskset >/dev/null || { echo "taskset 이 없다 (util-linux 패키지)" >&2; exit 1; }
}

# /sys 값 읽기, 없으면 "?" (VM·컨테이너에서는 없는 경우가 많다)
read_sys() { cat "$1" 2>/dev/null || echo "?"; }

# 버전 비교: <이름> <측정 때> <현재>. 다르면 경고, STRICT=1 이면 멈춘다
_pin_check() {
  if [ "$2" = "$3" ]; then
    printf "  %-10s %s\n" "$1" "$3"
  else
    printf "  %-10s %s  <- 측정 때는 %s\n" "$1" "${3:-없음}" "$2" >&2
    _PIN_DIFF=$((_PIN_DIFF+1))
  fi
}

# check_versions <도구...>  (gcc emcc node chrome 중 확인할 것). 빌드 스크립트는 컴파일러, 측정 스크립트는 실행 환경을 본다
check_versions() {
  _PIN_DIFF=0
  echo "도구 버전 확인 (측정 때와 비교):"
  local tool v node
  for tool in "$@"; do
    case $tool in
      gcc)    v=$(gcc -dumpfullversion 2>/dev/null || true); _pin_check gcc "$PIN_GCC" "$v" ;;
      emcc)   v=$(emcc --version 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
              _pin_check emcc "$PIN_EMSDK" "$v" ;;
      node)   v=; node=$(find_node 2>/dev/null) && v=$("$node" --version 2>/dev/null || true); _pin_check node "$PIN_NODE" "$v" ;;
      chrome) v=$("${CHROME:-false}" --version 2>/dev/null | grep -oE '[0-9]+(\.[0-9]+){3}' | head -1 || true)
              _pin_check chrome "$PIN_CHROME" "$v" ;;
    esac
  done
  if [ "$_PIN_DIFF" -gt 0 ]; then
    if [ "${STRICT:-0}" = 1 ]; then echo "STRICT=1: 버전이 측정 때와 달라 멈춘다" >&2; exit 1; fi
    echo "  경고: 버전 $_PIN_DIFF 개가 측정 때와 다르다. 결과가 달라질 수 있다 (멈추려면 STRICT=1)" >&2
  fi
}
