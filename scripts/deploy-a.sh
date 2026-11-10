#!/usr/bin/env bash
# 방식 A: 같은 서비스를 scale 2 로 늘려 새 컨테이너를 추가 → 헬스 확인 → 옛 컨테이너 제거 (→ scale 1)
# 업스트림 app:8080 은 그대로. APISIX 가 새 IP 를 알게 되는 시점은 DNS 재조회에 달려 있다.
# 환경: NEW_VERSION, HEALTH_TIMEOUT(초), DNS_WAIT (헬스 통과 뒤 옛것 제거 전 대기 초. 0=즉시 | seen=APISIX 가 새 버전을 응답할 때까지), DRAIN(초)
source "$(dirname "$0")/lib.sh"
NEW="${NEW_VERSION:-v2}"; HT="${HEALTH_TIMEOUT:-60}"
old=$(cids app)
APP_VERSION="$NEW" docker compose up -d --no-deps --scale app=2 --no-recreate app
new=$(comm -13 <(echo "$old") <(cids app))
mark new_started
if ! wait_healthy "$new" "$HT"; then
  echo "새 컨테이너가 ${HT}초 안에 healthy 가 되지 못함 → 새것 제거, 중단"
  docker rm -f $new >/dev/null
  mark deploy_failed_cleaned
  exit 1
fi
mark new_healthy
case "${DNS_WAIT:-0}" in
  0) ;;
  seen)
    for i in $(seq 1 600); do
      case "$(probe version)" in "$NEW"*) break;; esac
      sleep 0.5
    done
    mark apisix_saw_new ;;
  *) sleep "$DNS_WAIT" ;;
esac
[ "${DRAIN:-0}" != 0 ] && sleep "$DRAIN"
mark old_remove
docker rm -f $old >/dev/null
mark old_removed
