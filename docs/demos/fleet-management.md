# Demo: Fleet Management (5 Edge Fleets, 10 collectors, 1 Gateway)

Status legend: TESTED = observed on this machine (command + output), DOCS = from official docs, NOT-TESTED = authored but needs a live Bindplane connection, UNSUPPORTED = not in CLI/docs.
Rework 2026-12-08: the lab now uses the real Bindplane models. **Edge Fleets** (`kind: Fleet`, collectors join with label `fleet=<name>`, `bindplane get fleets`) and a **Gateway** (`kind: Gateway`, members carry `gateway=<name>`, `bindplane get gateways`). Before, groups were modelled with `configuration=` labels, so the Fleets page was empty, and the gateway was one plain collector. Live results are in section 6.

How a collector gets its config (docs, TESTED here): Gateway > Edge Fleet > its own `configuration` label. A collector is in at most one fleet. Leaving a fleet (`fleet-` label) falls back to its `configuration` label, or an empty config.

## 0. What the user must supply (once)
1. Bindplane UI -> Collectors -> Add collector -> (Linux or Docker). Copy the OpAMP endpoint (`wss://.../v1/opamp`) and the secret key into `.env` as `BINDPLANE_OPAMP_ENDPOINT=` and `BINDPLANE_SECRET_KEY=` (edit the file yourself; do not paste into chat). The CLI profile `default` already works.
2. Core stack must exist (network `bdl-net`): `make up`. The gateway (`bdl-gateway`, pipeline-engineer) is the OTLP target of all fleet configs; fleet collectors also run without it.

## 1. Feature matrix (verified against `bindplane --help` v1.105.0 and docs.bindplane.com)
| Feature | Edition | How in this lab | Status |
|---|---|---|---|
| Labels on collectors | all | `OPAMP_LABELS` env (contract 2.1); `bindplane label agent <id> k=v`; `bindplane get collectors -l k=v --show-all-labels` | CLI TESTED (help); end-to-end NOT-TESTED |
| Config assigned by Fleet | all | Fleet `spec.configuration`; individual label route `configuration=` still exists as fallback | TESTED |
| Standard rollout | all | `bindplane rollout start <cfg> [--initial --multiplier --max --max-errors]`, `rollout status/pause/resume/update` | CLI TESTED (help); runtime NOT-TESTED. DOCS: starts with 3 collectors, batches every 5 s, x5 up to 100, pauses on errors |
| Progressive rollout (stages by label) | Enterprise | UI only: config details -> Rollout options -> stages with labels (e.g. `group=...`), continue after each stage. No stage flags on the CLI. `spec.rollout` exists in the config schema | DOCS; NOT-TESTED (user confirms Enterprise) |
| Version history | all | UI: config -> History. CLI: `bindplane get rollouts <cfg> --history` lists versions (verified on `vodafone-demo-gateway`: v1..v7). `get configurations X --history` is UNSUPPORTED ("history is not supported for this resource kind") | CLI TESTED (read-only) |
| Rollback | all (RBAC for who may do it: Enterprise) | UI: History -> "Roll forward to this version" (creates new version with old spec; blocked if a referenced resource was deleted). CLI: there is no rollback command; `make fleet-rollback` re-applies the committed known-good YAML (new version) and starts a rollout | UI DOCS; CLI path NOT-TESTED |
| Collector status/version view | all | UI Collectors table (status, version, config, labels); `bindplane get collectors` (columns VERSION, STATUS, CONFIGURATION, LABELS) | CLI TESTED (existing collectors listed) |
| Agent versions / upgrade | all | `bindplane get agent-versions` TESTED (lists versions). `bindplane update collector <id> --version` exists, but containers are upgraded by changing `COLLECTOR_VERSION` (image tag) and `make fleet-up`; in-place self-upgrade is not meaningful in a container | list TESTED; upgrade NOT-TESTED |
| Rename collector | all | name comes from `OPAMP_AGENT_NAME` + `hostname` (`bdl-fleet-<group>-<n>`); no CLI rename command | UNSUPPORTED via CLI; env-based NOT-TESTED |
| Delete collector | all | `bindplane delete collector <id>` / `delete collectors --selector --query status:disconnected` (`make fleet-prune CONFIRM=yes`, selectors `fleet=bdl-fleet-<group>` and legacy `configuration=bdl-fleet-<group>`) | CLI TESTED (help); NOT run |
| Edge Fleets | per server | `kind: Fleet`, label `fleet=<name>`, `make fleet-apply` | TESTED |
| Gateway | per server | `kind: Gateway`, label `gateway=<name>`, nginx load balancer, `make pipeline-apply` | TESTED |

## 2. Design
Topology: generators and the five Edge Fleets -> load balancer `gateway` (nginx, L4) -> gateway-1, gateway-2 (Bindplane Gateway `bdl-gateway`) -> Elasticsearch, Splunk, Dynatrace, S3.

| Edge Fleet | Collectors (N=10) | Config | Processing |
|---|---|---|---|
| `bdl-fleet-production` | production-1/2 (fleet-1, 6) | `bdl-fleet-production` | drop DEBUG, redact email/card/phone/IPv4, tag |
| `bdl-fleet-development` | development-1/2 (fleet-2, 7) | `bdl-fleet-development` | passthrough incl. DEBUG, no redaction |
| `bdl-fleet-security` | security-1/2 (fleet-3, 8) | `bdl-fleet-security` | full fidelity |
| `bdl-fleet-infrastructure` | infrastructure-1/2 (fleet-4, 9) | `bdl-fleet-infrastructure` | 50 % sampling of DEBUG/INFO, WARN+ kept |
| `bdl-fleet-remote` | remote-1/2 (fleet-5, 10) | `bdl-fleet-remote` | only WARN and above, redact PII |

- Fleet resources: `configurations/fleet/fleets/bdl-fleet-<group>.fleet.yaml` (spec.configuration = the config of the same name, selector `fleet=<name>`). The configs have no label selector any more: the Fleet assigns them. Apply order matters: configs rolled out first, then Fleets (`make fleet-apply`).
- Collectors: `OPAMP_LABELS=fleet=bdl-fleet-<group>,lab=...,scenario=...,group=<group>` (gen-fleet.py). N=5 starts fleet-1..5 (one per fleet), N=10 adds the second of each. 256 MB limit each, measured 52 to 76 MiB.
- Inputs: syslog UDP 5514 (fed by `fleet-loggen`) and host metrics. Output: destination `bdl-dest-fleet-otlp`, type **bindplane_gateway** (hostname `gateway`, gRPC 4317), the destination type Bindplane provides for Edge -> Gateway. The gateway config receives it with a `bindplane_gateway` source (`bdl-src-otlp`). Edge collectors hold no destination credentials.
- Gateway: Gateway resource `configurations/fleet/gateway/bdl-gateway.gateway.yaml` (spec.configuration `bdl-gateway`, loadBalancerHostname `gateway`). Members gateway-1/gateway-2 (compose, label `gateway=bdl-gateway`, 512 MB each, measured about 115 MiB). Load balancer: nginx stream (`infrastructure/collectors/gateway-lb/nginx.conf`) with OTLP 4317/4318, syslog UDP 5514 / TCP 5515 and HTTP 8081 on loopback ports, `resolve` so a stopped member drops out and rejoins. Applied by `make pipeline-apply` together with the config.
- Files: `variants/bdl-fleet-production.v2.yaml` (adds /healthz drop), `variants/bdl-fleet-development.broken.yaml` (invalid OTTL).

## 3. Commands
```
make pipeline-apply              # config bdl-gateway + Gateway resource bdl-gateway + rollout (needs make up for the gateway collectors)
make fleet-apply                 # destination, 5 configs (+rollout), then the 5 Edge Fleet resources
make fleet-up N=5                # start 5 (one per fleet) + loggen
make fleet-status                # Edge Fleets, members per fleet, collectors (FLEET column), rollouts
make gateway-status              # Gateway resource, members, load balancer log
make fleet-rollout GROUP=production VARIANT=v2 ROLLOUT_FLAGS="--initial 1 --multiplier 2 --max-errors 1"
make fleet-move TARGET=fleet-2 GROUP=security   # move ONE collector to another fleet (label change, no restart)
make fleet-unfleet TARGET=fleet-2               # leave the fleet (falls back to own configuration label / empty)
make fleet-history GROUP=production ; make fleet-rollback GROUP=production
make fleet-failure TARGET=remote         # or TARGET=fleet-3,fleet-8
make fleet-recover TARGET=remote
make gateway-stop TARGET=gateway-1 ; make gateway-start TARGET=gateway-1
make fleet-scale COLLECTORS=10
make fleet-break ; make fleet-heal       # bad config to development, then recover
make fleet-migrate                       # one-off: relabel old collectors (drop configuration=, set fleet=)
make fleet-down                          # remove containers (identity volumes kept; Fleet/Gateway resources stay)
make fleet-prune CONFIRM=yes             # delete disconnected bdl-fleet collectors
make fleet-unapply CONFIRM=yes           # delete the 5 EMPTY Fleet resources
make demo-fleet                          # guided walkthrough (DEMO_AUTO=1 = timed)
```
All use `DOCKER_CONTEXT=colima-bdl-lab` and `scripts/compose.sh` with explicit service names; none runs a global `down`. `fleet-move` and `fleet-unfleet` refuse names that are not `bdl-fleet-*`.

## 4. Run of show (Edge Fleets and Gateways screens)
| # | Demo | Commands | Screen / what to say |
|---|---|---|---|
| 1 | Visibility | `make fleet-apply; make fleet-up N=5` | **Edge Fleets**: five fleets, each with one connected member and its config. Collectors page: FLEET column, version, status. One pane for every collector. |
| 2 | Gateway | `make gateway-status` | **Gateways > bdl-gateway**: two connected collectors, the config they run, hostname `gateway` (load balancer). Edge fleets send here; only the gateway holds destination credentials. |
| 3 | Central config | (open UI) | Edge Fleets > `bdl-fleet-production`: assigned configuration. Change once, every member follows after the rollout. Fleet beats individual config. |
| 4 | Rollout | `make fleet-rollout GROUP=production VARIANT=v2 ROLLOUT_FLAGS="--initial 1 --multiplier 2"` | Configuration `bdl-fleet-production` > Rollout: staged batches, Stable. Enterprise: progressive stages by label (UI). |
| 5 | Segmentation and move | `make fleet-move TARGET=fleet-2 GROUP=security` | Fleet pages: the development collector appears under security and runs its config within seconds, no restart. Move it back with `GROUP=development`. Compare data in Kibana by `fleet.group`. |
| 6 | Failure | `make fleet-failure TARGET=remote` | Remote fleet members Disconnected, other fleets unaffected. |
| 7 | Gateway resilience | `make gateway-stop TARGET=gateway-1` | Gateways page: one member Disconnected, the other keeps serving; Elasticsearch counts keep rising. `make gateway-start TARGET=gateway-1` restores it. |
| 8 | Recovery | `make fleet-recover TARGET=remote` | Same collector names return, no duplicates (identity volume). |
| 9 | Expansion 5 to 10 | `make fleet-scale COLLECTORS=10` | Five new collectors join their fleet by label alone, no per-host setup, and run the right config. |
| 10 | Config recovery | `make fleet-break` then `make fleet-heal` (or UI History > Roll forward) | `bdl-fleet-development` > Rollout: errors, rollout in Error. History shows versions; heal creates a new good version. |

## 5. Offline validation done (2026-12-07)
- `scripts/compose.sh config` with `PROFILES=fleet`: valid; 20 `fleet-*` services plus `fleet-loggen`; without profile 0 fleet services (plain `make up` safe). TESTED
- YAML parse of all 8 Bindplane files (`yq`) OK; every parameter name, `filter_severity` value and redaction rule checked against server type definitions (`bindplane get source-types/processor-types/destination-types`, read-only). TESTED
- `bindplane apply` has no `--dry-run`; the files were NOT applied. Server-side validation therefore happens at the first `make fleet-apply`. NOT-TESTED
- Guards: `make fleet-up` refuses with empty OpAMP vars, `N=99`, unknown groups. TESTED
- Loggen shell loop executed locally against a UDP listener: emits RFC3164 lines. TESTED. In-container run NOT-TESTED.
- Pass 2 (2026-12-08) TESTED live: registration, label-based assignment, naming, identity persistence (stop/start), standard rollout, scale to 10, break/heal (rollout Error, old config kept), CLI rollback, prune. Progressive rollout stays NOT-TESTED (UI only). Earlier text kept for history: runtime items were NOT-TESTED until the OpAMP key existed: registration, label-based assignment, `OPAMP_AGENT_NAME` naming, identity persistence across stop/start, rollout/rollback behaviour, whether the syslog severity maps so `filter_severity` works with `parse_to=attributes`, whether the deliberately invalid OTTL is accepted by `apply` (if rejected, `fleet-break` fails at apply; then use `--accept-invalid` or break it in the UI).

## 6. Live evidence (2026-12-08, real Bindplane, only bdl- resources, TESTED)
- Fleet model: `bindplane get fleets` lists the 5 `bdl-fleet-*` fleets; `bindplane get collectors -l fleet=bdl-fleet-security` lists members; collectors table FLEET column filled, CONFIGURATION `bdl-fleet-<group>:<n>` assigned by the fleet.
- Gateway: `bindplane get gateways` lists `bdl-gateway` (mode manual, configuration bdl-gateway); `get collectors -l gateway=bdl-gateway` shows bdl-gateway-1/2 Connected on `bdl-gateway:14`. nginx log shows connections split across both members. `gateway-stop gateway-1`: member Disconnected, Elasticsearch count in 30 s stayed up (407 before, 477 during), `gateway-start` restored Connected.
- Data: Edge fleet -> bindplane_gateway -> LB -> gateway -> Elasticsearch (docs with `fleet.group`, production redacted `card=****`), Dynatrace (DQL: fleet.group development 12, infrastructure 7, production 9, remote 5, security 12 in 10 min), S3 (newest archive object valid OTLP JSON). Splunk NOT-TESTED in this run.
- Rollout per fleet: production v2 reached Stable (1 then 2 collectors). Move: development-1 to security (config became `bdl-fleet-security:2`), survived stop/start, moved back. Failure/recover of remote + the moved collector: 5 collectors, no duplicates. Scale 5 to 10: five new identities joined their fleets with no manual step. Break: rollout Error with 2 errors, heal: Stable. Rollback: v6 rolled out Stable. Prune and fleet-down: done, `make down` kept volumes.
- Finding: `OPAMP_LABELS` only bootstraps a new identity. Old identity volumes kept `configuration=<cfg>` and no `fleet=` label; fixed with `make fleet-migrate` (relabel via CLI) or by recreating the volume.
- Finding: the Collector Role (Edge/Gateway) of a configuration cannot be set in YAML: `spec.role`, `collectorRole`, `collector_role` are rejected (`spec has invalid keys`); a label `role` is accepted but is only a label. The server accepted `bdl-gateway` as the Gateway configuration anyway and both members run it. Role badge in the UI not checked.
- Memory (stack with ES, Kibana, S3, 4 generators, gateway LB + 2 collectors, 10 fleet collectors, loggen): about 3.7 GB container total, VM used 5.2 GB of 24 GiB.

## 6. Safety
Containers only `fleet-*`/`gateway*`; Bindplane resources only `bdl-fleet-*` / `bdl-dest-fleet-otlp` / Gateway `bdl-gateway`; `fleet.sh` rejects other names. Other SEs' fleets and gateways are never read or touched. The project is shared: never run `bindplane delete` without the `bdl-fleet-` selector.
