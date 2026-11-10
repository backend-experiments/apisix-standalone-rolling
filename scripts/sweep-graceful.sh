#!/usr/bin/env bash
# graceful 종료 앱(SIGTERM 에 새 연결 거부 · 진행 중 요청 완료 후 종료)에서 drain 0초
cd "$(dirname "$0")/.."
run() { echo "== $1 $(date +%H:%M:%S)"; scripts/run.sh "$@" || echo "RUN FAILED: $1"; }
for i in 1 2; do SLOW_RATE=5 SLOW_MS=10000 STARTUP_DELAY=2 DRAIN=0 OLD_SHUTDOWN=graceful run "drain-graceful-$i" b 50 40 10 -- scripts/deploy-b.sh; done
SLOW_RATE=5 SLOW_MS=15000 STARTUP_DELAY=2 DRAIN=0 OLD_SHUTDOWN=graceful STOP_GRACE=10s run "drain-graceful-slow15-grace10-1" b 50 40 10 -- scripts/deploy-b.sh
echo GRACEFUL DONE
