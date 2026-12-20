#!/usr/bin/env bash
# 벤치마크 스크립트 공통 함수. 다른 스크립트에서 source 한다.
set -uo pipefail

LL=${LLAMA_CPP:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/llama.cpp}
WS=${WASM_STUDY:-$HOME/wasm-study}
M=$WS/models
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"
require_linux
check_versions node >&2
NODE=$(find_node) || NODE=node   # 못 찾으면 wasm 측정만 실패로 센다

# 스레드 수 -> 고정할 코어. PCORES (쉼표 구분, 기본은 i7-14700F 의 P코어 물리코어 8개) 의 앞에서 N개.
# 다른 CPU 에서는 서로 다른 물리코어 8개를 지정한다. 예: PCORES=0,1,2,3,4,5,6,7
PCORES=${PCORES:-0,2,4,6,8,10,12,14}
cpus_for() {
  case $1 in
    1|2|4|8) ;;
    *) echo "지원하지 않는 스레드 수: $1" >&2; return 1 ;;
  esac
  local n; n=$(echo "$PCORES" | tr ',' '\n' | grep -c .)
  [ "$n" -ge "$1" ] || { echo "PCORES 에 코어가 $n 개뿐이다 ($1 개 필요): $PCORES" >&2; return 1; }
  echo "$PCORES" | cut -d, -f1-"$1"
}

# 결과 파일이 온전한가: 헤더 + pp 1행 + tg 1행
csv_complete() {
  [ -f "$1" ] || return 1
  local pp tg
  pp=$(awk -F, 'NR>1{gsub(/"/,""); if ($34+0>0) n++} END{print n+0}' "$1")
  tg=$(awk -F, 'NR>1{gsub(/"/,""); if ($35+0>0) n++} END{print n+0}' "$1")
  [ "$pp" -eq 1 ] && [ "$tg" -eq 1 ]
}

# 실행 환경: CPU·전력·스케줄링과 성능에 영향을 주는 환경 변수.
# 조건 지문(.meta)과 conditions.log 양쪽에 쓴다. 읽을 수 없는 값은 "?" 로 남긴다.
env_fingerprint() {
  local c=/sys/devices/system/cpu r=/sys/class/powercap/intel-rapl:0
  _rd() { read_sys "$1"; }
  echo "cpu_model=$(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2- | sed 's/^ *//')"
  echo "kernel=$(uname -r)"
  echo "smt=$(_rd $c/smt/control)"
  echo "governor=$(cat $c/cpu*/cpufreq/scaling_governor 2>/dev/null | sort -u | paste -sd/)"
  echo "epp=$(cat $c/cpu*/cpufreq/energy_performance_preference 2>/dev/null | sort -u | paste -sd/)"
  echo "pstate=$(_rd $c/intel_pstate/status) no_turbo=$(_rd $c/intel_pstate/no_turbo)"
  echo "rapl_pl1_uw=$(_rd $r/constraint_0_power_limit_uw) rapl_pl2_uw=$(_rd $r/constraint_1_power_limit_uw)"
  echo "env: $( (env | grep -E '^(OMP_|GOMP_|KMP_|NODE_OPTIONS=|LD_PRELOAD=|LD_LIBRARY_PATH=)' || true) | sort | paste -sd' ')"
}

# 측정 조건 지문: 결과 CSV 옆에 <csv>.meta 로 저장한다.
# 측정 인자, 런처(노드 버전 포함), 바이너리와 그것이 불러오는 공유 라이브러리
# (native 는 llama-bench 본체가 작고 연산은 libggml-cpu.so 등에 있다), 모델의 SHA-256,
# 실행 환경(env_fingerprint)이 모두 같아야 기존 결과를 재사용한다.
# CSV 자체에는 반복 횟수·파일 해시·환경이 없어서 따로 둔다.
bench_meta() { # <스레드> <런처> <바이너리> <모델> [추가 인자...]
  local t=$1 launcher=$2 bin=$3 model=$4; shift 4
  local f
  echo "pp=$PP tg=$TG reps=$REPS threads=$t cpus=$(cpus_for "$t") lm=none extra=$*"
  echo "launcher=$launcher"
  [ -n "$launcher" ] && echo "launcher_version=$(${launcher%% *} --version 2>/dev/null)"
  for f in "$bin" "${bin%.js}.wasm"; do
    [ -f "$f" ] && echo "bin_sha256=$(sha256sum "$f" | cut -d' ' -f1) $(basename "$f")"
  done
  if [ -z "$launcher" ]; then # native: 동적 링크된 라이브러리 전부 (libggml*, libgomp, libc 등)
    ldd "$bin" 2>/dev/null | awk '/=> \//{print $3}' | while read -r f; do
      echo "lib_sha256=$(sha256sum "$(readlink -f "$f")" | cut -d' ' -f1) $(basename "$f")"
    done | sort
  fi
  echo "model_sha256=$(sha256sum "$model" | cut -d' ' -f1) $(basename "$model")"
  env_fingerprint
}

# 실패 집계. 스크립트 끝에서 bench_finish 로 종료 코드를 정한다.
BENCH_FAILS=0; BENCH_OK=0; BENCH_SKIP=0

# run_bench <출력 csv> <스레드> <런처(빈 문자열 가능)> <바이너리> <모델> [추가 llama-bench 인자...]
# - 임시 파일에 쓰고, pp/tg 두 행이 모두 있을 때만 결과로 확정한다 (조건 지문 .meta 함께 저장)
# - 온전한 결과가 있고 조건 지문까지 같을 때만 건너뛴다
# - 결과는 있는데 지문이 없거나 다르면 덮어쓰지 않고 실패로 센다 (새 OUTDIR 을 쓸 것)
run_bench() {
  local out=$1 t=$2 launcher=$3 bin=$4 model=$5; shift 5
  local name; name=$(basename "$out" .csv)
  [ -f "$model" ] || { echo "  없음  $model"; BENCH_FAILS=$((BENCH_FAILS+1)); return 1; }
  [ -f "$bin" ]   || { echo "  빌드없음 $bin"; BENCH_FAILS=$((BENCH_FAILS+1)); return 1; }
  local cpus; cpus=$(cpus_for "$t") || { BENCH_FAILS=$((BENCH_FAILS+1)); return 1; }
  local meta; meta=$(bench_meta "$t" "$launcher" "$bin" "$model" "$@")
  if csv_complete "$out"; then
    if [ -f "$out.meta" ] && [ "$(cat "$out.meta")" = "$meta" ]; then
      echo "  skip  $name"; BENCH_SKIP=$((BENCH_SKIP+1)); return 0
    fi
    echo "  조건불일치 $name (기존 결과의 .meta 가 없거나 현재 조건과 다름. 새 OUTDIR 을 쓸 것)"
    [ -f "$out.meta" ] && diff "$out.meta" <(echo "$meta") | grep '^[<>]' | head -6 | sed 's/^/        /'
    BENCH_FAILS=$((BENCH_FAILS+1)); return 1
  fi
  rm -f "$out" "$out.meta"
  local tmp="$out.tmp" s=$SECONDS rc
  # shellcheck disable=SC2086
  taskset -c "$cpus" $launcher "$bin" -m "$model" -p "$PP" -n "$TG" -t "$t" -r "$REPS" \
      -lm none -o csv "$@" 2>/dev/null | grep -v "search path" > "$tmp"
  rc=$?
  if [ $rc -eq 0 ] && csv_complete "$tmp"; then
    mv "$tmp" "$out"; echo "$meta" > "$out.meta"
    echo "  OK    $name ($((SECONDS-s))초)"; BENCH_OK=$((BENCH_OK+1))
  else
    echo "  FAIL  $name (종료코드 $rc, pp/tg 행 불완전)"; rm -f "$tmp"
    BENCH_FAILS=$((BENCH_FAILS+1)); return 1
  fi
}

# 집계를 출력하고, 하나라도 실패했으면 종료 코드 1
bench_finish() {
  echo "완료 -> $1  (OK $BENCH_OK, skip $BENCH_SKIP, 실패 $BENCH_FAILS)"
  [ "$BENCH_FAILS" -eq 0 ] || exit 1
  exit 0
}

# 실행 조건을 결과 폴더에 남긴다 (반복 횟수 등 재현 근거)
log_conditions() {
  local dir=$1; mkdir -p "$dir"
  { echo "date: $(date -Is)"; echo "script: $0"; echo "PP=$PP TG=$TG REPS=$REPS";
    echo "llama.cpp: $(git -C "$LL" rev-parse --short HEAD 2>/dev/null)"; env_fingerprint; echo; } >> "$dir/conditions.log"
}
