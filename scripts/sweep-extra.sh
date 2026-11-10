#!/usr/bin/env bash
# 추가 측정: B 반복, B 실패 경로 반복, graceful 종료 drain, apisix reload · 재시작
cd "$(dirname "$0")/.."
run() { echo "== $1 $(date +%H:%M:%S)"; scripts/run.sh "$@" || echo "RUN FAILED: $1"; }
for i in 2 3; do STARTUP_DELAY=5 DRAIN=2 run "b-r50-$i" b 50 40 10 -- scripts/deploy-b.sh; done
for i in 1 2 3; do STARTUP_DELAY=5 DRAIN=2 run "b-r200-$i" b 200 40 10 -- scripts/deploy-b.sh; done
for i in 2 3; do FAIL_MODE=crash STARTUP_DELAY=2 HEALTH_TIMEOUT=12 run "fail-b-crash-$i" b 50 35 10 -- scripts/deploy-b.sh; done
for i in 1 2 3; do FAIL_MODE=unhealthy STARTUP_DELAY=2 HEALTH_TIMEOUT=12 run "fail-b-unhealthy-$i" b 50 35 10 -- scripts/deploy-b.sh; done
for i in 1 2; do SLOW_RATE=5 SLOW_MS=10000 STARTUP_DELAY=2 DRAIN=0 OLD_SHUTDOWN=graceful run "drain-graceful-$i" b 50 40 10 -- scripts/deploy-b.sh; done
SLOW_RATE=5 SLOW_MS=15000 STARTUP_DELAY=2 DRAIN=0 OLD_SHUTDOWN=graceful STOP_GRACE=10s run "drain-graceful-slow15-grace10-1" b 50 40 10 -- scripts/deploy-b.sh
run "reload-r50-1" a 50 35 10 -- docker compose exec -T apisix apisix reload
run "restart-r50-1" a 50 35 10 -- docker compose restart apisix
echo EXTRA DONE
