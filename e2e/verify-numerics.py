#!/usr/bin/env python3
"""native / wasm64 / wasm32 가 같은 계산을 하는지 확인한다.

모델마다:
  1) 각 빌드로 greedy 128 토큰 생성을 2번씩 -> 반복 결정성, native 와 처음 갈라지는 위치
  2) native 의 greedy 토큰열을 모든 빌드에 강제로 넣고(teacher forcing) 단계마다
     1위 토큰(argmax)과 logit 을 기록 -> 같은 문맥에서 예측이 같은지, logit 차이
불일치 단계는 native 의 1위-2위 logit 차(margin)를 함께 남겨 근소한 동률인지 본다.

  OUTDIR=... ./verify-numerics.py   -> raw.jsonl, numerics_check.csv
"""
import csv, json, os, pathlib, subprocess, statistics as st, sys

HOME = pathlib.Path.home()
WS = pathlib.Path(os.environ.get('WASM_STUDY', HOME / 'wasm-study'))
# 플랫폼 확인, 도구 버전 확인(측정 때와 비교), Node 위치는 scripts/env.sh 를 그대로 쓴다
_env = subprocess.run(['bash', '-c', f'source "{pathlib.Path(__file__).resolve().parent.parent}/scripts/env.sh"; '
                      'require_linux && check_versions node >&2 && find_node'], capture_output=True, text=True)
sys.stderr.write(_env.stderr)
if _env.returncode != 0:
    sys.exit(1)
NODE = _env.stdout.strip()
BIN, M = WS / 'e2e-bin', WS / 'models'
HERE = pathlib.Path(__file__).resolve().parent
OUT = pathlib.Path(os.environ.get('OUTDIR', WS / 'results/numerics'))
CPUS = os.environ.get('PCORES', '0,2,4,6,8,10,12,14')  # 고정할 코어 (scripts/bench-lib.sh 참고)
MODELS = 'smollm2-135m qwen2.5-0.5b tinyllama-1.1b llama3.2-1b'.split()
BUILDS = [('native', [str(BIN / 'e2e-native')]), ('wasm64', [NODE, str(BIN / 'e2e.js')]), ('wasm32', [NODE, str(BIN / 'e2e32.js')])]


def run(cmd, model, extra):
    p = subprocess.run(['taskset', '-c', CPUS, *cmd, '-m', str(M / f'{model}-Q4_K_M.gguf'), '-f', str(HERE / 'prompt.txt'),
                        '-t', '8', '-n', '128', *extra], capture_output=True, text=True)
    if p.returncode != 0:
        sys.exit(f'failed: {cmd} {model}\n{p.stderr[-400:]}')
    return json.loads(p.stdout.strip().splitlines()[-1])


OUT.mkdir(parents=True, exist_ok=True)
raw = open(OUT / 'raw.jsonl', 'w')
rows = []
for model in MODELS:
    g = {}
    for name, cmd in BUILDS:
        runs = [run(cmd, model, ['--greedy']) for _ in range(2)]
        g[name] = runs
        for i, r in enumerate(runs):
            raw.write(json.dumps({'model': model, 'build': name, 'mode': 'greedy', 'run': i, 'tokens': r['tokens'], 'top5': r['top5']}) + '\n')
    ref = g['native'][0]['tokens']
    forced_file = OUT / f'{model}-native-greedy.txt'
    forced_file.write_text(' '.join(map(str, ref)) + '\n')
    f = {}
    for name, cmd in BUILDS:
        f[name] = run(cmd, model, ['--force', str(forced_file)])
        raw.write(json.dumps({'model': model, 'build': name, 'mode': 'force', **f[name]}) + '\n')
    nat = f['native']
    for name, _ in BUILDS:
        toks = g[name][0]['tokens']
        div = next((i for i, (a, b) in enumerate(zip(toks, ref)) if a != b), len(ref))
        x = f[name]
        mism = [i for i, (a, b) in enumerate(zip(x['argmax'], nat['argmax'])) if a != b]
        dlog = [abs(a - b) for a, b in zip(x['forced_logit'], nat['forced_logit'])]
        margins = [nat['max_logit'][i] - nat['second_logit'][i] for i in mism]
        rows.append({
            'model': model, 'build': name,
            'deterministic': g[name][0]['tokens'] == g[name][1]['tokens'],
            'greedy_same_prefix': div, 'n_gen': len(ref),
            'forced_top1_agree': f'{100 * (1 - len(mism) / len(ref)):.1f}',
            'forced_mismatch_steps': ' '.join(map(str, mism)),
            'native_margin_at_mismatch': ' '.join(f'{m:.3f}' for m in margins),
            'native_margin_median_all': f"{st.median(a - b for a, b in zip(nat['max_logit'], nat['second_logit'])):.3f}",
            'forced_logit_absdiff_mean': f'{st.mean(dlog):.4f}', 'forced_logit_absdiff_max': f'{max(dlog):.4f}',
        })
        print(' '.join(f'{k}={v}' for k, v in rows[-1].items()), flush=True)
raw.close()
with open(OUT / 'numerics_check.csv', 'w', newline='') as fo:
    w = csv.DictWriter(fo, fieldnames=list(rows[0]))
    w.writeheader()
    w.writerows(rows)
print(f'-> {OUT}/numerics_check.csv')
