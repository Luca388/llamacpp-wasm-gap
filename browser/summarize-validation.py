#!/usr/bin/env python3
"""run-validation.sh 결과 -> data/chrome_validation.csv, data/chrome_numerics.csv (RESULTS 13절).

  python3 summarize-validation.py <results/chrome-validation> <이 저장소/data>

chrome_validation.csv: 검증 항목마다 Chrome 에서의 효과 크기와, 같은 항목의 Node 값(기존 CSV)을 나란히 둔다.
  simd_gain        SIMD 커널 켬 / 끔 (Q4_K)                       Node: simd_8t.csv
  wasm32_gain_pct  wasm32 / wasm64 - 1 (Q4_K, IQ4_XS)             Node: wasm32_vs_64.csv
  gap_vs_native    native-pool / Chrome wasm64 (Q4_K, IQ4_XS)     Node: model_bench.csv 의 native-pool / wasm
  thread_gap       native-pool / Chrome, 스레드 1/2/4/8 (Qwen)     Node: thread_scaling.csv
  thread_eff_pct   스레드 효율 (1스레드 대비 배율 / 스레드 수)
Chrome 값은 반복별 표본(실행 2회면 20개)의 평균. 비교 기준 native 는 1절·5절 값.
chrome_numerics.csv: greedy 128 토큰이 Node 와 같은지, top-5 logit 차.
"""
import csv, json, statistics as st, sys, pathlib

R = pathlib.Path(sys.argv[1])
D = pathlib.Path(sys.argv[2])


def pooled(*names):
    """여러 실행의 반복 표본을 합쳐 {'pp': (mean, cv, n), 'tg': ...}"""
    s = {'pp': [], 'tg': []}
    for n in names:
        for r in json.load(open(R / n)):
            t = 'tg' if r['n_gen'] else 'pp'
            k = r['n_prompt'] or r['n_gen']
            s[t] += [k * 1e9 / x for x in r['samples_ns']]
    return {t: (st.mean(v), 100 * st.stdev(v) / st.mean(v), len(v)) for t, v in s.items()}


def rows_of(name):
    return list(csv.DictReader(open(D / name)))


mb = rows_of('model_bench.csv')
def mb_val(build, quant, test, model='llama3.2-1b'):
    return next(float(r['tok_per_sec']) for r in mb
                if r['build'] == build and r['model'] == model and r['quant'] == quant and r['test'] == test)


simd_node = {r['test']: float(r['simd_gain']) for r in rows_of('simd_8t.csv') if r['quant'] == 'Q4_K(pure)'}
w32_node = {r['model']: r for r in rows_of('wasm32_vs_64.csv')}
th = rows_of('thread_scaling.csv')
def th_val(build, t, test):
    return next(float(r['tok_per_sec']) for r in th if r['build'] == build and r['model'] == 'qwen2.5-0.5b'
                and int(r['threads']) == t and r['test'] == test)


out = []
def add(check, config, test, chrome, node, cv, n):
    out.append(dict(check=check, config=config, test=test, chrome=round(chrome, 3), node=round(node, 3),
                    chrome_over_node=round(chrome / node, 3) if node else '', chrome_cv_pct=round(cv, 2), n_samples=n))


on = pooled('q4k-simd-on-r1.json', 'q4k-simd-on-r2.json')
off = pooled('q4k-simd-off-r1.json', 'q4k-simd-off-r2.json')
q32 = pooled('q4k-wasm32-r1.json', 'q4k-wasm32-r2.json')
i64 = pooled('iq4xs-wasm64-r1.json', 'iq4xs-wasm64-r2.json')
i32 = pooled('iq4xs-wasm32-r1.json', 'iq4xs-wasm32-r2.json')
for t in ('pp', 'tg'):
    add('simd_gain', 'Q4_K on/off', t, on[t][0] / off[t][0], simd_node[t], max(on[t][1], off[t][1]), on[t][2])
    col = 'wasm32_gain_pp_pct' if t == 'pp' else 'wasm32_gain_tg_pct'
    add('wasm32_gain_pct', 'Q4_K', t, 100 * (q32[t][0] / on[t][0] - 1), float(w32_node['pure1b-Q4_K'][col]), q32[t][1], q32[t][2])
    add('wasm32_gain_pct', 'IQ4_XS', t, 100 * (i32[t][0] / i64[t][0] - 1), float(w32_node['pure1b-IQ4_XS'][col]), i32[t][1], i32[t][2])
    for q, v in (('Q4_K', on), ('IQ4_XS', i64)):
        nat = mb_val('native-pool', q, t)
        add('gap_vs_native', q, t, nat / v[t][0], nat / mb_val('wasm', q, t), v[t][1], v[t][2])

base = {}
for t in (1, 2, 4, 8):
    f = R / f'qwen-t{t}.json'
    if not f.exists():
        continue
    v = pooled(f.name)
    for test in ('pp', 'tg'):
        base.setdefault(test, v[test][0])
        nat, node = th_val('native-pool', t, test), th_val('wasm', t, test)
        add('thread_gap', f'Qwen t={t}', test, nat / v[test][0], nat / node, v[test][1], v[test][2])
        n1 = th_val('wasm', 1, test)
        add('thread_eff_pct', f'Qwen t={t}', test, 100 * v[test][0] / base[test] / t, 100 * node / n1 / t, v[test][1], v[test][2])

with open(D / 'chrome_validation.csv', 'w', newline='') as f:
    w = csv.DictWriter(f, fieldnames=list(out[0]))
    w.writeheader()
    w.writerows(out)
print(f'chrome_validation.csv: {len(out)} rows')

# numerics
nf = R / 'numerics' / 'raw.jsonl'
if nf.exists():
    runs = [json.loads(l) for l in open(nf)]
    runs = [r for r in runs if r.get('rc') == 0 and 'tokens' in r]
    rows = []
    for m in sorted({r['model'] for r in runs}):
        node = [r for r in runs if r['model'] == m and r['build'] == 'wasm']
        chrome = [r for r in runs if r['model'] == m and r['build'] == 'chrome']
        toks = {tuple(r['tokens']) for r in node + chrome}
        first_div = ''
        if len(toks) > 1:
            a, b = node[0]['tokens'], chrome[0]['tokens']
            first_div = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), '')
        top_diff = max(abs(x[1] - y[1]) for r1 in node for r2 in chrome for x, y in zip(r1['top5'], r2['top5']))
        top_ids_same = all([x[0] for x in r1['top5']] == [y[0] for y in r2['top5']] for r1 in node for r2 in chrome)
        rows.append(dict(model=m, n_node=len(node), n_chrome=len(chrome), n_gen=len(node[0]['tokens']),
                         tokens_identical=len(toks) == 1, first_divergence=first_div,
                         top5_ids_identical=top_ids_same, top5_logit_absdiff_max=round(top_diff, 6)))
    with open(D / 'chrome_numerics.csv', 'w', newline='') as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0]))
        w.writeheader()
        w.writerows(rows)
    print(f'chrome_numerics.csv: {len(rows)} rows')
