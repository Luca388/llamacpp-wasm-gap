#!/usr/bin/env python3
"""wasm64 / wasm32 빌드의 정적 opcode 히스토그램 비교 (RESULTS 9-1).

  wasm-dis build-wasm-bench/bin/llama-bench.wasm   -o w64.wat
  wasm-dis build-wasm32-bench/bin/llama-bench.wasm -o w32.wat
  07c-static-opcodes.py w64.wat w32.wat

binaryen wasm-dis 의 S-식 출력에서 각 줄의 첫 연산자를 센다 (2026-09-25 에 쓴 방법과 같다).
"""
import re, sys, collections

PAT = re.compile(r'\s*\(([a-z0-9_]+\.[a-z0-9_.]+|local\.[a-z]+|call|br_if|br|select|block|loop|if)\b')


def hist(path):
    c = collections.Counter()
    for line in open(path):
        m = PAT.match(line)
        if m:
            c[m.group(1)] += 1
    return c


a, b = hist(sys.argv[1]), hist(sys.argv[2])
ta, tb = sum(a.values()), sum(b.values())
print(f'total instrs  wasm64 {ta}  wasm32 {tb}  {100 * (ta / tb - 1):+.1f}%')
print(f'{"opcode":22s} {"wasm64":>8s} {"wasm32":>8s} {"diff":>8s}')
for k in sorted(set(a) | set(b), key=lambda k: -abs(a[k] - b[k]))[:20]:
    print(f'{k:22s} {a[k]:8d} {b[k]:8d} {a[k] - b[k]:+8d}')
ls = lambda c: sum(v for k, v in c.items() if re.search(r'\.load|\.store', k))
print('load/store', ls(a), ls(b))
