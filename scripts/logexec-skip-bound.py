#!/usr/bin/env python3
"""--log-execution 계측의 과대계상 상한.

binaryen 의 --log-execution 은 함수 진입과 loop 머리에만 로깅을 넣는다. logexec-regions.py 는
로깅 지점에서 그 블록의 end 까지를 한 영역으로 보고, 영역이 한 번 실행될 때 그 안의 명령어가 모두 실행된다고 센다.
영역 안에 if/else 나 앞으로 건너뛰는 분기가 있으면 실행되지 않은 명령어까지 세므로 과대계상이 될 수 있다.

이 스크립트는 영역마다 "실행되지 않을 수도 있는" 명령어를 보수적으로 표시한다:
  - 영역이 시작된 뒤 열린 if 의 then/else 안의 명령어
  - br / br_if / br_table / return 뒤에서, 그 분기의 대상 구조(block/if 는 그 end, loop 는 loop 몸통 끝, 함수는 끝)가 닫힐 때까지의 명령어
실행 횟수로 가중해 (그런 명령어 수) / (센 명령어 수) 를 구한다. 실제 과대계상은 이 값 이하다.

  logexec-skip-bound.py <inst-disasm.txt> <LOG_FUNC_IDX> <logexec-raw.csv> [상위 N 함수]
"""
import re, sys, csv, collections
DIS, LOGIDX, RAW = sys.argv[1], sys.argv[2], sys.argv[3]
TOPN = int(sys.argv[4]) if len(sys.argv) > 4 else 8
FUNC = re.compile(r'^[0-9a-f]+ func\[(\d+)\](?: <(.+)>)?:')
INSN = re.compile(r'^\s*[0-9a-f]+:\s+[0-9a-f ]+\|\s*(\S+)(?:\s+(.*))?$')
SIMD = ('v128.', 'i8x16.', 'i16x8.', 'i32x4.', 'i64x2.', 'f32x4.', 'f64x2.')
tot = collections.Counter(); skip = collections.Counter(); simd_tot = collections.Counter(); simd_skip = collections.Counter()
fn = {}

def analyze(name, body):
    regions = []          # stack of (rid, construct_depth_at_start)
    cons = []             # stack of [kind, region_id_when_opened, skip_marked]
    for i, (op, arg) in enumerate(body):
        if op == 'i32.const' and i + 1 < len(body) and body[i + 1][0] == 'call' and body[i + 1][1].split()[0] == LOGIDX:
            try: regions.append((int(arg.split()[0]), len(cons))); fn.setdefault(regions[-1][0], name)
            except ValueError: pass
            continue
        if op == 'call' and arg.split()[0] == LOGIDX and i > 0 and body[i - 1][0] == 'i32.const':
            continue
        if regions:
            rid, base = regions[-1]
            # skippable if inside an if opened at or below this region's level, or after a branch whose target is still open
            sk = any(c[0] == 'if' and k >= base for k, c in enumerate(cons)) or any(c[2] for c in cons[base:]) or (base == 0 and fn_skip[0])
            tot[rid] += 1; skip[rid] += sk
            if op.startswith(SIMD): simd_tot[rid] += 1; simd_skip[rid] += sk
        if op in ('block', 'loop', 'if'):
            cons.append([op, None, False])
        elif op == 'else':
            pass
        elif op == 'end':
            if cons:
                cons.pop()
                while regions and regions[-1][1] > len(cons): regions.pop()
        elif op in ('br', 'br_if', 'br_table', 'return'):
            if op == 'return' or op == 'br_table':
                targets = [len(cons)]  # treat as leaving to function end (conservative)
            else:
                try: n = int(arg.split()[0])
                except ValueError: n = 0
                targets = [n]
            for n in targets:
                if op == 'return' or n >= len(cons):
                    fn_skip[0] = True
                    for c in cons: c[2] = True
                else:
                    cons[len(cons) - 1 - n][2] = True

cur = None; body = []; fn_skip = [False]
for line in open(DIS, errors='ignore'):
    m = FUNC.match(line)
    if m:
        if cur is not None: analyze(cur, body)
        cur = m.group(2) or f"func[{m.group(1)}]"; body = []; fn_skip = [False]; continue
    if cur is None: continue
    m = INSN.match(line)
    if m and not m.group(1).startswith('local['): body.append((m.group(1), (m.group(2) or '').strip()))
if cur is not None: analyze(cur, body)

cnt = {int(r['block_id']): int(r['count']) for r in csv.DictReader(open(RAW))}
T = sum(cnt.get(b, 0) * tot[b] for b in tot); S = sum(cnt.get(b, 0) * skip[b] for b in tot)
ST = sum(cnt.get(b, 0) * simd_tot[b] for b in tot); SS = sum(cnt.get(b, 0) * simd_skip[b] for b in tot)
print(f'센 명령어 {T:,}  그중 실행되지 않았을 수도 있는 것 {S:,} = 과대계상 상한 {100*S/T:.2f}%')
print(f'SIMD: 센 {ST:,}  상한 {100*SS/max(ST,1):.2f}%')
byf = collections.defaultdict(lambda: [0, 0])
for b in tot:
    c = cnt.get(b, 0); byf[fn.get(b, '?')][0] += c * tot[b]; byf[fn.get(b, '?')][1] += c * skip[b]
print(f'\n{"함수":45s} {"명령어 비중":>10s} {"함수 안 상한":>12s}')
for f, (t, s) in sorted(byf.items(), key=lambda kv: -kv[1][0])[:TOPN]:
    print(f'{f[:45]:45s} {100*t/T:9.2f}% {100*s/max(t,1):11.2f}%')
