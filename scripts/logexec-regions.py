#!/usr/bin/env python3
"""
계측본 디스어셈블리 -> 블록(로깅 지점)별 명령어 구성표 CSV

  logexec-regions.py <inst-disasm.txt> <LOG_FUNC_IDX> > regions.csv

영역은 로깅 지점에서 시작해 그 블록을 닫는 end 에서 끝난다 (중첩은 스택으로 추적).
이 표와 블록별 실행 횟수(logexec-*.csv)만 있으면 바이너리 없이 분포를 재현할 수 있다.
"""
import re, sys, csv, collections
DIS, LOGIDX = sys.argv[1], sys.argv[2]
FUNC=re.compile(r'^[0-9a-f]+ func\[(\d+)\](?: <(.+)>)?:')
INSN=re.compile(r'^\s*[0-9a-f]+:\s+[0-9a-f ]+\|\s*(\S+)(?:\s+(.*))?$')
CATS=['LOCAL','INT','SIMD','MEM','CTRL','FLOAT','CALL','OTHER']
def klass(op):
    if op.startswith(('v128.','i8x16.','i16x8.','i32x4.','i64x2.','f32x4.','f64x2.')): return 'SIMD'
    if re.match(r'^[if](32|64)\.(load|store)',op) or op.startswith(('v128.load','v128.store')): return 'MEM'
    if op.startswith(('local.','global.')): return 'LOCAL'
    if op.startswith(('call','return_call')): return 'CALL'
    if op in ('block','loop','if','else','end','br','br_if','br_table','return','select','unreachable','nop'): return 'CTRL'
    if re.match(r'^[if](32|64)\.',op): return 'FLOAT' if op.startswith(('f32.','f64.')) else 'INT'
    if op.startswith('memory.'): return 'MEM'
    return 'OTHER'
hist=collections.defaultdict(collections.Counter); fn={}
def analyze(name, body):
    depth=0; stack=[]; i=0
    while i<len(body):
        op,arg=body[i]
        if op=='i32.const' and i+1<len(body) and body[i+1][0]=='call' and body[i+1][1].split()[0]==LOGIDX:
            try: rid=int(arg.split()[0])
            except Exception: rid=None
            if rid is not None: stack.append((rid,depth)); fn.setdefault(rid,name)
            i+=2; continue
        if stack: hist[stack[-1][0]][klass(op)]+=1
        if op in ('block','loop','if'): depth+=1
        elif op=='end':
            depth-=1
            while stack and stack[-1][1]>depth: stack.pop()
        i+=1
cur=None; body=[]
for line in open(DIS, errors='ignore'):
    m=FUNC.match(line)
    if m:
        if cur is not None: analyze(cur, body)
        cur=m.group(2) or f"func[{m.group(1)}]"; body=[]; continue
    if cur is None: continue
    m=INSN.match(line)
    if m and not m.group(1).startswith('local['): body.append((m.group(1),(m.group(2) or '').strip()))
if cur is not None: analyze(cur, body)
w=csv.writer(sys.stdout); w.writerow(['block_id','function']+CATS+['total'])
for b in sorted(set(hist)|set(fn)):
    h=hist[b]; w.writerow([b, fn.get(b,'?')]+[h[c] for c in CATS]+[sum(h.values())])
