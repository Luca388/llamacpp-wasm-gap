#!/usr/bin/env python3
"""model-bench.sh 결과에서 native-pool / wasm 격차를 구해 이 저장소의 측정값(data/raw/model-bench)과 나란히 보인다.

  scripts/compare-gap.py                         # 기본: $WASM_STUDY/results/model-bench
  scripts/compare-gap.py <결과 폴더> [기준 폴더]   # 기준 기본: data/raw/model-bench

격차 = native-pool 처리량 / wasm 처리량 (tok/s 는 llama-bench 의 avg_ts, data/model_bench.csv 의 tok_per_sec 과 같다).
CPU 가 다르면 처리량 절대값은 달라진다. 비교할 것은 격차(배수)다.
"""
import csv
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILDS = ("native-pool", "wasm")


def load(d):
    """<build>-<model>-t<N>.csv -> {(model, test): {build: tok/s}}"""
    out = {}
    for f in sorted(Path(d).glob("*.csv")):
        build = next((b for b in BUILDS if f.name.startswith(b + "-")), None)
        if build is None:
            continue
        model = f.name[len(build) + 1:].rsplit("-t", 1)[0]
        for r in csv.DictReader(open(f)):
            test = "pp" if int(r["n_prompt"]) > 0 else "tg"
            out.setdefault((model, test), {})[build] = float(r["avg_ts"])
    return out


def gap(v):
    return v["native-pool"] / v["wasm"] if all(b in v for b in BUILDS) else None


def main():
    ws = Path(os.environ.get("WASM_STUDY", Path.home() / "wasm-study"))
    mine_dir = Path(sys.argv[1]) if len(sys.argv) > 1 else ws / "results" / "model-bench"
    ref_dir = Path(sys.argv[2]) if len(sys.argv) > 2 else ROOT / "data" / "raw" / "model-bench"
    mine, ref = load(mine_dir), load(ref_dir)
    if not mine:
        sys.exit(f"결과 없음: {mine_dir} (scripts/model-bench.sh 를 먼저 실행)")

    print(f"결과: {mine_dir}\n기준: {ref_dir}\n")
    print(f"{'model':<16}{'test':<5}{'native-pool':>12}{'wasm':>9}{'격차':>8}{'기준 격차':>10}{'차이':>8}")
    for (model, test), v in sorted(mine.items()):
        g, rg = gap(v), gap(ref.get((model, test), {}))
        cells = [f"{v.get(b, float('nan')):12.1f}" if b == "native-pool" else f"{v.get(b, float('nan')):9.1f}" for b in BUILDS]
        gs = f"{g:7.2f}x" if g else f"{'-':>8}"
        rs = f"{rg:9.2f}x" if rg else f"{'-':>10}"
        ds = f"{(g / rg - 1) * 100:+7.1f}%" if g and rg else f"{'-':>8}"
        print(f"{model:<16}{test:<5}{''.join(cells)}{gs}{rs}{ds}")
    if not any(gap(v) for v in mine.values()):
        print("\n격차를 구하려면 native-pool 과 wasm 결과가 모두 있어야 한다 (SEL='native-pool wasm').")


if __name__ == "__main__":
    main()
