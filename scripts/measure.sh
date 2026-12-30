#!/usr/bin/env bash
# 전체 측정을 실행한다. 결과는 reports/ 와 reports/summary.jsonl 에 기록한다.
# 사용: measure.sh [측정...]   측정: deploy startup-failure long-requests gateway config-reload
source "$(dirname "$0")/lib.sh"
ROUNDS="${ROUNDS:-3}"
METHODS="recreate dns dns-cache-5s blue-green"

run() {
  echo "$(date +%H:%M:%S) $1"
  scripts/run.sh "$@" >> reports/summary.jsonl || echo "측정 실패: $1"
}

# 배포 방식 하나를 측정한다. deploy <회차 이름> <배포 방식> <요청률> <부하 시간>
deploy() {
  case "$2" in
    recreate)     run "$1" dns default "$3" "$4" -- scripts/deploy-recreate.sh ;;
    dns)          run "$1" dns default "$3" "$4" -- scripts/deploy-dns.sh ;;
    dns-cache-5s) run "$1" dns dns-cache-5s "$3" "$4" -- scripts/deploy-dns.sh ;;
    blue-green)   run "$1" blue-green default "$3" "$4" -- scripts/deploy-blue-green.sh ;;
  esac
}

# 설정 반영을 측정한다. 앞선 파일 교체의 영향을 받지 않게 매번 초기화한다. probe_config <방법> <반복 횟수> [첫 회차 번호]
probe_config() {
  echo "$(date +%H:%M:%S) config-reload/$1 ${3:-}"
  scripts/reset.sh dns || return 1
  python3 scripts/config_reload_probe.py "$@" >> "reports/config-reload/$1.jsonl"
  docker compose logs --no-log-prefix apisix 2>&1 | grep -E 'apisix.yaml|failed to check' | grep -v 'GET /' >> "reports/config-reload/$1.apisix.log"
}

scripts/record-environment.sh || exit 1
for measurement in ${*:-deploy startup-failure long-requests gateway config-reload}; do
  if [ "$measurement" = config-reload ]; then
    mkdir -p reports/config-reload
    rm -f reports/config-reload/*
    probe_config overwrite 12
    for round in 1 2 3 4 5; do probe_config replace 1 "$round"; done
    probe_config syntax-error 3
    probe_config schema-error 3
    continue
  fi
  for round in $(seq 1 "$ROUNDS"); do
    case "$measurement" in
      deploy)
        for rate in 50 200; do for method in $METHODS; do
          STARTUP_DELAY=5 deploy "deploy/$method-${rate}rps-$round" "$method" "$rate" 60
        done; done ;;
      startup-failure)
        for failure in exit unhealthy; do for method in $METHODS; do
          STARTUP_DELAY=2 STARTUP_FAILURE=$failure HEALTH_TIMEOUT=15 deploy "startup-failure/$method-$failure-$round" "$method" 50 45
        done; done ;;
      long-requests)
        export STARTUP_DELAY=2
        LONG_REQUEST_MS=10000 SHUTDOWN=immediate REMOVE_WAIT=0  deploy "long-requests/immediate-wait0s-grace30s-request10s-$round" blue-green 50 40
        LONG_REQUEST_MS=10000 SHUTDOWN=immediate REMOVE_WAIT=11 deploy "long-requests/immediate-wait11s-grace30s-request10s-$round" blue-green 50 40
        LONG_REQUEST_MS=10000 SHUTDOWN=graceful REMOVE_WAIT=0 deploy "long-requests/graceful-wait0s-grace30s-request10s-$round" blue-green 50 40
        LONG_REQUEST_MS=15000 SHUTDOWN=graceful REMOVE_WAIT=0 STOP_GRACE=10s deploy "long-requests/graceful-wait0s-grace10s-request15s-$round" blue-green 50 40
        unset STARTUP_DELAY ;;
      gateway)
        for rate in 50 200; do
          run "gateway/reload-${rate}rps-$round" dns default "$rate" 35 -- docker compose exec -T apisix apisix reload
          run "gateway/restart-${rate}rps-$round" dns default "$rate" 35 -- docker compose restart apisix
        done ;;
    esac
  done
done
docker compose down -v --remove-orphans -t 2 >/dev/null 2>&1
echo "측정 완료"
