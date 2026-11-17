#!/usr/bin/env python3
"""
실제 실행된 wasm 명령어 분포 산출 (계측 기반, 근사 아님)

  wasm-opt --log-execution 으로 basic block 마다 로깅을 심고,
  실행 중 블록별 진입 횟수를 세어, 블록의 정적 명령어 구성과 곱한다.

사용: logexec-analyze.py <inst-disasm.txt> <logexec.csv> [LOG_FUNC_IDX]
"""
import re, sys, csv, collections

DIS, CNT = sys.argv[1], sys.argv[2]
LOGIDX = sys.argv[3] if len(sys.argv)>3 else '54'

FUNC=re.compile(r'^[0-9a-f]+ func\[(\d+)\](?: <(.+)>)?:')
INSN=re.compile(r'^\s*[0-9a-f]+:\s+[0-9a-f ]+\|\s*(\S+)(?:\s+(.*))?$')
def klass(op):
    if op.startswith(('v128.','i8x16.','i16x8.','i32x4.','i64x2.','f32x4.','f64x2.')): return 'SIMD'
    if re.match(r'^[if](32|64)\.(load|store)',op) or op.startswith(('v128.load','v128.store')): return 'MEM'
    if op.startswith(('local.','global.')): return 'LOCAL'
    if op.startswith(('call','return_call')): return 'CALL'
    if op in ('block','loop','if','else','end','br','br_if','br_table','return','select','unreachable','nop'): return 'CTRL'
    if re.match(r'^[if](32|64)\.',op): return 'FLOAT' if op.startswith(('f32.','f64.')) else 'INT'
    if op.startswith('memory.'): return 'MEM'
    return 'OTHER'

# 1) 명령어 목록 읽기 (함수 경계 포함)
seq=[]   # (func_name_or_None, op, arg)
for line in open(DIS, errors='ignore'):
    m=FUNC.match(line)
    if m: seq.append(('#FUNC', m.group(2) or f"func[{m.group(1)}]", None)); continue
    m=INSN.match(line)
    if not m: continue
    op=m.group(1)
    if op.startswith('local['): continue          # 지역변수 선언 줄
    seq.append((None, op, (m.group(2) or '').strip()))

# 2) 로깅 지점으로 블록 분할
#    패턴:  i32.const <ID>  /  call <LOGIDX>
region_hist=collections.defaultdict(collections.Counter)
region_func={}
cur=None; curfunc=None
i=0
while i < len(seq):
    tag, op, arg = seq[i]
    if tag=='#FUNC':
        curfunc=op; cur=None; i+=1; continue
    if (op=='i32.const' and i+1 < len(seq) and seq[i+1][1]=='call'
            and seq[i+1][2].split()[0]==LOGIDX):
        try: cur=int(arg.split()[0])
        except Exception: cur=None
        if cur is not None: region_func.setdefault(cur, curfunc)
        i+=2; continue                            # 계측 명령어는 집계 제외
    if cur is not None:
        region_hist[cur][klass(op)]+=1
    i+=1

# 3) 실행 횟수와 곱하기
counts={}
for r in csv.DictReader(open(CNT)):
    counts[int(r['block_id'])]=float(r['count'])

total=collections.Counter(); grand=0.0
per_func=collections.defaultdict(float)
matched=0; unmatched=0
for bid,n in counts.items():
    h=region_hist.get(bid)
    if h is None: unmatched+=n; continue
    matched+=1
    for k,v in h.items(): total[k]+=n*v; grand+=n*v
    per_func[region_func.get(bid,'?')] += n*sum(h.values())

print(f"블록 {len(counts):,}개 실행, 매핑 {matched:,}개")
print(f"총 실행 명령어 {grand:,.0f}개\n")
print(f"{'대분류':<8}{'명령어 수':>18}{'비중':>9}")
print("-"*36)
for k,v in total.most_common():
    print(f"{k:<8}{v:>18,.0f}{100*v/grand:>8.2f}%")
print(f"\n{'상위 함수 (실행 명령어 기준)':<44}{'비중':>8}")
print("-"*54)
for f,v in sorted(per_func.items(), key=lambda kv:-kv[1])[:12]:
    print(f"  {f[:42]:<42}{100*v/grand:>8.2f}%")
