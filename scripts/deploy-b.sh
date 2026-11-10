#!/usr/bin/env bash
# 방식 B: 새 컨테이너(다른 이름) 기동 → 헬스 확인 → apisix.yaml 업스트림 노드 교체 → 반영 확인 → drain → 옛것 제거
# 색깔 서비스(app_blue / app_green)를 번갈아 쓰므로 배포가 끝나면 컨테이너는 다시 1개다.
# 환경: NEW_VERSION, HEALTH_TIMEOUT, DRAIN(초, 반영 확인 뒤 옛것 제거 전 대기)
source "$(dirname "$0")/lib.sh"
NEW="${NEW_VERSION:-v2}"; HT="${HEALTH_TIMEOUT:-60}"
YAML="$ROOT/apisix/apisix.yaml"
if grep -q 'app_blue:8080' "$YAML"; then active=app_blue; idle=app_green; else active=app_green; idle=app_blue; fi
echo "active=$active idle=$idle"
APP_VERSION="$NEW" docker compose up -d --no-deps "$idle"
mark new_started
if ! wait_healthy "$(docker compose ps -q "$idle")" "$HT"; then
  echo "새 컨테이너가 ${HT}초 안에 healthy 가 되지 못함 → 새것 제거, 중단 (apisix.yaml 은 건드리지 않음)"
  docker compose rm -sf "$idle" >/dev/null
  mark deploy_failed_cleaned
  exit 1
fi
mark new_healthy
# 같은 inode 를 유지하며 제자리 쓰기 (단일 파일 바인드 마운트는 inode 가 바뀌면 컨테이너가 못 본다)
sed "s/${active}:8080/${idle}:8080/" "$YAML" > "$YAML.tmp"
cat "$YAML.tmp" > "$YAML"; rm -f "$YAML.tmp"
mark yaml_written
# 반영 확인: 새 버전이 연속 5번 응답
ok=0
for i in $(seq 1 300); do
  case "$(probe version)" in "$NEW"*) ok=$((ok + 1));; *) ok=0;; esac
  [ "$ok" -ge 5 ] && break
  sleep 0.1
done
if [ "$ok" -lt 5 ]; then
  echo "apisix 가 새 업스트림을 반영하지 않음 → yaml 되돌리고 새것 제거, 중단"
  sed "s/${idle}:8080/${active}:8080/" "$YAML" > "$YAML.tmp"; cat "$YAML.tmp" > "$YAML"; rm -f "$YAML.tmp"
  docker compose rm -sf "$idle" >/dev/null
  mark deploy_failed_cleaned
  exit 1
fi
mark switched
[ "${DRAIN:-0}" != 0 ] && sleep "$DRAIN"
mark old_remove
docker compose rm -sf "$active" >/dev/null
mark old_removed
