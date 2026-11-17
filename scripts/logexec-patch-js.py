#!/usr/bin/env python3
"""
Emscripten JS glue 를 계측 wasm 용으로 패치한다.

  logexec-patch-js.py <원본 glue.js> <원본 wasm 파일명> <계측 wasm 파일명> <출력 glue.js>

- wasmImports 에 log_execution 을 주입한다 (wasm-opt --log-execution 이 요구하는 import).
- pthread 빌드면 SharedArrayBuffer 안에 스레드별 전용 구간을 두어 경합 없이 센다.
  (한 배열을 공유하면 C[id]++ 가 원자적이지 않아 증가분이 대량 손실된다 — 실측 확인)
- 종료 시 메인 스레드가 전 스레드 합산을 LOGEXEC_OUT (기본 logexec.csv) 로 쓴다.

Emscripten 6.x glue 기준. 패턴이 안 맞으면 멈추고 알려준다.
"""
import re, sys
src, wasm_old, wasm_new, out = sys.argv[1:5]
s = open(src).read()

def need(cond, msg):
    if not cond: sys.exit(f"[patch] 실패: {msg}")

need(f'"{wasm_old}"' in s, f'glue 안에서 "{wasm_old}" 를 못 찾음')
s = s.replace(f'"{wasm_old}"', f'"{wasm_new}"', 1)

m = re.search(r'var wasmImports=\{', s) or re.search(r'wasmImports=\{', s)
need(m, 'wasmImports={ 를 못 찾음')
s = s[:m.end()] + 'log_execution:globalThis.__logExec,' + s[m.end():]

pthread = False
wk_old = 'worker=new Worker(pthreadMainJs,{workerData:"em-pthread",name:"em-pthread"})'
det_old = 'ENVIRONMENT_IS_PTHREAD=ENVIRONMENT_IS_WORKER&&worker_threads.workerData=="em-pthread"'
if wk_old in s:
    need(det_old in s, 'pthread 판별 코드를 못 찾음')
    s = s.replace(wk_old, 'worker=new Worker(pthreadMainJs,{workerData:{__t:"em-pthread",__sab:globalThis.__SAB},name:"em-pthread"})', 1)
    s = s.replace(det_old, 'ENVIRONMENT_IS_PTHREAD=ENVIRONMENT_IS_WORKER&&(worker_threads.workerData&&worker_threads.workerData.__t=="em-pthread")', 1)
    pthread = True

pre = r'''
// ---- 실행 계측 (logexec-patch-js.py) ----
var __NB = 1<<16;      // 블록 ID 상한
var __NT = 24;         // 최대 스레드 수
(function(){
  var wt=null; try { wt=require('node:worker_threads'); } catch(e) {}
  var isWorker = wt && !wt.isMainThread;
  var tid = wt ? wt.threadId : 0;
  var sab;
  if (isWorker && wt.workerData && wt.workerData.__sab) sab = wt.workerData.__sab;
  else { sab = new SharedArrayBuffer(__NB*__NT*8); globalThis.__SAB = sab; }
  var base = (tid % __NT) * __NB;
  var C = new Float64Array(sab);
  globalThis.__logExec = function(id){ C[base+id]++; };
  if (!isWorker) {
    var done=false;
    var dump=function(){
      if(done) return; done=true;
      var fs=require('fs'); var out=[]; var nt=0;
      for (var b=0;b<__NB;b++){ var sum=0; for (var t=0;t<__NT;t++) sum += C[t*__NB+b]; if (sum) out.push(b+','+sum); }
      for (var t=0;t<__NT;t++){ for (var b=0;b<__NB;b++) if (C[t*__NB+b]) { nt++; break; } }
      fs.writeFileSync((process.env.LOGEXEC_OUT||'logexec.csv'),'block_id,count\n'+out.join('\n')+'\n');
      process._rawDebug('[logexec] blocks='+out.length+' threads='+nt);
    };
    process.on('exit',dump); process.on('beforeExit',dump);
  }
})();
'''
open(out,'w').write(pre + s)
print(f"[patch] {out} 생성 ({'pthread' if pthread else '단일 스레드'} 빌드)")
