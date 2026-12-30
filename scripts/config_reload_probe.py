#!/usr/bin/env python3
"""apisix.yaml 변경이 재시작 없이 반영되는지, 몇 초 걸리는지 측정한다. 시각은 호스트의 시계 하나로 기록한다.

사용: config_reload_probe.py <방법> <반복 횟수> [첫 회차 번호]
방법을 바꿀 때마다, replace 는 회차마다 reset.sh dns 로 초기화한 뒤 실행한다. 파일을 교체하면 이후의 쓰기도 감지되지 않는다.
  overwrite     같은 파일에 덮어쓰기 (inode 유지)
  replace       임시 파일을 쓴 뒤 rename (inode 변경)
  syntax-error  yaml 문법 오류를 5초 동안 둔 뒤 정상 파일로 덮어쓰기
  schema-error  라우트에 uri 가 없는 파일을 5초 동안 둔 뒤 정상 파일로 덮어쓰기
"""
import json, os, re, subprocess, sys, time, urllib.error, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FILE = os.path.join(ROOT, ".runtime", "apisix.yaml")
URL = "http://127.0.0.1:9080/version"
INTERVAL, CONSECUTIVE, LIMIT, HOLD = 0.02, 40, 12, 5

UPSTREAM = '    upstream:\n      type: roundrobin\n      nodes:\n        "app:8000": 1\n#END\n'
VALID = 'routes:\n  - id: app\n    uri: /*\n    plugins:\n      response-rewrite:\n        headers:\n          set:\n            X-Revision: "%s"\n' + UPSTREAM
BROKEN = {"syntax-error": "routes:\n  - id: app\n    uri: /*\n    upstream: [broken\n#END\n",
          "schema-error": "routes:\n  - id: app\n" + UPSTREAM}

def get():
    try:
        with urllib.request.urlopen(URL, timeout=2) as r:
            return r.status, r.headers.get("X-Revision")
    except urllib.error.HTTPError as e:
        return e.code, e.headers.get("X-Revision")
    except OSError:
        return 0, None

def write(content, replace=False):
    path = FILE + ".tmp" if replace else FILE
    with open(path, "w") as f:
        f.write(content)
    if replace:
        os.replace(path, FILE)

def wait_revision(revision, limit):
    """새 값이 CONSECUTIVE 번 연속 나오면, 그 연속 구간의 첫 응답 시각을 돌려준다."""
    end, first, run = time.time() + limit, None, 0
    while time.time() < end:
        if get() == (200, str(revision)):
            first = first or time.time()
            run += 1
            if run >= CONSECUTIVE:
                return first
        else:
            first, run = None, 0
        time.sleep(INTERVAL)
    return None

def in_container():
    """APISIX 컨테이너 안에서 본 수정 시각과 X-Revision 값"""
    out = subprocess.run(["docker", "compose", "exec", "-T", "apisix", "sh", "-c",
                          "stat -c %Y conf/apisix.yaml; cat conf/apisix.yaml"], cwd=ROOT, capture_output=True, text=True).stdout
    rev = re.search(r'X-Revision: "(\d+)"', out)
    return int(out.split("\n")[0]), rev and int(rev.group(1))

method, count = sys.argv[1], int(sys.argv[2])
start = int(sys.argv[3]) if len(sys.argv) > 3 else 1
write(VALID % 0)
if wait_revision(0, 20) is None:
    sys.exit("초기 설정이 반영되지 않음")
time.sleep(2.2)  # 수정 시각의 단위가 1초라 앞선 쓰기와 구분되게 한다
for i in range(start, start + count):
    res = {"method": method, "round": i}
    if method in BROKEN:
        write(BROKEN[method])
        counts, end = {}, time.time() + HOLD
        while time.time() < end:
            status = str(get()[0])
            counts[status] = counts.get(status, 0) + 1
            time.sleep(INTERVAL)
        res["status_counts"] = counts
        t0 = time.time()
        write(VALID % i)
        t1 = wait_revision(i, LIMIT)
        res["recovered_s"] = t1 and round(t1 - t0, 3)
    else:
        before, _ = in_container()
        t0 = time.time()
        write(VALID % i, replace=method == "replace")
        t1 = wait_revision(i, LIMIT)
        after, revision = in_container()
        res.update(reflected_s=t1 and round(t1 - t0, 3), container_mtime_changed=before != after,
                   container_sees_new_content=revision == i)
    print(json.dumps(res), flush=True)
    time.sleep(2.2 + i * 0.137 % 1.0)  # APISIX 의 1초 확인 주기와 쓰는 시각의 간격을 회차마다 바꾼다
