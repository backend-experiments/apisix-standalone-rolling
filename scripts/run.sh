#!/usr/bin/env bash
# 한 회 측정. 사용: run.sh <이름> <a|b> <rate> <총 초> <사전 초> -- <배포 명령...>
# 환경: OLD_SHUTDOWN(옛 컨테이너 종료 방식 graceful|immediate) SLOW_RATE (지연 엔드포인트 부하 req/s, 0=없음) SLOW_MS (지연 ms)
source "$(dirname "$0")/lib.sh"
name="$1"; method="$2"; rate="$3"; dur="$4"; pre="$5"; shift 6
export RUN="$name"
rm -f "results/$name".*
scripts/reset.sh "$method" >/dev/null || exit 1
slow_pid=""
if [ "${SLOW_RATE:-0}" -gt 0 ]; then
  docker compose exec -T load loadgen run -url "http://apisix:9080/slow?ms=${SLOW_MS:-10000}" -rate "$SLOW_RATE" -dur "${dur}s" \
    -timeout 40s -out "/results/$name.slow.csv" -events "/results/$name.events.csv" -tag slow &
  slow_pid=$!
fi
docker compose exec -T load loadgen run -url http://apisix:9080/version -rate "$rate" -dur "${dur}s" \
  -out "/results/$name.csv" -events "/results/$name.events.csv" -tag main &
main_pid=$!
sleep "$pre"
mark deploy_start
set +e
"$@" > "results/$name.deploy.log" 2>&1
rc=$?
set -e
mark "deploy_exit_$rc"
wait "$main_pid" ${slow_pid:+"$slow_pid"}
python3 scripts/analyze.py "$name" "results/$name.csv" "results/$name.events.csv" | python3 -c "
import json,sys; d=json.load(sys.stdin); d['deploy_rc']=$rc; print(json.dumps(d,ensure_ascii=False))" | tee -a results/summary.jsonl
if [ -f "results/$name.slow.csv" ]; then
  python3 scripts/analyze.py "$name.slow" "results/$name.slow.csv" "results/$name.events.csv" | tee -a results/summary.jsonl
fi
