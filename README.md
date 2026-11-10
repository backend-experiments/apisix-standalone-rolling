# apisix-standalone-rolling-lab

**compose 단일 노드에서 앞단 APISIX(standalone)를 두고, 배포 시점에만 컨테이너를 잠시 2개로 늘려 무중단 배포가 되는가.** 같은 앱을 3가지 배포 방식으로 바꿔 가며 실패 요청 수를 측정했습니다.

APISIX 3.15.0 (standalone, yaml) · Docker Compose · Go 앱 · 자작 부하 생성기(요청률 고정)

## TL;DR

**업스트림을 yaml 로 직접 바꾸는 방식(B)은 무중단이 됐고, 서비스명 DNS 에 기대는 방식(A)은 되지 않았습니다.** B 는 1회만 측정했습니다(7. 한계).

| 방식 | 50 req/s 실패 | 비고 |
|---|---|---|
| 지금(재생성) | 256\~259건 | 약 5초 순단 |
| A(같은 이름 2개) | 1\~1,869건 | APISIX 가 옛 IP 를 DNS 캐시로 유지 |
| B(이름 교체 + yaml) | 0건 | 최종 컨테이너 1개 |

B 를 쓰려면 yaml 을 제자리에 쓰고, 쓰기 전에 스키마를 검증하고, 가장 긴 요청 시간 이상 기다린 뒤 옛 컨테이너를 지웁니다.

## 1. 무엇을 왜 확인하려 했나

서비스마다 컨테이너 1개이고 `docker compose pull <svc> && docker compose up -d --no-deps <svc>` 로 배포하면 컨테이너가 재생성되는 동안 요청이 끊깁니다. 상시 2개 운영은 부담스럽습니다. **배포하는 동안만 2개이고 끝나면 1개**로 두면서 순단을 없앨 수 있는지 확인합니다.

가설(사람이 세운 것):

1. 새 컨테이너가 기동에 실패해도 기존이 그대로 서비스합니다.
2. 성공 시 요청 손실 없이 전환됩니다.
3. 최종 형상은 컨테이너 1개로 지금과 같습니다.

## 2. 리서치: 측정 전에 확인한 것

- **standalone 은 파일을 1초 간격으로 확인합니다.** `conf/apisix.yaml` 끝에 `#END` 가 있어야 로드합니다. [배포 모드 문서](https://apisix.apache.org/docs/apisix/deployment-modes/)에 있고, 구현은 [config_yaml.lua](https://github.com/apache/apisix/blob/3.15.0/apisix/core/config_yaml.lua)입니다. `timer.every(1, ...)` 로 돌고, 파일 mtime 이 바뀌어야 다시 읽으며, 문법 오류면 로그만 남기고 반환합니다.
- **도메인 노드는 요청마다 해석하고 1개만 고릅니다.** [init.lua](https://github.com/apache/apisix/blob/3.15.0/apisix/init.lua) 의 `parse_domain_in_route` 가 [utils/upstream.lua](https://github.com/apache/apisix/blob/3.15.0/apisix/utils/upstream.lua) 로 도메인을 해석하고, 답 가운데 1개만 노드로 씁니다. 그래서 요청마다 노드가 1개라 재시도할 다른 노드가 없습니다.
- **DNS 캐시 TTL 은 서버가 준 값이고, 덮어쓰려면 `apisix.dns_resolver_valid` 를 씁니다.** 근거는 [core/utils.lua](https://github.com/apache/apisix/blob/3.15.0/apisix/core/utils.lua), [config.yaml.example](https://github.com/apache/apisix/blob/3.15.0/conf/config.yaml.example)입니다(`# dns_resolver_valid: 30` 이 있고 기본은 주석). 해석기는 [lua-resty-dns-client](https://github.com/Kong/lua-resty-dns-client) 계열입니다.
- **Docker 내장 DNS(127.0.0.11)가 주는 TTL 은 600초입니다.** 이 랩에서 `dig` 로 확인했습니다. 동작은 [bridge 네트워크 문서](https://docs.docker.com/engine/network/drivers/bridge/)를 참고합니다.
- **`up --scale` · `--no-recreate`.** [docker compose up](https://docs.docker.com/reference/cli/docker/compose/up/) 문서에 따르면 `--no-recreate` 로 옛 컨테이너를 두고 새 컨테이너만 추가됩니다.

## 3. 무엇을 측정하나

| 지표 | 왜 |
|---|---|
| 실패 요청 수 | 무중단의 직접 정의. 200 이 아니거나 오류면 실패 |
| 실패 구간(첫 실패\~마지막 실패 발사 시각) | 순단 시간. 타임아웃으로 끝까지 이어지면 관측 끝까지로 잘림 |
| 이벤트 구간별 실패 | 배포 어느 단계에서 났는지 |
| yaml 반영 시간 | B 의 전환 속도 |
| 끊긴 긴 요청 수 | drain 필요 여부 |

부하는 **요청률 고정(열린 루프)** 입니다. 서버가 느려져도 요청률이 줄지 않아야 순단이 보입니다.

## 4. 구성 · 재현

```text
app/            Go 앱 (/health /version /slow?ms=). STARTUP_DELAY · FAIL_MODE(crash|unhealthy) · SHUTDOWN 환경변수
load/           부하 생성기 (요청률 고정, 요청별 csv)
apisix/         config(default · dnsttl5), apisix.{a,b}.yaml
compose.yaml    apisix, app(기준선·A), app_blue/app_green(B), load
scripts/        reset · run · deploy-baseline · deploy-a · deploy-b · reload_probe · analyze · summarize
results/        원시 csv · 이벤트 · summary.jsonl · reload-*.jsonl
```

```bash
docker build -f Dockerfile.app -t lab-app:local . && docker build -f Dockerfile.load -t lab-load:local .
STARTUP_DELAY=5 scripts/run.sh base-r50-1 a 50 50 10 -- scripts/deploy-baseline.sh   # 이름 방식 rate 총초 사전초 -- 배포명령
scripts/summarize.py                                                                  # 그룹별 중앙값 · 최댓값
python3 scripts/reload_probe.py inplace 12                                           # 측정 1
```

방식 B 의 최종 1개 유지는 `app_blue` / `app_green` 서비스 2개를 번갈아 쓰는 방식입니다. 배포가 끝나면 쓰던 쪽을 `rm` 하므로 컨테이너는 1개입니다. (대안으로 고정 이름이 필요하면 네트워크 별칭을 새 컨테이너에 붙이는 방법이 있으나 이 랩에서는 측정하지 않았습니다.)

## 5. 결과

환경은 macOS arm64, Rancher Desktop(VZ), Docker 29.9.2, Compose v5.7.0, `apache/apisix:3.15.0-debian` 입니다. 앱 기동 지연은 지정한 값(기본 5초)입니다.

### 측정 0 · 2 · 3: 방식별 실패 요청 (앱 기동 5초)

| 방식 | 부하 | 회 | 실패 요청 (회별) | 중앙값 | 최댓값 | 실패 구간 s (회별) |
|---|---|---|---|---|---|---|
| 기준선 `up -d --no-deps` | 50 req/s | 3 | 256, 259, 257 | 257 | 259 | 5.10, 5.16, 5.12 |
| 기준선 | 200 req/s | 3 | 1094, 1027, 1022 | 1027 | 1094 | 5.46, 5.13, 5.11 |
| A: scale 2, 기본 DNS(TTL 600) | 50 req/s | 3 | 1869, 1254, 1 | 1254 | 1869 | 37.4, 37.4, 0 (관측 끝까지 이어져 잘림) |
| A: `dns_resolver_valid: 5` | 50 req/s | 3 | 5, 74, 11 | 11 | 74 | 8.5, 10.1, 7.6 |
| A: `dns_resolver_valid: 5` | 200 req/s | 3 | 764, 298, 119 | 298 | 764 | 19.1, 15.2, 10.0 |
| **B: yaml 노드 교체** | 50 req/s | 1 | **0** | 0 | 0 | 0 |

- 기준선의 실패는 전부 502 이고, 50 req/s 에서 실패 비율은 약 10% 입니다. 앱 기동 5초가 순단의 대부분입니다.
- A 기본은 실패 3,124건 중 2,812건이 30초 타임아웃(`dead IP` 로 연결 대기)입니다. 옛 컨테이너를 지운 뒤에도 APISIX 의 워커별 캐시에 옛 IP 가 남습니다.
- A 튜닝은 실패 구간이 2단계로 나뉩니다. 새 컨테이너가 기동 중(헬스 통과 전)일 때 이미 DNS 에 노출되어 연결 거부가 나고, 옛것을 지운 뒤 캐시 만료(5초)까지 또 납니다.
- 시작 순서를 지켜도 A 는 DNS 캐시 만료 시점에 좌우되어 회차별 편차가 큽니다.

### 측정 1: apisix.yaml 반영

| 동작 | 회 | 결과 |
|---|---|---|
| 제자리 쓰기 (`cat > apisix.yaml`) | 12 | 반영 0.35\~1.74초, 중앙값 약 1.0초. 재시작 없음 (워커 전체 반영 근사: 새 값 40번 연속) |
| 교체 쓰기 (임시 파일 후 `mv`) | 5 | **5/5 반영 안 됨**(12초 한도). 컨테이너가 보는 파일의 mtime 이 옛값이라 APISIX 가 변경을 감지하지 못함 |
| 문법이 틀린 yaml | 3 | 기존 설정 유지(5초간 181\~185건 전부 200, 로그에 파싱 오류), 정상 yaml 로 복구 0.7초 |
| 문법은 맞고 스키마가 틀린 yaml(route 에 uri 없음) | 3 | **route 가 사라짐**: 5초 창에서 119\~159건이 404, 복구 0.7\~1.8초 |

### 측정 4: drain (방식 B, 50 req/s + 10초 요청 5 req/s)

| 전환 뒤 옛것 제거까지 대기 | 회 | 일반 요청 실패 | 10초 요청 끊김 |
|---|---|---|---|
| 0초 | 1 | 0 / 2000 | **44 / 200** (502) |
| 11초 | 1 | 0 / 2000 | 0 / 200 |

### 측정 5: 실패 경로 (새 컨테이너가 헬스 통과 못 함)

| 방식 | 모드 | 회 | 결과 |
|---|---|---|---|
| B | crash (기동 직후 종료) | 1 | 스크립트가 새것을 지우고 rc=1, 실패 요청 **0/1750**, 계속 v1 |
| A (`dns_resolver_valid: 5`) | unhealthy (헬스 503, 기동은 함) | 1 | 롤백은 되나 롤백 전까지 새 컨테이너가 트래픽을 받아 **243/1750 실패(503)** |

## 6. 해석

- **방식 A 는 DNS 에 전환 결정을 맡깁니다.** 새 컨테이너는 헬스와 무관하게 기동 즉시 DNS 에 나타나고, 옛 컨테이너는 지워져도 APISIX 의 캐시(기본 600초)에 남습니다. 앞의 2가지가 순단의 원인이고, 헬스체크는 DNS 와 연결되지 않습니다.
- **방식 B 는 전환 결정을 스크립트가 정합니다.** 헬스 통과 → yaml 교체 → 반영 확인 → drain → 제거 순서를 스크립트가 직접 통제합니다. 가설 3개 모두 B 에서 성립했습니다.
- **비교**

| | 기준선 | A 기본 | A 튜닝 | B |
|---|---|---|---|---|
| 순단(50 req/s) | 5.1초 | 관측 끝까지 | 8\~10초 | 없음(1회) |
| 새 컨테이너 기동 실패 시 | 기존 이미 없음 | 영향 작음(캐시 때문) | 비정상 컨테이너가 트래픽 받음 | 영향 없음 |
| 헬스와 전환의 연결 | 없음 | 없음 | 없음 | 스크립트가 보장 |
| 최종 형상 | 1개 | 1개 | 1개 | 1개 |

- **drain 은 최대 요청 시간만큼 필요합니다.** 10초 요청이면 11초에 0건이었습니다. 앱이 SIGTERM 에 즉시 종료하는 경우입니다. graceful 종료하는 앱에서의 필요 대기는 측정하지 못했습니다.
- **yaml 쓰기 방식이 전환의 전제입니다.** 제자리 쓰기여야 하고, 스키마 오류는 문법 오류와 달리 서비스를 깨뜨리므로 쓰기 전에 검증이 필요합니다.

### 앞단 APISIX 자체는 이 방식으로 무중단이 안 되는 이유

앞단은 호스트 포트 1개를 점유한 컨테이너 1개입니다. 재생성·재시작하는 동안 포트를 받을 프로세스가 없습니다. 위 방식은 **뒤쪽 앱**만 교체합니다.

APISIX 를 무중단으로 바꾸려면 그 앞에 LB 가 있고 APISIX 가 멤버 2개 이상이어야 합니다(한쪽을 제외한 뒤 갱신하고 되돌리는 롤링). 단일 노드 compose 에서는 프로세스 2개가 같은 호스트 포트를 쓸 수 없으므로 호스트 앞에 별도 LB(예: 다른 포트를 받는 프록시)가 필요합니다. **이 랩은 재시작 순단을 수치로 측정하지 못했습니다.** `apisix reload`(nginx 신호) 는 포트를 유지하는 방식이라 설정 변경에는 쓸 수 있으나 이 랩에서는 측정하지 못했습니다.

## 7. 한계

- **회차 수.** 기준선과 A 는 3회, **B 는 1회(50 req/s만)** 입니다. drain 은 대기 0초 · 11초 각 1회, 실패 경로는 B · A 각 1회입니다. 반복이 부족해 중앙값이 의미를 갖는 것은 기준선과 A 뿐입니다. B 의 "0건"은 사례 1건입니다.
- **측정하지 못한 것.** APISIX 자체 재시작 순단, `apisix reload` 중 순단, B 200 req/s, A 기본 설정의 600초 전체 관측(60초 창만 관찰했고 TTL 은 `dig` 와 소스로 확인), graceful 종료 앱의 drain, 기준선 실패 경로, 느린 업로드입니다.
- **시간 수치는 로컬 기준입니다.** macOS arm64 + Rancher Desktop(VZ) 가상 머신이며, 기준 운영 환경(x86_64 Ubuntu 24.04, Docker 29.2.0)과 다릅니다. 특히 파일 공유 계층이 다릅니다. 교체 쓰기 때 컨테이너가 새 내용은 보지만 mtime 은 옛값이었습니다. Linux 단일 파일 바인드 마운트는 옛 inode 를 잡고 있어 내용부터 옛것일 수 있습니다. 어느 쪽이든 교체 쓰기는 반영되지 않는다는 방향은 같다고 보지만 Linux 에서는 측정하지 않았습니다.
- **부하 도구는 자작 생성기입니다.** oha · vegeta · hey 가 로컬에 없어 요청별 시각을 남기는 Go 생성기를 만들었습니다. 이벤트 시각은 컨테이너 안 시계 1개로 찍었습니다. 실패 구간은 요청 발사 시각 기준입니다.
- **앱이 단순합니다.** 실제 앱의 연결 유지 · 커넥션 풀 · 큰 업로드는 없습니다. 기동 지연은 값으로 흉내 냈습니다.
- 단일 노드, 단일 라우트, 단일 업스트림으로 측정했습니다.

## 결론 (초안 · 사람이 확정)

- 이 구성에서 쓸 만한 무중단 전환은 B 로 보입니다. A 는 DNS 캐시와 헬스체크가 분리되어 있어 설정을 바꿔도 순단이 남습니다.
- B 를 쓰려면 apisix.yaml 을 제자리 쓰기로 바꾸고, 쓰기 전에 스키마를 검증하고, drain 을 최대 요청 시간 이상으로 두어야 합니다.
- B 의 반복 측정(특히 200 req/s)과 APISIX 자체 재시작 측정이 끝나야 확정할 수 있습니다.
