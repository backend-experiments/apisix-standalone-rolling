#!/usr/bin/env bash
# 실험 구성을 초기 상태로 되돌린다. 사용: reset.sh <a|b> [apisix config 변형 파일]
source "$(dirname "$0")/lib.sh"
method="$1"
docker compose down -v --remove-orphans -t 2 >/dev/null 2>&1
cp "apisix/apisix.${method}.yaml" apisix/apisix.yaml
touch apisix/apisix.yaml
cp "apisix/config.${APISIX_CONFIG:-default}.yaml" apisix/config.yaml
if [ "$method" = a ]; then svc=app; else svc=app_blue; fi
env -u STARTUP_DELAY -u FAIL_MODE SHUTDOWN="${OLD_SHUTDOWN:-immediate}" APP_VERSION=v1 docker compose up -d apisix "$svc" load >/dev/null 2>&1
wait_healthy "$(docker compose ps -q "$svc")" 60 || { echo "reset: $svc 헬스 실패" >&2; exit 1; }
for i in $(seq 1 30); do
  out=$(probe version)
  case "$out" in v1*) echo "reset ok: $out"; exit 0;; esac
  sleep 0.5
done
echo "reset: apisix 응답 없음" >&2; exit 1
