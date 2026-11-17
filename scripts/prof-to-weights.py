#!/usr/bin/env python3
"""
V8 프로파일(--prof-process 출력) -> 함수별 실행시간 비중 CSV

  node --prof-process isolate-XXX.log > prof.txt
  prof-to-weights.py prof.txt > weights.csv

출력: 함수명,비중  (opcode-hist.py --weights 에 투입)
 - --profiling-funcs 로 빌드하면 실명, 아니면 wasm-function[N] 으로 나온다.
 - 후자는 wasm-objdump 의 func[N] 과 같은 인덱스 공간이므로 func[N] 으로 변환한다.
 - V8 은 같은 함수를 '*' 유무로 두 줄에 나눠 출력하므로 합산한다.
"""
import sys, re, csv, collections

LINE = re.compile(r'^\s*(\d+)\s+[\d.]+%\s+[\d.]+%\s+JS:\s+(\*?)(.+?)\s*$')
WF   = re.compile(r'^wasm-function\[(\d+)\]$')

def main():
    src = open(sys.argv[1]) if len(sys.argv) > 1 else sys.stdin
    ticks = collections.Counter()
    total = 0
    for line in src:
        m = LINE.match(line)
        if not m:
            continue
        n, name = int(m.group(1)), m.group(3)
        wf = WF.match(name)
        if wf:
            name = f"func[{wf.group(1)}]"
        ticks[name] += n
        total += n
    if not total:
        sys.exit("wasm 함수 틱을 못 찾음.")
    sys.stderr.write(f"# 총 틱 {total:,}, 함수 {len(ticks)}개\n")
    w = csv.writer(sys.stdout)
    for name, n in ticks.most_common():
        w.writerow([name, f"{n/total:.6f}"])

main()
