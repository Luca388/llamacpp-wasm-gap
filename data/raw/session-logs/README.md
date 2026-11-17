# session-logs: 원본 파일이 없는 측정의 당시 터미널 출력

아래 수치들은 측정할 때 원본 파일(CSV, 중간 결과)을 남기지 않았다. 대신 측정을 실행한 Claude Code 세션 기록에
명령과 출력이 그대로 남아 있어, 그 부분을 발췌해 보존한다. 각 파일 머리에 주장, RESULTS.md 위치, 세션 id 앞자리,
시각(UTC), 대조 결과를 적었다. 경로는 `~`, 호스트명은 `<host>` 로 바꿨고 ANSI 색 코드는 지웠다.

| 파일 | 주장 | RESULTS.md 위치 |
|---|---|---|
| `01-omp-wait-policy.txt` | OMP_WAIT_POLICY 비교 표 (257.6 / 471.4 / 466.4, 118.4 / 147.2 / 148.6), OMP_PLACES 296.0 / 117.4 | 1절 참고 (native-omp) |
| `02-power-limit-trace.txt` | 전력 제한 추적: native 2376 -> 1717\~1735, wasm 424 -> 410\~413, 클럭 5300 / \~3850 / \~4012 MHz | 1절 전력 제한과 측정 상태 |
| `03-omp-reproducibility.txt` | omp 재현성: 434.6 -> 524.8 -> 460.8, 실행 내 cv 14.6%, 최대 21% | 1절 끝, 5절 해석 4 |
| `04-independent-rerun.txt` | 독립 재실행: wasm -1.3% / -1.0%, native-pool -2.9% / -0.6% | 측정 신뢰성과 한계 > 실행 순서 |
| `05a-logexec-method-checks.txt` | 계측 지점 15,207, (a) 0.00% / +0.12%, (b) wasm-interp 2,803 / 2,352 / 923 / 782, 과대계상 20\~32% | 6절 측정 방법, 방법 검증 |
| `05b-logexec-8thread-runs.txt` | 8스레드 계측 총합, +1.14%, "계측 오버헤드 약 1.4배" | 6절 |
| `05c-logexec-contended-rerun.txt` | 코어 겹친 재실행 +18%, ggml_graph_compute_thread 11.1% | 6절 (c) 주의, 스레드 영향 |
| `05d-simd-off-smt-rerun.txt` | SIMD 커널 제외 계측의 SMT 켬/끔 비교 (SIMD 수 같음, 총합 0.04%) | 6절 SIMD 커널만 제외 |
| `06-memory-bandwidth.txt` | 읽기 대역폭 76.5 GB/s, native-pool 유효 대역폭 66\~94%, wasm 8\~54 GB/s | 1절 끝, 3-2절 해석 1 |
| `07a-first-prefill-28core.txt` | 28코어 허용해도 첫 prefill 이 빨라지지 않음 (93\~110 vs 108\~116) | 8-2 |
| `07b-wasm-read-after-workers.txt` | .wasm 읽기 단독 1 ms vs 워커 16개 생성 직후 42\~60 ms | 8-4 |
| `07c-static-opcodes.txt`, `07c-static-opcodes.py` | 정적 명령어 수 wasm64 +3.1% (재생성 스크립트와 결과, 원래 출력) | 9-1 |
| `08-ram.txt` | 측정 머신 RAM (논문 표 1 의 32 GB) | 논문 표 1 |

대조 결과 문서와 다른 값 (각 파일 머리에 자세히):
- `05b`: "계측 오버헤드 약 1.4배" 의 비교 대상(49.91)은 계측 없는 실행이 아니라 스레드 0 만 기록된 계측 실행이다.
  계측 없는 값(pp512/tg128)과 대략 비교하면 1.8\~1.9배.
- `05c`: 코어 겹친 재실행의 총 명령어 증가는 +16.7% (문서는 +18%).
- `01`: 표의 SmolLM2 열과 Qwen 열은 서로 다른 실행에서 왔다 (결론은 같음).
- `04`: native-pool 의 -2.9% / -0.6% 는 pp/tg 가 아니라 pp 의 Q4_K / Q4_0.
- `06`: RESULTS 는 대역폭 근거를 "1절", "2절" 이라 적었지만 그 절에는 대역폭 표가 없다.
- `02`: 지속 구간 최댓값은 1735.5, cv 는 0.24% (문서는 1735, 0.3%).
