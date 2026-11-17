#!/usr/bin/env bash
# 남은 측정 전부 순차 실행 (P코어 독점이 필요하므로 하나씩)
set -u
S=$(cd "$(dirname "$0")" && pwd)
echo "##### 1/3 스레드 확장성 #####"; $S/thread-sweep.sh
echo; echo "##### 2/3 모델 성능 비교 #####"; THREADS=8 $S/model-bench.sh
echo; echo "##### 3/3 JIT 영향 #####"; THREADS=8 $S/jit-bench.sh
echo; echo "전체 측정 완료"
