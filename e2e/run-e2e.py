#!/usr/bin/env python3
"""End-to-end 측정 드라이버.

매 실행을 새 프로세스로 띄운다 (콜드 프로세스, 모델 파일은 페이지 캐시에 있는 상태).
rep -> model -> 구성 순서로 돌되, rep 마다 모델 순서와 구성 순서를 한 칸씩 회전해 순서 편향을 없앤다.
첫 rep(warmup)는 버린다. GREEDY=1 이면 greedy 샘플링 (native/wasm 출력 비교용, compare-tokens.py).

  ./run-e2e.py                       # 기본: 4개 모델, 5개 구성, reps 10 + warmup 1
  OUTDIR=... REPS=... NGEN=... BUILDS='wasm native-pool-mmap' ./run-e2e.py

JIT 워밍업 진단 (한 프로세스 안에서 prefill 을 반복해 속도 변화를 본다. 이때 ttft 는 의미 없음):
  PREFILL_REPS=5 BUILDS='native-pool-nommap wasm wasm-liftoff-only wasm-eager-turbofan' ./run-e2e.py

결과: $OUTDIR/raw.jsonl (실행마다 한 줄), $OUTDIR/conditions.log
요약: ./summarize-e2e.py $OUTDIR
"""
import json, os, subprocess, sys, time, hashlib, pathlib

HOME = pathlib.Path.home()
LL = pathlib.Path(os.environ.get('LLAMA_CPP', pathlib.Path(__file__).resolve().parent.parent / 'llama.cpp'))
WS = pathlib.Path(os.environ.get('WASM_STUDY', HOME / 'wasm-study'))
# 플랫폼 확인, 도구 버전 확인(측정 때와 비교), Node 위치는 scripts/env.sh 를 그대로 쓴다
_env = subprocess.run(['bash', '-c', f'source "{pathlib.Path(__file__).resolve().parent.parent}/scripts/env.sh"; '
                      'require_linux && check_versions node >&2 && find_node'], capture_output=True, text=True)
sys.stderr.write(_env.stderr)
if _env.returncode != 0:
    sys.exit(1)
NODE = _env.stdout.strip()
BIN = WS / 'e2e-bin'
M = WS / 'models'
HERE = pathlib.Path(__file__).resolve().parent
PROMPT = HERE / 'prompt.txt'

REPS = int(os.environ.get('REPS', 10))
NGEN = int(os.environ.get('NGEN', 128))
THREADS = int(os.environ.get('THREADS', 8))
CPUS = ','.join(os.environ.get('PCORES', '0,2,4,6,8,10,12,14').split(',')[:THREADS])  # 고정할 코어 (scripts/bench-lib.sh 참고)
OUT = pathlib.Path(os.environ.get('OUTDIR', WS / 'results/e2e'))

MODELS = os.environ.get('MODELS', 'smollm2-135m qwen2.5-0.5b tinyllama-1.1b llama3.2-1b').split()
# label, launcher prefix, binary, load mode
BUILDS = [
    ('native-pool-nommap', [], BIN / 'e2e-native', 'none'),  # llama-bench 과 같은 적재 방식
    ('native-pool-mmap',   [], BIN / 'e2e-native', 'mmap'),  # native 기본 적재 방식
    ('wasm',               [NODE], BIN / 'e2e.js', 'none'),  # wasm 은 mmap 불가. V8 기본 (지연 컴파일 + 동적 티어링)
    # 시작할 때 모든 함수를 TurboFan 으로 미리 컴파일: 시작은 느리고 첫 prefill 부터 최적화 코드
    ('wasm-eager-turbofan', [NODE, '--no-liftoff', '--no-wasm-lazy-compilation'], BIN / 'e2e.js', 'none'),
    # memory64 를 끈 wasm32 빌드 (나머지 동일)
    ('wasm32',             [NODE], BIN / 'e2e32.js', 'none'),
    # 진단용 (기본 목록에는 없음): TurboFan 금지
    ('wasm-liftoff-only',  [NODE, '--liftoff-only'], BIN / 'e2e.js', 'none'),
]
DEFAULT_BUILDS = 'native-pool-nommap native-pool-mmap wasm wasm-eager-turbofan wasm32'
BUILDS = [b for b in BUILDS if b[0] in os.environ.get('BUILDS', DEFAULT_BUILDS).split()]
PREFILL_REPS = int(os.environ.get('PREFILL_REPS', 1))
GREEDY = os.environ.get('GREEDY', '0') == '1'


def sha256(p):
    h = hashlib.sha256()
    with open(p, 'rb') as f:
        for b in iter(lambda: f.read(1 << 20), b''):
            h.update(b)
    return h.hexdigest()


def run_one(label, launcher, binary, lm, model):
    cmd = ['taskset', '-c', CPUS, *launcher, str(binary), '-m', str(M / f'{model}-Q4_K_M.gguf'),
           '-f', str(PROMPT), '-n', str(NGEN), '-t', str(THREADS), '-lm', lm,
           '--prefill-reps', str(PREFILL_REPS)] + (['--greedy'] if GREEDY else [])
    t_launch = time.time() * 1000
    p = subprocess.run(cmd, capture_output=True, text=True)
    t_exit = time.time() * 1000
    rec = {'build': label, 'model': model, 'launch_ms': t_launch, 'exit_ms': t_exit, 'rc': p.returncode}
    lines = p.stdout.strip().splitlines()
    if p.returncode != 0 or not lines:
        rec['error'] = p.stderr[-500:]
        return rec
    rec.update(json.loads(lines[-1]))
    for l in p.stderr.splitlines():
        if l.startswith('E2E_JS '):
            rec['js'] = json.loads(l[7:])
    return rec


def main():
    if (OUT / 'raw.jsonl').exists():
        sys.exit(f'{OUT}/raw.jsonl 이 이미 있다. 새 OUTDIR 을 쓸 것')
    OUT.mkdir(parents=True, exist_ok=True)

    fp = subprocess.run(['bash', '-c', f'source "{HERE.parent}/scripts/bench-lib.sh"; env_fingerprint'],
                        capture_output=True, text=True).stdout
    with open(OUT / 'conditions.log', 'w') as f:
        f.write(f'date: {time.strftime("%Y-%m-%dT%H:%M:%S%z")}\n')
        f.write(f'reps={REPS} (+1 warmup) ngen={NGEN} prefill_reps={PREFILL_REPS} greedy={GREEDY} threads={THREADS} cpus={CPUS} order=rep>model>build, rotated per rep\n')
        f.write(f'builds: {[b[0] for b in BUILDS]}\n')
        f.write(f'llama.cpp: {subprocess.run(["git", "-C", str(LL), "rev-parse", "--short", "HEAD"], capture_output=True, text=True).stdout.strip()}\n')
        f.write(f'node: {subprocess.run([NODE, "--version"], capture_output=True, text=True).stdout.strip()}\n')
        for b in ['e2e-native', 'e2e.js', 'e2e.wasm', 'e2e32.js', 'e2e32.wasm']:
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
                for bi, (label, launcher, binary, lm) in enumerate(builds):
                    rec = run_one(label, launcher, binary, lm, model)
                    rec['rep'] = rep
                    rec['warmup'] = rep == 0
                    rec['model_pos'], rec['build_pos'] = mi, bi
                    f.write(json.dumps(rec) + '\n')
                    f.flush()
                    ok = rec['rc'] == 0 and 'ttft_main_ms' in rec
                    fails += not ok
                    print(f'rep {rep:2d} {model:15s} {label:20s} '
                          + (f'ttft {rec["ttft_main_ms"]:8.1f} ms  total {rec["exit_ms"] - rec["launch_ms"]:8.1f} ms'
                             if ok else f'FAIL rc={rec["rc"]}'), flush=True)
    print(f'완료 -> {OUT}  (실패 {fails})')
    sys.exit(1 if fails else 0)


if __name__ == '__main__':
    main()
