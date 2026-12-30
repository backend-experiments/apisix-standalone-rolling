#!/usr/bin/env python3
"""reports/summary.jsonl 을 조건별 표로 출력한다."""
import collections, json, statistics

groups = collections.OrderedDict()
for line in open("reports/summary.jsonl"):
    d = json.loads(line)
    groups.setdefault((d["measurement"], d["condition"]), []).append(d)

def table(title, pick):
    rows = [(k, [pick(d) for d in ds]) for k, ds in groups.items() if pick(ds[0])]
    if not rows:
        return
    print(f"\n## {title}\n\n| 측정 | 조건 | 요청 수 | 실패 요청 (회차별) | 중앙값 | 최댓값 | 실패 구간, 초 (회차별) | 실패 종류 (합계) |")
    print("|---|---|---|---|---|---|---|---|")
    for (m, c), ds in rows:
        f = [d["failed"] for d in ds]
        kinds = collections.Counter()
        for d in ds:
            kinds.update(d.get("failure_kinds", {}))
        print(f"| {m} | {c} | {', '.join(str(d['requests']) for d in ds)} | {', '.join(map(str, f))} | {statistics.median(f):g} | {max(f)} "
              f"| {', '.join(str(d.get('failure_span_s', 0)) for d in ds)} | {dict(kinds) or '없음'} |")

table("일반 요청", lambda d: d)
table("긴 요청", lambda d: d.get("long_requests"))
