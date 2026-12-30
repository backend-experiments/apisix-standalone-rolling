#!/usr/bin/env python3
"""회차의 요청 기록과 이벤트 기록을 집계해 json 한 줄로 출력한다. 사용: analyze.py <측정>/<조건>-<회차>"""
import csv, json, os, sys

def failed(r):
    return r["status"] != "200" or r["error"] != ""

def kind(r):
    e = r["error"]
    if r["status"] != "0":
        return r["status"] if not e else "body_error"
    for text, name in (("Client.Timeout", "timeout"), ("awaiting headers", "timeout"),
                       ("connection refused", "connection_refused"), ("no such host", "name_not_found"),
                       ("connection reset", "connection_reset"), ("EOF", "connection_closed")):
        if text in e:
            return name
    return "other: " + e

def summarize(path, events):
    with open(path) as f:
        rows = list(csv.DictReader(f))
    wall0 = int(rows[0]["start_ms"])
    bad = [r for r in rows if failed(r)]
    out = {"requests": len(rows), "failed": len(bad)}
    if bad:
        t = [float(r["offset_ms"]) / 1000 for r in bad]
        out["first_failure_s"], out["last_failure_s"] = round(min(t), 2), round(max(t), 2)
        out["failure_span_s"] = round(max(t) - min(t), 2)
        kinds = {}
        for r in bad:
            kinds[kind(r)] = kinds.get(kind(r), 0) + 1
        out["failure_kinds"] = kinds
    versions = {}
    for r in rows:
        if not failed(r):
            v = r["body"].split(" ")[0]
            versions[v] = versions.get(v, 0) + 1
    out["versions"] = versions
    steps = [(wall0, "load_start")] + [(ms, n) for ms, n in events if not n.startswith("main_load")]
    phases = {}
    for i, (ms, n) in enumerate(steps):
        end = steps[i + 1][0] if i + 1 < len(steps) else float("inf")
        seg = [r for r in rows if ms <= int(r["start_ms"]) < end]
        phases[n] = {"requests": len(seg), "failed": sum(map(failed, seg))}
    out["after_step"] = phases
    return out, wall0

run = sys.argv[1]
base = os.path.join("reports", run)
events = []
for line in open(base + ".events.csv"):
    ms, n = line.strip().split(",", 1)
    events.append((int(ms), n))
events.sort()
measurement, name = run.split("/")
condition, round_no = name.rsplit("-", 1)
main, wall0 = summarize(base + ".requests.csv", events)
res = {"measurement": measurement, "condition": condition, "round": int(round_no), **main,
       "steps_s": {n: round((ms - wall0) / 1000, 2) for ms, n in events},
       "containers_after": open(base + ".containers.txt").read().split("\n")[:-1]}
if os.path.exists(base + ".long-requests.csv"):
    res["long_requests"] = summarize(base + ".long-requests.csv", events)[0]
print(json.dumps(res, ensure_ascii=False))
