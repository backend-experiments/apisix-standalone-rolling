#!/usr/bin/env bash
# 측정 환경과 Docker 내장 DNS 의 TTL 을 reports/environment.txt 에 기록한다.
source "$(dirname "$0")/lib.sh"
scripts/reset.sh dns || exit 1
{
  echo "Docker $(docker version --format '{{.Server.Version}} {{.Server.Os}}/{{.Server.Arch}}')"
  echo "Compose $(docker compose version --short)"
  echo "APISIX $(docker compose exec -T apisix apisix version 2>/dev/null | tail -1)"
  echo "APISIX 워커 $(docker compose top apisix | grep -c 'worker process')개"
  echo "서비스 이름 app 의 DNS 응답 (이름, TTL, 종류, IP):"
  docker compose exec -T load dig +noall +answer app
} | tee reports/environment.txt
