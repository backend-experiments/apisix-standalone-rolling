#!/usr/bin/env bash
# 구성을 v1 이 실행 중인 처음 상태로 만든다. 사용: reset.sh <dns|blue-green> [default|dns-cache-5s]
source "$(dirname "$0")/lib.sh"
routes="$1"; config="${2:-default}"
docker compose down -v --remove-orphans -t 2 >/dev/null 2>&1
mkdir -p .runtime
cp "apisix/routes.$routes.yaml" "$ROUTES"
cp "apisix/config.$config.yaml" .runtime/config.yaml
if [ "$routes" = dns ]; then service=app; else service=app_blue; fi
STARTUP_DELAY=0 STARTUP_FAILURE= APP_VERSION=v1 docker compose up -d apisix "$service" load >/dev/null 2>&1
wait_healthy "$(docker compose ps -q "$service")" 60 || { echo "초기화 실패: $service 헬스 체크" >&2; exit 1; }
for _ in $(seq 1 60); do
  case "$(probe)" in v1*) sleep 2; exit 0;; esac
  sleep 0.5
done
echo "초기화 실패: APISIX 응답 없음" >&2; exit 1
