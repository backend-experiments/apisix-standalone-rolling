#!/usr/bin/env bash
# 한 회차를 측정한다. 사용: run.sh <측정>/<조건>-<회차> <dns|blue-green> <default|dns-cache-5s> <요청률> <부하 시간(초)> -- <명령...>
# 환경 변수: LONG_REQUEST_MS (긴 요청의 소요 시간. 지정하면 5 req/s 를 함께 보낸다)
source "$(dirname "$0")/lib.sh"
export RUN="$1"; routes="$2"; config="$3"; rate="$4"; duration="$5"; shift 6
mkdir -p "$(dirname "reports/$RUN")"
rm -f "reports/$RUN".*
scripts/reset.sh "$routes" "$config" || exit 1
long_pid=""
if [ -n "${LONG_REQUEST_MS:-}" ]; then
  docker compose exec -T load loadgen run -url "http://apisix:9080/slow?ms=$LONG_REQUEST_MS" -rate 5 -dur "${duration}s" \
    -timeout 40s -out "/reports/$RUN.long-requests.csv" &
  long_pid=$!
fi
docker compose exec -T load loadgen run -url http://apisix:9080/version -rate "$rate" -dur "${duration}s" \
  -out "/reports/$RUN.requests.csv" -events "/reports/$RUN.events.csv" -tag main &
main_pid=$!
sleep 10
mark command_start
"$@" > "reports/$RUN.command.log" 2>&1
mark "command_exit_$?"
wait "$main_pid" $long_pid
docker compose ps -a --format '{{.Service}} {{.State}}' | grep '^app' | sort > "reports/$RUN.containers.txt"
python3 scripts/analyze.py "$RUN"
