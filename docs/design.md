# 실험 구성 설계

이 문서는 실험의 구성 요소, 배포 방식별 전환 순서, 요청이 실패하는 지점을 설명합니다. 변수와 판정 기준은 [method.md](method.md), 측정값은 [results.md](results.md) 에 있습니다.

## 전제

| 확정한 것 | 다루지 않는 것 |
|---|---|
| 노드 1개, APISIX 컨테이너 1개, 라우트 1개, 업스트림 1개 | 여러 노드에 걸친 배포 |
| 배포가 끝나면 앱 컨테이너는 1개 | 배포와 무관하게 앱 컨테이너를 2개 이상 유지하는 구성 |
| APISIX 는 standalone 모드로 `apisix.yaml` 에서 라우트를 읽음 | etcd · Admin API 를 쓰는 구성 |

## 컨테이너 다이어그램

실행되는 단위와 그 사이의 통신입니다. 앱 컨테이너는 배포 중에만 2개입니다.

```mermaid
flowchart LR
  U(["실험 실행자"])
  subgraph HOST["Docker Compose 단일 노드"]
    direction LR
    S["배포 스크립트<br/>Bash"]
    L["부하 생성기<br/>Go<br/>요청별 시각과 결과 기록"]
    G["APISIX<br/>standalone"]
    Y[("apisix.yaml<br/>라우트 · 업스트림")]
    V1["기존 앱 컨테이너<br/>v1"]
    V2["새 앱 컨테이너<br/>v2"]
  end
  R[("reports/<br/>요청 · 이벤트 기록")]
  U -->|"측정 실행 (measure.sh)"| S
  L -->|"HTTP 요청"| G
  G -->|"1초마다 변경 확인"| Y
  G -->|"HTTP"| V1
  G -->|"HTTP"| V2
  S -->|"기동 · 제거 (docker compose)"| V2
  S -->|"업스트림 교체<br/>(블루-그린 전환만)"| Y
  L -->|"csv"| R
```

| 구성 요소 | 파일 | 역할 |
|---|---|---|
| 앱 | `app/main.go` | `/health` · `/version` · `/slow?ms=` 제공. 기동 지연, 기동 실패, 종료 방식을 환경 변수로 지정 |
| 부하 생성기 | `load/main.go` | 요청률을 고정해 요청을 보내고 요청마다 발송 시각 · 지연 · 상태 코드 · 응답을 기록 |
| APISIX 설정 | `apisix/` | `routes.dns.yaml`(업스트림을 서비스 이름으로 고정), `routes.blue-green.yaml`(업스트림을 블루 · 그린 중 하나로 지정), `config.default.yaml`, `config.dns-cache-5s.yaml`(DNS 캐시 5초) |
| 배포 스크립트 | `scripts/deploy-*.sh` | 방식별 배포를 실행하고 단계마다 이벤트 시각을 기록 |
| 측정 스크립트 | `scripts/measure.sh` · `scripts/run.sh` · `scripts/config_reload_probe.py` | 전체 측정, 한 회차(초기화 · 부하 · 배포 · 집계), 설정 반영 측정 |

## 측정 전에 확인한 동작

배포 방식을 정하기 전에 APISIX 3.21.0 의 코드와 공식 문서에서 아래 동작을 확인했습니다.

| 동작 | 배포 방식에 미치는 영향 | 근거 |
|---|---|---|
| standalone 모드는 `apisix.yaml` 의 수정 시각(mtime)을 1초마다 확인하고, 바뀌었을 때만 다시 읽음. 파일 끝에 `#END` 가 있어야 하고 문법 오류면 로그만 남김 | 재시작 없이 업스트림 교체 가능 | [배포 모드 문서](https://apisix.apache.org/docs/apisix/deployment-modes/), [config_yaml.lua](https://github.com/apache/apisix/blob/3.21.0/apisix/core/config_yaml.lua) |
| 업스트림 노드가 도메인이면 조회한 IP 가운데 1개만 노드로 사용 | 연결에 실패해도 재시도할 다른 노드가 없음 | [init.lua](https://github.com/apache/apisix/blob/3.21.0/apisix/init.lua), [utils/upstream.lua](https://github.com/apache/apisix/blob/3.21.0/apisix/utils/upstream.lua), [core/dns/client.lua](https://github.com/apache/apisix/blob/3.21.0/apisix/core/dns/client.lua) |
| DNS 캐시 시간은 DNS 서버가 준 TTL 이고 `apisix.dns_resolver_valid` 로 덮어씀 | 캐시가 남아 있는 동안 제거한 컨테이너의 IP 를 사용 | [core/utils.lua](https://github.com/apache/apisix/blob/3.21.0/apisix/core/utils.lua), [config.yaml.example](https://github.com/apache/apisix/blob/3.21.0/conf/config.yaml.example), [lua-resty-dns-client](https://github.com/Kong/lua-resty-dns-client)(APISIX 가 쓰는 `api7-lua-resty-dns-client` 의 원본) |
| Docker 내장 DNS(127.0.0.11)가 준 TTL 은 600초 (`reports/environment.txt`) | DNS 캐시 기본값이 600초 | [bridge 네트워크 문서](https://docs.docker.com/engine/network/drivers/bridge/) |
| `up --scale app=2 --no-recreate` 는 기존 컨테이너를 유지하고 새 컨테이너만 추가 | 배포 중에만 2개로 확장 가능 | [docker compose up](https://docs.docker.com/reference/cli/docker/compose/up/) |

## 컨테이너 재생성

`docker compose up -d --no-deps app` 으로 서비스 하나만 다시 만듭니다. [Docker 공식 문서](https://docs.docker.com/compose/how-tos/production/)가 단일 서버에서 앱을 다시 배포할 때 안내하는 명령입니다.

기존 컨테이너가 제거된 뒤 새 앱이 포트를 열 때까지 요청을 받을 컨테이너가 없습니다. 그 사이에 APISIX 가 서비스 이름을 조회하면 IP 를 얻지 못합니다. APISIX 이미지에 포함된 DNS 클라이언트(`resty/dns/client.lua`)는 「이름 없음」 응답을 기본 30초 동안 캐시합니다. 이 기본값은 측정 결과를 해석하면서 소스에서 확인했습니다. 실제로 이 응답을 받았는지는 로그로 확인하지 않아, 배포 뒤에 발생한 503 응답의 원인으로 추정합니다.

## DNS 기반 전환

APISIX 업스트림은 서비스 이름 `app:8000` 으로 고정합니다. 어느 컨테이너로 요청을 보낼지는 DNS 조회 결과가 정합니다.

```mermaid
sequenceDiagram
  participant S as 배포 스크립트
  participant D as Docker 내장 DNS
  participant G as APISIX
  participant O as 기존 컨테이너
  participant N as 새 컨테이너
  S->>N: 추가 기동 (scale 2)
  Note over D,N: 기동과 동시에 새 IP 가 DNS 에 등록됨
  G->>D: 캐시가 만료되면 app 조회
  D-->>G: 기존 IP 또는 새 IP
  G-xN: 새 IP 를 받으면 앱 기동 전에도 요청 전달 (실패)
  S->>N: 헬스 체크 통과 확인
  Note over S: 7초 대기
  S->>O: 제거
  G-xO: 캐시에 남은 기존 IP 로 요청 전달 (실패)
```

헬스 체크 결과는 DNS 등록에 반영되지 않습니다. 그래서 새 컨테이너가 준비되기 전과 기존 컨테이너를 제거한 뒤, 두 구간에서 요청이 실패할 수 있습니다.

## 블루-그린 전환

서비스 `app_blue` 와 `app_green` 을 번갈아 사용합니다. APISIX 업스트림은 둘 중 하나만 지정하고, 배포 스크립트가 헬스 체크를 확인한 뒤 지정 대상을 바꿉니다.

```mermaid
sequenceDiagram
  participant S as 배포 스크립트
  participant Y as apisix.yaml
  participant G as APISIX
  participant B as app_blue (기존)
  participant N as app_green (새)
  S->>N: 기동
  S->>N: 헬스 체크 통과 확인
  S->>Y: 업스트림을 app_green 으로 덮어쓰기
  G->>Y: 1초마다 수정 시각 확인
  S->>G: 새 버전이 5번 연속 응답하는지 확인
  Note over S,B: 처리 중인 요청이 끝나도록 7초 대기
  S->>B: 제거
```

새 컨테이너가 헬스 체크를 통과하지 못하면 스크립트는 `apisix.yaml` 을 바꾸지 않고 새 컨테이너를 제거합니다. 업스트림 교체가 확인되지 않으면 `apisix.yaml` 의 업스트림을 기존 컨테이너로 다시 바꾸고 새 컨테이너를 제거합니다.

## APISIX 컨테이너

APISIX 는 호스트 포트를 점유한 컨테이너 1개입니다. 이 컨테이너를 재시작하거나 재생성하는 동안에는 포트에서 요청을 받을 프로세스가 없습니다. 위의 배포 방식은 모두 APISIX 뒤의 앱만 교체합니다.
