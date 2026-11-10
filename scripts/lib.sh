#!/usr/bin/env bash
# 공통 함수. 다른 스크립트가 source 한다.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
RUN="${RUN:-adhoc}"

mark() { docker compose exec -T load loadgen mark "$1" "/results/${RUN}.events.csv"; }

# apisix 를 통해 /version 응답을 한 줄 받는다 (실패 시 빈 문자열)
probe() { docker compose exec -T load wget -q -T 2 -O- "http://apisix:9080/${1:-version}" 2>/dev/null || true; }

# 컨테이너 헬스가 healthy 가 될 때까지. 반환 0=healthy 1=시간 초과 · 종료
wait_healthy() {
  local cid="$1" timeout="${2:-60}" t=0 st
  while [ "$t" -lt $((timeout * 5)) ]; do
    st=$(docker inspect -f '{{if .State.Running}}{{.State.Health.Status}}{{else}}exited{{end}}' "$cid" 2>/dev/null || echo gone)
    [ "$st" = healthy ] && return 0
    [ "$st" = exited ] || [ "$st" = gone ] && return 1
    sleep 0.2; t=$((t + 1))
  done
  return 1
}

cids() { docker compose ps -q "$1" | sort; }
