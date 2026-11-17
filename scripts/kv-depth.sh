#!/usr/bin/env bash
# decode 와 컨텍스트 깊이: KV 캐시 타입(f16/f32) x flash attention(on/off) 을 바꿔 native-pool / wasm 을 잰다.
# 긴 문맥에서 wasm decode 가 더 느려지는 원인이 f16 KV 변환인지 확인하는 실험 (RESULTS 8-3 후속).
# 바이너리: scripts/build-kvf32-bench.sh (llama-bench 에 f32 KV 만 추가, 라이브러리는 측정 빌드 그대로).
# 구성마다 별도 프로세스 (wasm 은 한 프로세스에서 KV 타입을 바꾸면 두 번째 구성부터 실패한다).
source "$(cd "$(dirname "$0")" && pwd)/bench-lib.sh"
K=$WS/kvf32-bin; R=${OUTDIR:-$WS/results/kv-depth}; mkdir -p "$R"
REPS=${REPS:-10}; PP=0; TG=128
[ -f "$R/conditions.log" ] && echo "resumed: $(date -Is) $(grep -h "^smt=" <(env_fingerprint))" >> "$R/conditions.log" || { echo "date: $(date -Is)"; echo "cmd: llama-bench -p 0 -n 128 -d 0,480 -t 8 -r $REPS -lm none -ctk KV -ctv KV -fa FA"; env_fingerprint
  for f in "$K/llama-bench-native" "$K/llama-bench.js" "$K/llama-bench.wasm"; do echo "bin_sha256=$(sha256sum "$f" | cut -d' ' -f1) $(basename "$f")"; done; } > "$R/conditions.log"
C=$(cpus_for 8)
# 예열 (버림): 유휴 직후 고클럭 구간을 피한다
taskset -c "$C" "$K/llama-bench-native" -m "$M/llama3.2-1b-Q4_K_M.gguf" -p 512 -n 0 -t 8 -r 8 -lm none > /dev/null 2>&1
fails=0
for m in smollm2-135m qwen2.5-0.5b tinyllama-1.1b llama3.2-1b; do
  for cfg in f16:on f32:on f16:off f32:off; do
    kv=${cfg%:*}; fa=${cfg#*:}
    for b in "native-pool|$K/llama-bench-native|" "wasm|$K/llama-bench.js|$NODE"; do
      IFS='|' read -r l bin la <<< "$b"
      out="$R/$l-$m-kv$kv-fa$fa.csv"
      [ -s "$out" ] && { echo "skip $l $m kv=$kv fa=$fa"; continue; }   # 끊긴 뒤 이어 돌릴 때
      taskset -c "$C" $la "$bin" -m "$M/$m-Q4_K_M.gguf" -p 0 -n 128 -d 0,480 -t 8 -r "$REPS" -lm none \
          -ctk "$kv" -ctv "$kv" -fa "$fa" -o csv 2>/dev/null | grep -v "search path" > "$out.tmp"
      rows=$(( $(wc -l < "$out.tmp") - 1 ))
      if [ "$rows" -eq 2 ]; then mv "$out.tmp" "$out"; echo "OK   $l $m kv=$kv fa=$fa"; else echo "FAIL $l $m kv=$kv fa=$fa (rows=$rows)"; rm -f "$out.tmp"; fails=$((fails+1)); fi
    done
  done
done
echo "완료 -> $R (실패 $fails)"; [ $fails -eq 0 ]
