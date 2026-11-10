#!/usr/bin/env python3
"""부하 csv + 이벤트 csv 를 요약해 한 줄 json 으로 출력한다."""
import csv, json, statistics, sys

def load(path):
    with open(path) as f:
        return list(csv.DictReader(f))

def pct(v, p):
    v = sorted(v)
    return v[min(len(v) - 1, int(len(v) * p))] if v else None

def summarize(rows, events):
    t0 = int(rows[0]["start_ms"])
    ok = [r for r in rows if r["code"] == "200" and not r["err"]]
    bad = [r for r in rows if not (r["code"] == "200" and not r["err"])]
    out = {"total": len(rows), "failed": len(bad)}
    if bad:
        ts = [int(r["start_ms"]) for r in bad]
        out["fail_first_s"] = round((min(ts) - t0) / 1000, 2)
        out["fail_span_s"] = round((max(ts) - min(ts)) / 1000, 2)
        kinds = {}
        for r in bad:
            k = r["code"] if r["code"] != "0" else (r["err"][-40:] or "err")
            kinds[k] = kinds.get(k, 0) + 1
        out["fail_kinds"] = kinds
    else:
        out["fail_span_s"] = 0
    lat = [float(r["lat_ms"]) for r in ok]
    out["p50_ms"] = round(pct(lat, 0.5), 1) if lat else None
    out["p99_ms"] = round(pct(lat, 0.99), 1) if lat else None
    out["max_ok_ms"] = round(max(lat), 1) if lat else None
    # 버전별 첫 · 마지막 등장 시각
    vers = {}
    for r in ok:
        v = r["body"].split(" ")[0]
        s = (int(r["start_ms"]) - t0) / 1000
        a = vers.setdefault(v, [s, s, 0])
        a[0] = min(a[0], s); a[1] = max(a[1], s); a[2] += 1
    out["versions"] = {k: {"first_s": round(a[0], 2), "last_s": round(a[1], 2), "n": a[2]} for k, a in vers.items()}
    out["events_s"] = {n: round((ms - t0) / 1000, 2) for ms, n in events}
    # 이벤트 사이 구간별 실패 수 (배포 단계별로 어디서 실패가 났는지)
    marks = sorted((ms, n) for ms, n in events if "_load_" not in n)
    if marks:
        edges = [(int(rows[0]["start_ms"]), "pre")] + marks
        phases = {}
        for i, (ms, n) in enumerate(edges):
            end = edges[i + 1][0] if i + 1 < len(edges) else float("inf")
            seg = [r for r in rows if ms <= int(r["start_ms"]) < end]
            f = sum(1 for r in seg if not (r["code"] == "200" and not r["err"]))
            if seg:
                phases[f"after_{n}"] = [len(seg), f]
        out["phases_total_failed"] = phases
    return out

if __name__ == "__main__":
    run, path_csv, path_ev = sys.argv[1], sys.argv[2], sys.argv[3]
    rows = load(path_csv)
    ev = []
    try:
        for line in open(path_ev):
            ms, n = line.strip().split(",", 1)
            ev.append((int(ms), n))
    except FileNotFoundError:
        pass
    res = summarize(rows, ev)
    res["run"] = run
    print(json.dumps(res, ensure_ascii=False))
