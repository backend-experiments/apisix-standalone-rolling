#!/usr/bin/env bash
# 측정 2 관찰용: 새 컨테이너를 추가만 하고 옛것은 제거하지 않는다. DNS 에 새 IP 가 보이는 시각을 이벤트로 남긴다.
source "$(dirname "$0")/lib.sh"
NEW="${NEW_VERSION:-v2}"
mark scale_cmd
APP_VERSION="$NEW" docker compose up -d --no-deps --scale app=2 --no-recreate app >/dev/null 2>&1
mark scale_cmd_returned
for i in $(seq 1 100); do
  n=$(docker compose exec -T load dig +short app | wc -l | tr -d ' ')
  [ "$n" -ge 2 ] && { mark dns_has_2_ips; break; }
  sleep 0.1
done
