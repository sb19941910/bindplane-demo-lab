# Target State and Shared Interface Contract (v0.1, 2026-12-07)

This file is the contract. Agents must not deviate without asking the lead; changes are made here by architecture-auditor on request.

## 1. Planes

```
Management plane (SaaS, not local)         Data plane (local, Colima profile bdl-lab)
-----------------------------------        ------------------------------------------------
Bindplane Cloud (app.bindplane.com)  <---  OpAMP (outbound) ---  collectors (Edge Fleets bdl-fleet-*, Gateway bdl-gateway)
  configs, destinations, rollouts                                       ^
Dynatrace tenant (optional dest + DT side) <--- OTLP -------------------|
                                                 generators, edge fleets --> gateway LB --> gateway-1/2 --> {Elastic, Splunk*, S3(SeaweedFS), Dynatrace*}
                                                 S3 --> rehydration source --> gateway --> destinations
```
`*` optional profile. Rule: the management plane is only reached through `bindplane` CLI/OpAMP; the data plane is only managed by compose. No data-plane container may hold Bindplane API keys (only the OpAMP secret key on collectors).

## 2. Interface contract

### 2.1 Names and networks
| Item | Value |
|---|---|
| Repo root | `~/bindplane-demo-lab` |
| Colima profile | `bdl-lab` (docker context `colima-bdl-lab`); the old `dynatrace-lab` untouched |
| Compose project name | `bdl` (`COMPOSE_PROJECT_NAME=bdl` in `.env`); no `container_name:` entries |
| Network | `bdl-net` (single bridge, created by core module, others `external: true`) |
| Volumes | `bdl_<service>-data` |
| Bindplane resource prefix | `bdl-` (configs `bdl-gateway`, `bdl-fleet-<group>`; destinations `bdl-dest-<type>`), label `lab=bindplane-demo-lab`, `scenario=<name>` |
| Collector labels via `OPAMP_LABELS` | Edge fleet members `fleet=bdl-fleet-<group>,lab=bindplane-demo-lab,scenario=${SCENARIO},group=<group>`; gateway members `gateway=bdl-gateway,lab=...,group=gateway`; other collectors (rehydrator) `configuration=<config>,...`. Updated 2026-12-08 (Edge Fleets and Gateway are real Bindplane resources, assigned by the Fleet/Gateway, not by a config selector) |
| Service DNS names | `elasticsearch`, `kibana`, `splunk`, `s3` (SeaweedFS), `gateway` (nginx L4 load balancer of the Bindplane Gateway `bdl-gateway`), `gateway-1`, `gateway-2` (Gateway collectors), `gen-<source>`, `fleet-<n>` |

### 2.2 Compose modules (infrastructure/compose/)
`core.yml` (network, volumes), `collectors.yml` (gateway + fleet), `generators.yml`, `elastic.yml`, `splunk.yml` (profile `splunk`), `storage.yml` (profile `storage`), `dynatrace.yml` (profile `dt`, e.g. stats/poller). Invoked as `docker compose --env-file .env -f core.yml -f ... --profile ...` through Make only.

### 2.3 Ports (host side; all bound to 127.0.0.1)
| Service | Host port | In-network |
|---|---|---|
| Elasticsearch | 9200 | elasticsearch:9200 |
| Kibana | 5601 | kibana:5601 |
| Splunk Web / HEC / mgmt | 8000 / 8088 / 8089 | splunk:8000/8088/8089 |
| S3 API (SeaweedFS) | 8333 | s3:8333 |
| S3 console/master UI | 9333 | s3:9333 |
| Gateway OTLP gRPC/HTTP (load balancer) | 4317 / 4318 | gateway:4317/4318 -> gateway-1/2 |
| Gateway syslog UDP/TCP | 5514 / 5515 | gateway:5514/5515 |
| Gateway HTTP source | 8081 | gateway:8081 |
Fleet collectors and gateway collectors expose no host ports; the load balancer `gateway` owns the gateway ports.

### 2.4 Environment variables (`.env` is local only; `.env.example` is committed, placeholders only)
```
COMPOSE_PROJECT_NAME=bdl
SCENARIO=base
BINDPLANE_OPAMP_ENDPOINT=   BINDPLANE_SECRET_KEY=   BINDPLANE_PROFILE=default
COLLECTOR_IMAGE=observiq/bindplane-agent  COLLECTOR_VERSION=1.113.1
ELASTIC_VERSION=8.17.4  ELASTIC_PASSWORD=  ES_HEAP=2g
SPLUNK_IMAGE=splunk/splunk:latest  SPLUNK_PASSWORD=  SPLUNK_HEC_TOKEN=  SPLUNK_PLATFORM=linux/amd64
S3_IMAGE=chrislusf/seaweedfs:4.51  S3_ACCESS_KEY=  S3_SECRET_KEY=  S3_BUCKET=bdl-archive  S3_ENDPOINT=http://s3:8333  S3_REGION=us-east-1
DT_ENV_ID=  DT_API_TOKEN=            # optional
CUSTOMER=  KIBANA_ENCRYPTION_KEY=   # added 2026-12-07 (infra/destination)
SEED=42   FLEET_SIZE=10   FLEET_LOG_INTERVAL=2
GEN_PROFILE=normal   # normal|high|app-failure|infra-incident|security-incident|high-volume
EPS_APP=10  EPS_INFRA=10  EPS_SECURITY=20  EPS_NETWORK=10
BDL_DESTINATIONS=elasticsearch   # elasticsearch,s3,splunk,dynatrace wired into bdl-gateway
SPLUNK_PLATFORM=linux/amd64      # explicit emulation opt-in (required by splunk.yml)
```
Infra rules (2026-12-07): `make env` (scripts/gen-env.sh) appends every key missing in `.env` from `.env.example`; `make doctor` warns when BINDPLANE_OPAMP_ENDPOINT/BINDPLANE_SECRET_KEY are empty (Bindplane UI -> Collectors -> Add collector, copy `--endpoint`/`--secret-key` from the install command). Network `bdl-net` is external in all modules and created idempotently by `scripts/ensure-network.sh` (called by `scripts/compose.sh` on up/run/create/start/restart; `make ensure-network`; `make up-core`). Mutating `scripts/compose.sh` calls are serialized by `scripts/lock.sh` (mkdir lock `.build/lock`, stale-pid takeover); scripts calling `docker compose` directly for up/down/run should wrap with `scripts/lock.sh <cmd>`. Bind mounts use `${BDL_ROOT:-<fallback>}` (exported by lib.sh/Makefile) so they resolve via compose.sh and standalone `-f` calls alike.
Rules: names are UPPER_SNAKE; every variable appears in `.env.example`; no secret has a default; `.env`, `.build/`, `.secrets/` git-ignored; generated Bindplane YAML goes to `.build/` (mode 600) and must prefer Bindplane secret/env references over inlined secrets.

### 2.5 Directory conventions
```
infrastructure/{colima,compose,collectors,generators,storage,destinations}/
configurations/{pipelines,fleet,destinations,archiving,rehydration}/
scenarios/<name>/{scenario.env, generators.yml, pipeline.overlay.*, README.md}
scripts/   Makefile   tests/   docs/{architecture,assessment,demos,customization,troubleshooting,validation}/
claude/  .claude/  .github/workflows/ci.yml  README.md  CLAUDE.md  .env.example  .gitignore
```

### 2.6 Make target contract
All targets set `export PATH := $(HOME)/.local/bin:$(PATH)` and fail fast if the docker context is not `colima-bdl-lab`. Makefile and scripts are owned by infrastructure-engineer; other agents add targets by including a fragment `make/<owner>.mk` (their own file, included by the Makefile).

| Target | Owner of logic |
|---|---|
| `colima-up/down`, `up`, `down`, `reset`, `status`, `logs`, `ps`, `doctor` | infrastructure |
| `elastic-*`, `splunk-*`, `dt-*` | destination |
| `s3-*`, `archive-*`, `rehydrate-*` | storage-rehydration |
| `pipeline-apply`, `pipeline-live-*`, `gen-*`, `fault-*` | pipeline |
| `fleet-up N=`, `fleet-rollout`, `fleet-rollback`, `fleet-break/heal` | fleet-management |
| `scenario-use S=<name>`, `scenario-list` | customer-scenario |
| `test-*`, `validate` | validation |
| `docs`, `publish-check` | enablement |

### 2.7 Scenario overlay mechanism
A scenario is a directory `scenarios/<name>/` consumed by `make scenario-use S=<name>`, which writes `SCENARIO=<name>` into `.env` and generates `.build/scenario.env` and `.build/compose.scenario.yml`. Overlay contents: (1) `scenario.env` only overrides EPS, SEED, hostnames, customer name (`CUSTOMER`); (2) `generators.yml` compose override defining `gen-*` services with `SOURCE`/`PROFILE`; (3) `pipeline.overlay.py|yaml` adds/overrides OTTL processors and routes onto the base pipeline built by pipeline-engineer's library (insert points: `post-parse`, `pre-route`, per-destination); (4) `README.md` with story. Base content never contains customer names; `customer` attribute comes from `${CUSTOMER}`. The admiral betting/SIEM content becomes scenario `admiral-siem` (reference), not base.

### 2.8 File ownership (from agent definitions; no cross-editing)
| Agent | Owns |
|---|---|
| architecture-auditor | docs/architecture/, docs/assessment/ |
| infrastructure-engineer | infrastructure/colima, infrastructure/compose, scripts/, Makefile |
| pipeline-engineer | configurations/pipelines/, infrastructure/generators/, docs/demos/pipelines.md |
| destination-engineer | infrastructure/destinations/, configurations/destinations/, docs/demos/multi-destination.md |
| storage-rehydration-engineer | infrastructure/storage/, configurations/archiving/, configurations/rehydration/, docs/demos/rehydration.md |
| fleet-management-engineer | configurations/fleet/, infrastructure/collectors/, docs/demos/fleet-management.md |
| customer-scenario-engineer | scenarios/, docs/demos/customer-scenarios.md |
| validation-engineer | tests/, docs/validation/ |
| enablement-engineer | README.md, CLAUDE.md, claude/, docs/customization/, docs/troubleshooting/, .github/workflows/ci.yml, .claude/commands/ |
Unowned (propose in writing to lead): `.env.example`, `.gitignore`. Recommendation: infrastructure owns both; others send requested variables via the lead or append to `docs/architecture/env-requests.md` (auditor merges into 2.4).

## 3. Build order
1. **infrastructure** (Colima `bdl-lab`, core network, Makefile skeleton, `.env.example`, `.gitignore`, git init).
2. **Spike (blocker retirement), in parallel with 1 once VM exists:** storage-rehydration proves S3 destination `endpoint` against SeaweedFS and rehydration via `AWS_ENDPOINT_URL_S3`; destination proves Splunk amd64 under Rosetta. Result decides scope before heavy build.
3. **pipeline** (generators, base pipeline library, gateway collector) + **destination** (Elastic first, then Splunk/DT) in parallel.
4. **storage-rehydration** (archive destination, rehydration flow) and **fleet-management** (N collectors, labels, rollout/rollback).
5. **customer-scenario** overlays (port admiral as `admiral-siem` reference first).
6. **validation** runs after each stage, independent; **enablement** last (README, prompts, GitHub Actions CI).

## 4. Resource budget (48 GB host, Colima VM 32 GiB, 10 CPU; macOS + apps keep about 14 GB)
| Component | Limit | Notes |
|---|---|---|
| Elasticsearch | 3 GB (heap 2g) | as admiral |
| Kibana | 1 GB | |
| Splunk (amd64 emulated, optional) | 4 GB | profile `splunk`, never with full fleet |
| SeaweedFS (all-in-one) | 0.5 GB | |
| Gateway: 2 collectors x 512 MB + nginx LB 64 MB | 1.1 GB | measured about 115 MiB per collector |
| Fleet collectors x10 | 10 x 0.25 = 2.5 GB | |
| Generators x10 | 10 x 64 MB = 0.7 GB | |
| Stats/poller/setup | 0.2 GB | |
| Dynatrace OTel collector (optional) | 0.5 GB | |
| Subtotal worst case | about 13.4 GB | |
| VM overhead, page cache, headroom (docker daemon, build) | about 6 GB | |
| **Recommended VM** | **24 GiB** (32 GiB if Splunk + fleet 20), 8-10 CPU, 150 GB disk | leaves host >= 16 GB |
Image pulls: collector 816 MB, Elastic ~1.5 GB each, Splunk ~2 GB+: pre-pull; reclaimable 9.6 GB in current VM can be pruned only with user approval.

## 5. Decisions and open risks
- S3 store: SeaweedFS (Apache-2.0, arm64, already local). MinIO excluded (community edition unmaintained).
- Rehydration source lacks an endpoint field (UNSUPPORTED natively): spike first, documented fallback to real S3.
- Splunk: amd64-only; mark as unsupported-by-vendor emulation, optional.
- All Bindplane resources live in a shared project: prefix and label discipline is mandatory.
- Decided by user (2026-12-07): publish to private GitHub repo `sb19941910/bindplane-demo-lab` (remote `origin`, branch `main`, CI = GitHub Actions); new Colima profile `bdl-lab` approved (24 GiB, dynatrace-lab untouched); Bindplane CLI profile `default` reused (prefix `bdl-` mandatory); project has Enterprise (progressive rollouts usable, verify in CLI). `.env.example` and `.gitignore` are owned by infrastructure-engineer.

## 6. Gateway and Edge Fleets (2026-12-08, fleet-management-engineer)
- Bindplane resources: 5 `Fleet` (`bdl-fleet-<group>`, selector `fleet=<name>`, configuration of the same name), 1 `Gateway` (`bdl-gateway`, configuration `bdl-gateway`, loadBalancerHostname `gateway`). Precedence Gateway > Fleet > `configuration` label. Configs no longer carry a selector.
- Topology: generators / edge fleets -> `gateway` (nginx L4) -> gateway-1, gateway-2 -> destinations. Edge fleets use destination `bdl-dest-fleet-otlp` of type `bindplane_gateway`; the gateway config receives with source type `bindplane_gateway` (id `bdl-src-otlp`).
- Make: `gateway-status`, `gateway-stop/-start`, `fleet-move`, `fleet-unfleet`, `fleet-migrate`, `fleet-unapply` added; existing names kept. Gateway YAML is applied by `make pipeline-apply`, Fleet YAML by `make fleet-apply`.
- Not settable in YAML: the Edge/Gateway role of a Configuration (see docs/demos/fleet-management.md section 6).
