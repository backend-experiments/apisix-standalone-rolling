#!/usr/bin/env python3
"""results/summary.jsonl 을 그룹별(이름에서 마지막 -N 제거) 표로 묶는다. 중앙값 · 최댓값."""
import json, re, statistics, sys, collections

path = sys.argv[1] if len(sys.argv) > 1 else "results/summary.jsonl"
groups = collections.OrderedDict()
for line in open(path):
    line = line.strip()
    if not line:
        continue
    d = json.loads(line)
    g = re.sub(r"-\d+(\.slow)?$", lambda m: m.group(1) or "", d["run"])
    groups.setdefault(g, []).append(d)

def med(v):
    return statistics.median(v) if v else None

print("| 그룹 | 회 | 실패 요청 (회별) | 중앙값 | 최댓값 | 실패 구간 s (회별) | 중앙값 | 최댓값 | 요청 수/회 | 배포 rc |")
print("|---|---|---|---|---|---|---|---|---|---|")
for g, ds in groups.items():
    f = [d["failed"] for d in ds]
    s = [d.get("fail_span_s", 0) for d in ds]
    print(f"| {g} | {len(ds)} | {', '.join(map(str, f))} | {med(f):g} | {max(f)} | {', '.join(f'{x:g}' for x in s)} | {med(s):g} | {max(s):g} | {ds[0]['total']} | {','.join(str(d.get('deploy_rc', '-')) for d in ds)} |")
print()
print("실패 종류 (그룹 합산):")
for g, ds in groups.items():
    k = collections.Counter()
    for d in ds:
        k.update(d.get("fail_kinds", {}))
    if k:
        print(f"- {g}: {dict(k)}")
