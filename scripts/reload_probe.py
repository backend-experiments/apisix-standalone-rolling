#!/usr/bin/env python3
"""측정 1: apisix.yaml 변경이 재시작 없이 반영되는가, 몇 초 걸리는가.

호스트의 한 시계로 (파일 쓰기 시각, 응답 헤더가 바뀐 시각)를 잰다. 20ms 간격으로 GET.
route 에 response-rewrite 플러그인으로 X-Rev 헤더를 심고, 숫자를 올려 가며 반영 시간을 잰다.

사용: reload_probe.py <mode> <반복>
  inplace : 제자리 쓰기 (inode 유지)         : cat new > apisix.yaml
  schema  : 문법은 맞고 스키마가 틀린 yaml (route 에 uri 누락). bad 와 같은 방식으로 판정
  rename  : 임시 파일 후 교체 (inode 변경)   : mv tmp apisix.yaml   (vim · sed -i · 대부분의 편집기)
  bad     : 문법이 틀린 yaml 을 넣고 기존 설정 유지 여부, 이어서 정상 yaml 로 복구되는지
"""
import json, os, subprocess, sys, time, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
YAML = os.path.join(ROOT, "apisix", "apisix.yaml")
URL = "http://127.0.0.1:9080/version"

TEMPLATE = """routes:
  - id: app
    uri: /*
    plugins:
      response-rewrite:
        headers:
          set:
            X-Rev: "{rev}"
    upstream:
      type: roundrobin
      nodes:
        "app:8080": 1
#END
"""

def get():
    try:
        with urllib.request.urlopen(URL, timeout=2) as r:
            return r.status, r.headers.get("X-Rev")
    except urllib.error.HTTPError as e:
        return e.code, e.headers.get("X-Rev")
    except Exception as e:
        return 0, None

def write(content, mode):
    if mode == "rename":
        tmp = YAML + ".new"
        with open(tmp, "w") as f:
            f.write(content)
        os.replace(tmp, YAML)
    else:
        with open(YAML, "w") as f:   # 제자리 쓰기 (O_TRUNC, 같은 inode)
            f.write(content)

def wait_rev(rev, limit=20, need=40):
    """첫 반영 시각을 돌려준다. 단 새 값이 need 번 연속 나와야 인정한다.
    요청마다 새 연결이라 워커가 섞이므로, 연속 성공은 모든 워커가 반영했다는 근사다."""
    t0 = time.time()
    first, run = None, 0
    while time.time() - t0 < limit:
        st, h = get()
        if st == 200 and h == str(rev):
            if run == 0:
                first = time.time()
            run += 1
            if run >= need:
                return first
        else:
            run = 0
        time.sleep(0.02)
    return None

def main():
    mode, n = sys.argv[1], int(sys.argv[2])
    out = []
    # 기준 rev 심기 (처음 한 번은 반영 대기)
    write(TEMPLATE.format(rev=0), "inplace")
    wait_rev(0, 20)
    time.sleep(2.2)  # mtime 초 단위 해상도를 넘겨 앞선 쓰기와 구분
    for i in range(1, n + 1):
        if mode in ("bad", "schema"):
            t0 = time.time()
            if mode == "bad":   # yaml 문법 오류
                write("routes:\n  - id: app\n    uri: /*\n    upstream: [broken\n#END\n", "inplace")
            else:               # 문법은 맞지만 스키마 위반 (route 에 uri 가 없음)
                write("routes:\n  - id: app\n    upstream:\n      type: roundrobin\n      nodes:\n        \"app:8080\": 1\n#END\n", "inplace")
            # 5초간 기존 설정이 계속 서비스하는지
            codes = {}
            end = time.time() + 5
            while time.time() < end:
                st, h = get()
                codes[f"{st}/{h}"] = codes.get(f"{st}/{h}", 0) + 1
                time.sleep(0.02)
            t1 = time.time()
            write(TEMPLATE.format(rev=i), "inplace")
            t2 = wait_rev(i)
            out.append({"i": i, "during_bad_5s": codes, "recover_s": round(t2 - t1, 3) if t2 else None})
            time.sleep(2.2)
            continue
        t0 = time.time()
        write(TEMPLATE.format(rev=i), mode)
        t1 = wait_rev(i, 12)
        out.append({"i": i, "mode": mode, "reflect_s": round(t1 - t0, 3) if t1 else None})
        # 시작 위상을 흩뜨린다: 0 ~ 1 초 사이 임의 대기 (apisix 의 1초 타이머와 쓰기 시각의 위상차를 분산)
        time.sleep(2.2 + (i * 0.137) % 1.0)
    for o in out:
        print(json.dumps(o, ensure_ascii=False))

main()
