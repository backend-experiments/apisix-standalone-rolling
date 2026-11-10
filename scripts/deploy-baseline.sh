#!/usr/bin/env bash
# 기준선: 지금 방식. 컨테이너를 재생성한다 (옛것 제거 후 새것 기동 → 순단)
source "$(dirname "$0")/lib.sh"
NEW="${NEW_VERSION:-v2}"
APP_VERSION="$NEW" docker compose pull app >/dev/null 2>&1 || true   # 로컬 이미지라 실패해도 무시
APP_VERSION="$NEW" docker compose up -d --no-deps app
wait_healthy "$(docker compose ps -q app)" "${HEALTH_TIMEOUT:-60}"
mark new_healthy
