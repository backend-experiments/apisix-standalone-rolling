#!/usr/bin/env bash
# 전체 측정을 순서대로 돌린다. 결과는 results/summary.jsonl 에 한 줄씩 쌓인다.
# 사용: scripts/sweep.sh [그룹...]   그룹: base a_default a_tuned b drain fail restart
cd "$(dirname "$0")/.."
R=3
run() { # 이름 방식 rate dur pre -- 명령
  echo "== $1 $(date +%H:%M:%S)"; scripts/run.sh "$@" || echo "RUN FAILED: $1"; }
groups="${*:-base a_default a_tuned b drain fail restart}"
for g in $groups; do
 for i in $(seq 1 $R); do
  case "$g" in
   base)      # 지금 방식. 앱 기동 5초
     for rate in 50 200; do
       STARTUP_DELAY=5 run "base-r${rate}-$i" a $rate 50 10 -- scripts/deploy-baseline.sh; done ;;
   a_default) # 방식 A, apisix 기본 설정(DNS TTL = 서버가 준 600초)
     STARTUP_DELAY=5 DNS_WAIT=7 run "adef-r50-$i" a 50 60 10 -- scripts/deploy-a.sh ;;
   a_tuned)   # 방식 A, dns_resolver_valid=5
     for rate in 50 200; do
       APISIX_CONFIG=dnsttl5 STARTUP_DELAY=5 DNS_WAIT=7 run "atuned-r${rate}-$i" a $rate 60 10 -- scripts/deploy-a.sh; done ;;
   b)
     for rate in 50 200; do
       STARTUP_DELAY=5 DRAIN=2 run "b-r${rate}-$i" b $rate 50 10 -- scripts/deploy-b.sh; done ;;
   drain)     # 방식 B, 10초 걸리는 요청 5 req/s 를 함께 흘린다
     for d in 0 5 10 12; do
       SLOW_RATE=5 SLOW_MS=10000 STARTUP_DELAY=2 DRAIN=$d run "drain-d${d}-$i" b 50 50 10 -- scripts/deploy-b.sh; done
     SLOW_RATE=5 SLOW_MS=10000 STARTUP_DELAY=2 DRAIN=0 SHUTDOWN=graceful run "drain-graceful-$i" b 50 50 10 -- scripts/deploy-b.sh ;;
   fail)      # 새 컨테이너가 헬스체크를 통과하지 못한다
     for mode in crash unhealthy; do
       FAIL_MODE=$mode STARTUP_DELAY=2 HEALTH_TIMEOUT=15 run "fail-b-$mode-$i" b 50 40 10 -- scripts/deploy-b.sh
       APISIX_CONFIG=dnsttl5 FAIL_MODE=$mode STARTUP_DELAY=2 HEALTH_TIMEOUT=15 run "fail-atuned-$mode-$i" a 50 40 10 -- scripts/deploy-a.sh
     done
     FAIL_MODE=crash STARTUP_DELAY=2 HEALTH_TIMEOUT=15 run "fail-base-crash-$i" a 50 40 10 -- scripts/deploy-baseline.sh ;;
   restart)   # apisix 자체 재시작 · reload
     for rate in 50 200; do
       run "restart-r${rate}-$i" a $rate 40 10 -- docker compose restart apisix; done
     run "reload-r50-$i" a 50 40 10 -- docker compose exec -T apisix apisix reload ;;
  esac
 done
done
echo "SWEEP DONE"
