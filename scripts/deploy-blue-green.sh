#!/usr/bin/env bash
# 블루-그린 전환: 쉬고 있는 서비스를 새 버전으로 기동하고, 헬스 체크를 통과하면 APISIX 업스트림을 바꾼다.
source "$(dirname "$0")/lib.sh"
if grep -q 'app_blue:8000' "$ROUTES"; then old=app_blue; new=app_green; else old=app_green; new=app_blue; fi
APP_VERSION="$NEW_VERSION" docker compose up -d --no-deps "$new"
mark new_started
if ! wait_healthy "$(docker compose ps -aq "$new")" "$HEALTH_TIMEOUT"; then
  docker compose rm -sf "$new" >/dev/null
  mark deploy_failed; exit 1
fi
mark new_healthy
switch_upstream "$old" "$new"
mark upstream_written
# 새 버전이 5번 연속 응답하면 반영된 것으로 본다
seen=0
for _ in $(seq 1 300); do
  case "$(probe)" in "$NEW_VERSION"*) seen=$((seen + 1));; *) seen=0;; esac
  [ "$seen" -ge 5 ] && break
  sleep 0.1
done
if [ "$seen" -lt 5 ]; then
  switch_upstream "$new" "$old"; sleep 3
  docker compose rm -sf "$new" >/dev/null
  mark deploy_failed; exit 1
fi
mark switch_confirmed
sleep "$REMOVE_WAIT"
mark old_remove
docker compose rm -sf "$old" >/dev/null
mark old_removed
