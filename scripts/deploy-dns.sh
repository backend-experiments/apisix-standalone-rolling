#!/usr/bin/env bash
# DNS 기반 전환: 같은 서비스를 2개로 늘리고, 새 컨테이너가 헬스 체크를 통과하면 기존 컨테이너를 제거한다.
# APISIX 업스트림은 서비스 이름이라 어느 컨테이너로 보낼지는 DNS 조회 결과가 정한다.
source "$(dirname "$0")/lib.sh"
old="$(container_ids app)"
APP_VERSION="$NEW_VERSION" docker compose up -d --no-deps --scale app=2 --no-recreate app
new="$(docker compose ps -aq app | grep -v "$old")"
mark new_started
if ! wait_healthy "$new" "$HEALTH_TIMEOUT"; then
  docker stop "$new" >/dev/null; docker rm "$new" >/dev/null
  mark deploy_failed; exit 1
fi
mark new_healthy
sleep "$REMOVE_WAIT"
mark old_remove
docker stop "$old" >/dev/null; docker rm "$old" >/dev/null
mark old_removed
