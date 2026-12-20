#!/usr/bin/env python3
"""엔드투엔드 측정: Chrome 구성을 Node 와 같은 방식으로 잰다 (e2e/run-e2e.py 와 같은 순서 규칙).

한 세션 안에서 native / Node / Chrome 구성을 섞어 돌린다 (같은 세션 기준선).
rep -> model -> 구성 순서로 돌되, rep 마다 모델 순서와 구성 순서를 한 칸씩 회전한다. 첫 rep(warmup)는 버린다.

구성
  native-pool-mmap   e2e-native (-lm mmap)                         e2e/run-e2e.py 와 같음
  wasm               Node + e2e.js                                 e2e/run-e2e.py 와 같음
  chrome             Chrome, 새 프로필 첫 방문 (e2e-web.js)
  chrome-eager       위 + --no-liftoff --no-wasm-lazy-compilation
  chrome-revisit     같은 브라우저 두 번째 방문 (HTTP 캐시·wasm 코드 캐시 사용 가능, 모델은 매번 받음)
GREEDY=1 이면 greedy 샘플링 (Node/Chrome 출력 토큰 비교용)

Chrome 의 launch_ms / exit_ms 는 페이지 이동 시작 / main 종료다 (브라우저 실행 시간은 browser_launch_ms 로 따로 남김).
Node 는 프로세스 실행 / 종료. 즉 "사용자가 페이지를 연 순간" 과 "명령을 실행한 순간" 을 맞춘다.

  CHROME=<chrome> ./run-e2e-chrome.py
  PREFILL_REPS=5 REPS=3 NGEN=64 BUILDS='wasm chrome chrome-eager chrome-revisit' OUTDIR=... ./run-e2e-chrome.py   # JIT 워밍업 진단
요약: ../e2e/summarize-e2e.py $OUTDIR
"""
import json, os, subprocess, sys, time, hashlib, pathlib

HOME = pathlib.Path.home()
LL = pathlib.Path(os.environ.get('LLAMA_CPP', pathlib.Path(__file__).resolve().parent.parent / 'llama.cpp'))
WS = pathlib.Path(os.environ.get('WASM_STUDY', HOME / 'wasm-study'))
# 플랫폼 확인, 도구 버전 확인(측정 때와 비교), Node 위치는 scripts/env.sh 를 그대로 쓴다
_env = subprocess.run(['bash', '-c', f'source "{pathlib.Path(__file__).resolve().parent.parent}/scripts/env.sh"; '
                      'require_linux && check_versions node chrome >&2 && find_node'], capture_output=True, text=True)
sys.stderr.write(_env.stderr)
if _env.returncode != 0:
    sys.exit(1)
NODE = _env.stdout.strip()
BIN = WS / 'e2e-bin'
M = WS / 'models'
HERE = pathlib.Path(__file__).resolve().parent
PROMPT = HERE.parent / 'e2e' / 'prompt.txt'

REPS = int(os.environ.get('REPS', 10))
NGEN = int(os.environ.get('NGEN', 128))
THREADS = 8
CPUS = os.environ.get('PCORES', '0,2,4,6,8,10,12,14')  # 고정할 코어 (scripts/bench-lib.sh 참고)
OUT = pathlib.Path(os.environ.get('OUTDIR', WS / 'results/e2e-chrome'))
MODELS = os.environ.get('MODELS', 'smollm2-135m qwen2.5-0.5b tinyllama-1.1b llama3.2-1b').split()
PREFILL_REPS = int(os.environ.get('PREFILL_REPS', 1))
ALL = ['native-pool-mmap', 'wasm', 'chrome', 'chrome-eager', 'chrome-revisit']
BUILDS = [b for b in ALL if b in os.environ.get('BUILDS', ' '.join(ALL)).split()]
GREEDY = os.environ.get('GREEDY', '0') == '1'


def sha256(p):
    h = hashlib.sha256()
    with open(p, 'rb') as f:
        for b in iter(lambda: f.read(1 << 20), b''):
            h.update(b)
    return h.hexdigest()


def e2e_args(lm):
    return ['-n', str(NGEN), '-t', str(THREADS), '-lm', lm, '--prefill-reps', str(PREFILL_REPS)] + (['--greedy'] if GREEDY else [])


def run_one(label, model):
    gguf = f'{model}-Q4_K_M.gguf'
    rec = {'build': label, 'model': model}
    if label in ('native-pool-mmap', 'wasm'):
        launcher, binary, lm = ([], BIN / 'e2e-native', 'mmap') if label == 'native-pool-mmap' else ([NODE], BIN / 'e2e.js', 'none')
        cmd = ['taskset', '-c', CPUS, *launcher, str(binary), '-m', str(M / gguf), '-f', str(PROMPT)] + e2e_args(lm)
        t0 = time.time() * 1000
        p = subprocess.run(cmd, capture_output=True, text=True)
        rec.update(launch_ms=t0, exit_ms=time.time() * 1000, rc=p.returncode)
        lines = p.stdout.strip().splitlines()
        if p.returncode != 0 or not lines:
            rec['error'] = p.stderr[-500:]
            return rec
        rec.update(json.loads(lines[-1]))
        for l in p.stderr.splitlines():
            if l.startswith('E2E_JS '):
                rec['js'] = json.loads(l[7:])
        return rec
    mode = {'chrome': 'cold', 'chrome-eager': 'eager', 'chrome-revisit': 'revisit'}[label]
    cmd = ['taskset', '-c', CPUS, 'node', str(HERE / 'run-e2e-chrome.mjs'), mode, gguf] + e2e_args('none')
    p = subprocess.run(cmd, capture_output=True, text=True, env={**os.environ, 'PROMPT': str(PROMPT)})
    rec['rc'] = p.returncode
    try:
        c = json.loads(p.stdout.strip().splitlines()[-1])
    except (IndexError, json.JSONDecodeError):
        rec['error'] = p.stderr[-500:]
        return rec
    if p.returncode != 0 or not c.get('e2e'):
        rec['error'] = c.get('status'), c.get('stderr')
        return rec
    rec.update(c['e2e'])
    rec.update(launch_ms=c['page']['nav_ms'], exit_ms=c['page']['exit_ms'], page=c['page'],
               browser=c['browser'], v8=c['v8'], isolated=c['isolated'], browser_launch_ms=c['browser_launch_ms'])
    if c.get('first_visit'):
        rec['first_visit'] = c['first_visit']
    return rec


def main():
    if (OUT / 'raw.jsonl').exists():
        sys.exit(f'{OUT}/raw.jsonl 이 이미 있다. 새 OUTDIR 을 쓸 것')
    OUT.mkdir(parents=True, exist_ok=True)
    fp = subprocess.run(['bash', '-c', f'source "{HERE.parent}/scripts/bench-lib.sh"; env_fingerprint'],
                        capture_output=True, text=True).stdout
    chrome_ver = subprocess.run([os.environ['CHROME'], '--version'], capture_output=True, text=True).stdout.strip()
    with open(OUT / 'conditions.log', 'w') as f:
        f.write(f'date: {time.strftime("%Y-%m-%dT%H:%M:%S%z")}\n')
        f.write(f'reps={REPS} (+1 warmup) ngen={NGEN} prefill_reps={PREFILL_REPS} greedy={GREEDY} threads={THREADS} cpus={CPUS} order=rep>model>build, rotated per rep\n')
        f.write(f'builds: {BUILDS}\nchrome: {chrome_ver}\n')
        f.write(f'node: {subprocess.run([NODE, "--version"], capture_output=True, text=True).stdout.strip()}\n')
        for b in ['e2e-native', 'e2e.js', 'e2e.wasm', 'e2e-web.js', 'e2e-web.wasm']:
            f.write(f'bin_sha256={sha256(BIN / b)} {b}\n')
        f.write(f'prompt_sha256={sha256(PROMPT)} prompt.txt\n')
        for m in MODELS:
            f.write(f'model_sha256={sha256(M / f"{m}-Q4_K_M.gguf")} {m}-Q4_K_M.gguf\n')
        f.write(fp)
    if 'smt=off' not in fp:
        print('경고: SMT 가 켜져 있다 (다른 측정은 SMT 끔)', file=sys.stderr)

    fails = 0
    with open(OUT / 'raw.jsonl', 'w') as f:
        for rep in range(REPS + 1):
            models = MODELS[rep % len(MODELS):] + MODELS[:rep % len(MODELS)]
            builds = BUILDS[rep % len(BUILDS):] + BUILDS[:rep % len(BUILDS)]
            for mi, model in enumerate(models):
                for bi, label in enumerate(builds):
                    rec = run_one(label, model)
                    rec.update(rep=rep, warmup=rep == 0, model_pos=mi, build_pos=bi)
                    f.write(json.dumps(rec) + '\n')
                    f.flush()
                    ok = rec['rc'] == 0 and 'ttft_main_ms' in rec
                    fails += not ok
                    if ok:
                        ttft = rec['main_epoch_ms'] - rec['launch_ms'] + rec['ttft_main_ms']
                        msg = f'ttft {ttft:8.1f} ms  total {rec["exit_ms"] - rec["launch_ms"]:8.1f} ms'
                    else:
                        msg = f'FAIL rc={rec["rc"]} {str(rec.get("error"))[:200]}'
                    print(f'rep {rep:2d} {model:15s} {label:17s} {msg}', flush=True)
    print(f'완료 -> {OUT}  (실패 {fails})')
    sys.exit(1 if fails else 0)


if __name__ == '__main__':
    main()
