# Chrome 측정 (RESULTS 11, 12, 13절)

같은 llama.cpp 소스·컴파일 설정의 llama-bench 를 Node.js 와 Chrome 에서 교차(ABBA) 순서로 잰다.

```bash
bash build-web.sh                       # build-wasm-web-bench (MEMFS, PROXY_TO_PTHREAD) 생성
npm ci                                  # 이 폴더에서. puppeteer-core 25.12.0 (package-lock.json)
# Chrome for Testing 154.0.8037.57: https://googlechromelabs.github.io/chrome-for-testing/
#   npx @puppeteer/browsers install chrome@154.0.8037.57   (다른 버전이면 실행 스크립트가 경고한다)
CHROME=<chrome 실행 파일> OUTDIR=~/wasm-study/results/chrome bash run-bench.sh
```

- `bench.html` 은 모델을 fetch 해 메모리 파일시스템에 쓰고 `callMain` 으로 llama-bench 를 실행한다. main 은 워커에서 돈다 (`PROXY_TO_PTHREAD`).
- `run-chrome.mjs` 는 COOP/COEP 헤더(SharedArrayBuffer 필요)를 주는 로컬 서버와 headless Chrome 을 띄우고 결과를 `.json` 과 `.meta`(Chrome·V8 버전, cross-origin isolation 여부)로 저장한다. 실행마다 새 브라우저.
- decode 는 스핀 배리어라 벤치 코어(P코어 8개)에 다른 프로세스가 끼면 크게 흔들린다. 첫 시도에서 decode CV 가 17\~52% 로 나와 폐기했다
  (다른 프로세스가 P코어에 스케줄된 것이 원인으로 보임. 측정 도구 자신의 프로세스를 E코어로 옮기고 재측정). 다른 작업을 멈추고 돌릴 것.

## 엔드투엔드 (RESULTS 12절)

```bash
bash build-e2e-web.sh                   # ~/wasm-study/e2e-bin/e2e-web.{js,wasm}
CHROME=<chrome> python3 run-e2e-chrome.py                     # native / Node / Chrome 첫 방문·eager·재방문, reps 10
CHROME=<chrome> PREFILL_REPS=5 REPS=3 NGEN=64 OUTDIR=... python3 run-e2e-chrome.py   # JIT 워밍업 진단
python3 ../e2e/summarize-e2e.py <OUTDIR>
```

- `e2e.html`: 페이지 단계 시각(이동 시작, 워커 생성, instantiateStreaming, 모델 받기·쓰기, callMain, 종료)을 기록한다.
- `run-e2e-chrome.mjs <cold|eager|revisit>`: revisit 은 같은 브라우저에서 두 번 방문하고 두 번째를 기록한다 (`.js`/`.wasm` 캐시 가능, 모델 `no-store`).

## 검증 최소 세트 (RESULTS 13절)

원인 분석은 Node 에서 했고, Chrome 에서는 핵심 결론이 유지되는지만 본다 (SIMD 커널 켬/끔, wasm32/wasm64, Qwen 스레드, greedy 계산 결과).

```bash
bash build-web-all.sh                   # build-wasm-web-bench, build-wasm32-web-bench, build-wasm-generic-web-bench
CHROME=<chrome> bash run-validation.sh  # 약 1시간
python3 summarize-validation.py ~/wasm-study/results/chrome-validation ../data
```
