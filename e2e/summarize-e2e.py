#!/usr/bin/env python3
"""raw.jsonl -> summary.csv (빌드 x 모델, warmup 제외, 각 지표의 중앙값과 cv%).

지표 (ms 단위, 따로 적은 것 제외):
  startup        실행 -> main() 진입. wasm 은 node 부팅 + wasm 컴파일/인스턴스화 + pthread 워커 풀 적재
  model_load     GGUF 적재 (native nommap/wasm: 파일을 메모리로 복사, native mmap: 매핑)
  tokenize, ctx_init(스레드풀 포함), prefill, first_sample
  ttft           실행 -> 첫 토큰 (startup + main 안의 TTFT)
  prefill_tps    프롬프트 토큰 / prefill 시간
  dec_first      첫 decode 토큰 시간 (wasm: 처음 실행되는 함수의 지연 컴파일·티어업 포함)
  dec_steady_tps 마지막 64 토큰 decode 시간 평균의 역수
  sample_ms      토큰당 샘플링 시간 평균,  sample_pct = 생성 구간에서 샘플링 비율
  total          실행 -> 프로세스 종료
  pf1..pf5       PREFILL_REPS>1 진단일 때 한 프로세스 안에서 i 번째 prefill 의 tok/s
  wasm 전용 (startup 을 빠짐없이 나눈다, 합 = startup):
    proc_exec   실행 -> node 프로세스 시작 (performance.timeOrigin)
    node_boot   node 부팅 + 글루 JS 적재 -> pre-js 실행
    glue_eval   글루 JS 평가 -> 첫 워커 생성 (구 데이터엔 없음)
    worker_new  pthread 워커 16개 생성 (구 데이터엔 없음)
    pre_inst    워커 생성 끝 -> 인스턴스화 시작 (.wasm 읽기 wasm_read 포함)
    wasm_inst   WebAssembly.instantiate (컴파일 + 인스턴스화)
    pool_load   인스턴스화 끝 -> 런타임 준비 (워커들이 모듈을 받아 적재)
    to_main     런타임 준비 -> main() (main 시각은 ms 해상도)
  js_boot, wasm_inst, pool_load 는 이전 형식과의 호환용 (js_boot = proc_exec + node_boot)
  Chrome 전용 (browser/run-e2e-chrome.py, 시작 = 페이지 이동 시작, 합 = startup):
    page_boot   페이지 이동 -> 측정 스크립트 실행
    glue_eval, worker_new, pre_inst, pool_load, to_main   Node 와 같은 뜻
    wasm_inst   instantiateStreaming (.wasm 다운로드 + 컴파일 + 인스턴스화)
    model_fetch 런타임 준비 -> 모델·프롬프트 다운로드 완료 (로컬 서버)
    model_write 모델을 메모리 파일시스템에 쓰기 -> callMain
    wasm_cached .wasm 이 HTTP 캐시에서 왔으면 1
"""
import csv, json, statistics as st, sys, pathlib

d = pathlib.Path(sys.argv[1])
rows = [json.loads(l) for l in open(d / 'raw.jsonl')]
rows = [r for r in rows if not r.get('warmup') and r.get('rc') == 0 and 'ttft_main_ms' in r]


def metrics(r):
    startup = r['main_epoch_ms'] - r['launch_ms']
    dec = r['tok_decode_ms']
    m = {
        'n_prompt': r['n_prompt'],
        'startup': startup,
        'model_load': r['t_model_load_ms'],
        'tokenize': r['t_tokenize_ms'],
        'ctx_init': r['t_ctx_init_ms'],
        'prefill': r['t_prefill_ms'],
        'first_sample': r['t_first_sample_ms'],
        'ttft': startup + r['ttft_main_ms'],
        'prefill_tps': r['n_prompt'] / r['t_prefill_ms'] * 1000,
        'dec_first': dec[0],
        'dec_steady_tps': 1000 / st.mean(dec[-64:]),
        'sample_ms': st.mean(r['tok_sample_ms']),
        'sample_pct': 100 * r['t_sample_sum_ms'] / (r['t_decode_sum_ms'] + r['t_sample_sum_ms']),
        'total': r['exit_ms'] - r['launch_ms'],
    }
    for i, x in enumerate(r.get('prefill_ms', [])[:5]):
        m[f'pf{i + 1}'] = r['n_prompt'] / x * 1000
    if 'js' in r:
        j = r['js']
        m['js_boot'] = j['js_start_ms'] - r['launch_ms']
        m['proc_exec'] = j['node_origin_ms'] - r['launch_ms']
        m['node_boot'] = j['js_start_ms'] - j['node_origin_ms']
        m['wasm_inst'] = j['inst_end_ms'] - j['inst_start_ms']
        m['pool_load'] = j['runtime_ready_ms'] - j['inst_end_ms']
        m['to_main'] = r['main_epoch_ms'] - j['runtime_ready_ms']
        if 'worker_first_ms' in j:
            m['glue_eval'] = j['worker_first_ms'] - j['js_start_ms']
            m['worker_new'] = j['worker_last_ms'] - j['worker_first_ms']
            m['pre_inst'] = j['inst_start_ms'] - j['worker_last_ms']
            m['wasm_read'] = j['wasm_read_end_ms'] - j['wasm_read_start_ms']
    if 'page' in r:
        p = r['page']
        m['page_boot'] = p['js_start_ms'] - p['nav_ms']
        m['glue_eval'] = p['worker_first_ms'] - p['js_start_ms']
        m['worker_new'] = p['worker_last_ms'] - p['worker_first_ms']
        m['pre_inst'] = p['inst_start_ms'] - p['worker_last_ms']
        m['wasm_inst'] = p['inst_end_ms'] - p['inst_start_ms']
        m['pool_load'] = p['runtime_ready_ms'] - p['inst_end_ms']
        m['model_fetch'] = p['model_fetch_end_ms'] - p['runtime_ready_ms']
        m['model_write'] = p['call_main_ms'] - p['model_fetch_end_ms']
        m['to_main'] = r['main_epoch_ms'] - p['call_main_ms']
        m['wasm_cached'] = 1.0 if p.get('wasm_resource', {}).get('transferSize') == 0 else 0.0
    return m


groups = {}
for r in rows:
    groups.setdefault((r['model'], r['build']), []).append(metrics(r))

keys = ['n_prompt', 'startup', 'js_boot', 'proc_exec', 'node_boot', 'page_boot', 'glue_eval', 'worker_new', 'pre_inst',
        'wasm_read', 'wasm_inst', 'pool_load', 'model_fetch', 'model_write', 'wasm_cached', 'to_main', 'model_load', 'tokenize', 'ctx_init',
        'prefill', 'first_sample', 'ttft', 'prefill_tps', 'dec_first', 'dec_steady_tps', 'sample_ms',
        'sample_pct', 'total', 'pf1', 'pf2', 'pf3', 'pf4', 'pf5']
with open(d / 'summary.csv', 'w', newline='') as f:
    w = csv.writer(f)
    w.writerow(['model', 'build', 'n'] + [x for k in keys for x in (k, k + '_cv')])
    for (model, build), ms in groups.items():
        row = [model, build, len(ms)]
        for k in keys:
            v = [m[k] for m in ms if k in m]
            if not v:
                row += ['', '']
                continue
            mean = st.mean(v)
            cv = 100 * st.stdev(v) / mean if len(v) > 1 and mean else 0
            row += [f'{st.median(v):.3f}', f'{cv:.1f}']
        w.writerow(row)
print(f'{d}/summary.csv  ({len(rows)} runs, {len(groups)} groups)')
