#!/usr/bin/env python3
"""greedy 실행(GREEDY=1 run-e2e.py)의 raw.jsonl 에서 빌드 간 계산 결과를 비교한다.

  ./compare-tokens.py <OUTDIR>  -> <OUTDIR>/token_check.csv

각 모델에서 native-pool-nommap 을 기준으로:
  same_runs      같은 구성의 반복 실행끼리 토큰열이 모두 같은가 (결정성)
  match_prefix   기준과 처음부터 일치하는 생성 토큰 수 (전체 n_gen 중)
  top1_same      prefill 직후 1위 토큰이 같은가
  top5_same_set  prefill 직후 상위 5개 토큰 집합이 같은가
  max_logit_diff 기준의 상위 5개 토큰에 대해 logit 차이의 최댓값 (두 쪽 모두 상위 5개에 있는 토큰만)
"""
import csv, json, sys, pathlib

d = pathlib.Path(sys.argv[1])
rows = [json.loads(l) for l in open(d / 'raw.jsonl')]
rows = [r for r in rows if r.get('rc') == 0 and 'tokens' in r]
REF = 'native-pool-nommap'

by = {}
for r in rows:
    by.setdefault((r['model'], r['build']), []).append(r)

out = []
for model in sorted({m for m, _ in by}):
    ref = by.get((model, REF))
    if not ref:
        continue
    rt, r5 = ref[0]['tokens'], {t: v for t, v in ref[0]['top5']}
    for (m, build), rs in sorted(by.items()):
        if m != model:
            continue
        toks = rs[0]['tokens']
        same_runs = all(x['tokens'] == toks for x in rs)
        n = 0
        while n < min(len(toks), len(rt)) and toks[n] == rt[n]:
            n += 1
        b5 = {t: v for t, v in rs[0]['top5']}
        common = set(r5) & set(b5)
        out.append({
            'model': model, 'build': build, 'runs': len(rs), 'same_runs': same_runs,
            'n_gen': len(toks), 'match_prefix': n,
            'top1_same': rs[0]['top5'][0][0] == ref[0]['top5'][0][0],
            'top5_same_set': set(b5) == set(r5),
            'max_logit_diff': f"{max(abs(b5[t] - r5[t]) for t in common):.4f}" if common else '',
        })

with open(d / 'token_check.csv', 'w', newline='') as f:
    w = csv.DictWriter(f, fieldnames=list(out[0]))
    w.writeheader()
    w.writerows(out)
for o in out:
    print(' '.join(f'{k}={v}' for k, v in o.items()))
