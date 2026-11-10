#!/usr/bin/env bash
# 시간 제약으로 줄인 측정: 드레인 대기 없음 vs 10초, 실패 경로 1회씩
cd "$(dirname "$0")/.."
while pgrep -f scripts/run.sh >/dev/null; do sleep 1; done
run() { echo "== $1 $(date +%H:%M:%S)"; scripts/run.sh "$@" || echo "RUN FAILED: $1"; }
SLOW_RATE=5 SLOW_MS=10000 STARTUP_DELAY=2 DRAIN=0  run drain-d0-1  b 50 40 10 -- scripts/deploy-b.sh
SLOW_RATE=5 SLOW_MS=10000 STARTUP_DELAY=2 DRAIN=11 run drain-d11-1 b 50 40 10 -- scripts/deploy-b.sh
FAIL_MODE=crash STARTUP_DELAY=2 HEALTH_TIMEOUT=12 run fail-b-crash-1 b 50 35 10 -- scripts/deploy-b.sh
APISIX_CONFIG=dnsttl5 FAIL_MODE=unhealthy STARTUP_DELAY=2 HEALTH_TIMEOUT=12 run fail-atuned-unhealthy-1 a 50 35 10 -- scripts/deploy-a.sh
echo SHORT DONE
