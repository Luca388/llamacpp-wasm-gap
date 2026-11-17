#!/usr/bin/env python3
"""
블록별 명령어 구성표 + 블록별 실행 횟수 -> 실행된 명령어 분포

  logexec-join.py <regions.csv> <logexec-counts.csv>
"""
import sys, csv, collections
REG, CNT = sys.argv[1], sys.argv[2]
CATS=['LOCAL','INT','SIMD','MEM','CTRL','FLOAT','CALL','OTHER']
reg={int(r['block_id']):r for r in csv.DictReader(open(REG))}
tot=collections.Counter(); per=collections.Counter(); g=0.0; miss=0
for r in csv.DictReader(open(CNT)):
    b=int(r['block_id']); n=float(r['count'])
    if b not in reg: miss+=1; continue
    for c in CATS:
        v=n*int(reg[b][c]); tot[c]+=v; g+=v
    per[reg[b]['function']]+=n*int(reg[b]['total'])
print(f"총 실행 명령어 {g:,.0f}개  (매핑 안 된 블록 {miss}개)\n")
for c,v in tot.most_common(): print(f"  {c:<6}{v:>20,.0f}{100*v/g:>8.2f}%")
print("\n상위 함수:")
for f,v in per.most_common(5): print(f"  {f[:48]:<48}{100*v/g:>7.2f}%")
