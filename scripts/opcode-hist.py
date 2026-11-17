#!/usr/bin/env python3
"""
wasm 명령어(opcode) 분포 분석기

사용법:
  wasm-objdump -d foo.wasm | opcode-hist.py                 # 전역 분포
  wasm-objdump -d foo.wasm | opcode-hist.py --per-func      # 함수별 분포
  wasm-objdump -d foo.wasm | opcode-hist.py --weights p.csv # 동적 가중 (함수명,비율)
"""
import sys, re, collections, csv

FUNC = re.compile(r'^[0-9a-f]+ func\[(\d+)\](?: <(.+)>)?:')
# " 0013a1: 58                         | i64.le_u"  ->  뒤쪽 니모닉만
INSN = re.compile(r'^\s*[0-9a-f]+:\s+[0-9a-f ]+\|\s*(\S+)')

# 명령어 -> 대분류
def klass(op):
    if op.startswith(('v128.', 'i8x16.', 'i16x8.', 'i32x4.', 'i64x2.',
                      'f32x4.', 'f64x2.')):
        return 'SIMD'
    if re.match(r'^[if](32|64)\.(load|store)', op) or op.startswith(('v128.load','v128.store')):
        return 'MEM'
    if op.startswith(('local.', 'global.')):
        return 'LOCAL'
    if op.startswith(('call', 'return_call')):
        return 'CALL'
    if op in ('block','loop','if','else','end','br','br_if','br_table','return','select','unreachable','nop'):
        return 'CTRL'
    if re.match(r'^[if](32|64)\.', op):
        return 'FLOAT' if op.startswith(('f32.','f64.')) else 'INT'
    if op.startswith('memory.'):
        return 'MEM'
    return 'OTHER'

def parse(stream):
    """returns: func_id -> (name, Counter(opcode))"""
    funcs = {}
    cur = None
    for line in stream:
        m = FUNC.match(line)
        if m:
            fid = int(m.group(1)); name = m.group(2) or f'func[{fid}]'
            cur = (name, collections.Counter())
            funcs[fid] = cur
            continue
        if cur is None:
            continue
        m = INSN.match(line)
        if m:
            op = m.group(1)
            if op.startswith('local[') or op == 'type=i64':   # 지역변수 선언 줄
                continue
            cur[1][op] += 1
    return funcs

def report(counter, total, title, topn=25):
    print(f"\n===== {title} =====")
    print(f"총 명령어 {total:,}개\n")
    byc = collections.Counter()
    for op, c in counter.items():
        byc[klass(op)] += c
    print("[대분류]")
    for k, c in byc.most_common():
        print(f"  {k:<7} {c:>12,}  {100*c/total:5.2f}%")
    print(f"\n[상위 {topn}개 명령어]")
    for op, c in counter.most_common(topn):
        print(f"  {op:<26} {c:>12,}  {100*c/total:5.2f}%  [{klass(op)}]")

def main():
    args = sys.argv[1:]
    per_func = '--per-func' in args
    weights = None
    if '--weights' in args:
        wf = args[args.index('--weights')+1]
        weights = {}
        for row in csv.reader(open(wf)):
            if len(row) >= 2:
                try: weights[row[0].strip()] = float(row[1])
                except ValueError: pass

    funcs = parse(sys.stdin)
    if not funcs:
        sys.exit("입력 없음. `wasm-objdump -d x.wasm | 이 스크립트` 형태로 쓰세요.")

    # 정적 전역 분포
    g = collections.Counter()
    for _, (name, c) in funcs.items():
        g.update(c)
    report(g, sum(g.values()), "정적 분포 (코드에 존재하는 명령어)")

    # 동적 가중 분포
    if weights:
        w = collections.Counter()
        hit = 0
        for _, (name, c) in funcs.items():
            fr = weights.get(name)
            if fr is None: continue
            hit += 1
            for op, n in c.items():
                w[op] += n * fr
        if w:
            report(w, sum(w.values()),
                   f"동적 가중 분포 (프로파일 매칭 함수 {hit}개)")
        else:
            print("\n[경고] 프로파일의 함수명이 하나도 매칭되지 않음. "
                  "-g2 로 빌드해 name section을 남겼는지 확인하세요.")

    if per_func:
        print("\n===== 함수별 명령어 수 상위 20 =====")
        rank = sorted(funcs.items(), key=lambda kv: -sum(kv[1][1].values()))
        for fid, (name, c) in rank[:20]:
            tot = sum(c.values())
            simd = sum(v for o, v in c.items() if klass(o) == 'SIMD')
            print(f"  {name[:50]:<50} {tot:>8,}  SIMD {100*simd/tot:5.1f}%")

main()
