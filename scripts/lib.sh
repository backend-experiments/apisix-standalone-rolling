#!/usr/bin/env bash
# 공통 함수. 다른 스크립트가 source 한다.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
ROUTES="$ROOT/.runtime/apisix.yaml"
NEW_VERSION=v2
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-60}"   # 헬스 체크 통과를 기다리는 상한(초)
REMOVE_WAIT="${REMOVE_WAIT:-7}"          # 기존 컨테이너를 제거하기 전 대기(초)

# 배포 단계의 시각을 기록한다. RUN 은 reports/ 아래의 회차 경로
mark() { docker compose exec -T load loadgen mark "$1" "/reports/${RUN}.events.csv"; }

# APISIX 를 거쳐 /version 응답을 받는다 (실패하면 빈 문자열)
probe() { docker compose exec -T load wget -q -T 2 -O- http://apisix:9080/version 2>/dev/null || true; }

# 컨테이너가 헬스 체크를 통과할 때까지 기다린다. 시간 초과나 종료면 1
wait_healthy() {
  local cid="$1" end=$((SECONDS + $2)) st
  while [ "$SECONDS" -lt "$end" ]; do
    st=$(docker inspect -f '{{if .State.Running}}{{.State.Health.Status}}{{else}}exited{{end}}' "$cid" 2>/dev/null || echo exited)
    [ "$st" = healthy ] && return 0
    [ "$st" = exited ] && return 1
    sleep 0.2
  done
  return 1
}

# 업스트림의 서비스 이름을 바꾼다. 단일 파일 바인드 마운트라 같은 파일에 덮어쓴다
switch_upstream() {
  local content; content="$(sed "s/$1:8000/$2:8000/" "$ROUTES")"
  printf '%s\n' "$content" > "$ROUTES"
}

container_ids() { docker compose ps -q "$1" | sort; }
