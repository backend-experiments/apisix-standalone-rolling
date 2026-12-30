#!/usr/bin/env bash
# 컨테이너 재생성: 기존 컨테이너를 제거하고 같은 서비스를 새 버전으로 기동한다.
source "$(dirname "$0")/lib.sh"
APP_VERSION="$NEW_VERSION" docker compose up -d --no-deps app
mark new_started
if ! wait_healthy "$(docker compose ps -aq app)" "$HEALTH_TIMEOUT"; then
  mark deploy_failed; exit 1
fi
mark new_healthy
