# Pipelines: generators, base gateway, measured reduction

Status tags: TESTED = run here with the evidence noted; NOT-TESTED = written but not exercised; UNSUPPORTED.

## Components
| Piece | Path | Status |
|---|---|---|
| Generator engine (app, infra, security, network) | `infrastructure/generators/gen.py`, image `bdl-gen:1` (python:3.12-alpine, arm64, 79 MB) | TESTED |
| Compose modules | `infrastructure/compose/generators.yml` (gen-*), `infrastructure/compose/collectors.yml` (service `gateway`) | generators TESTED, gateway NOT-TESTED (needs OpAMP values) |
| Pipeline library | `configurations/pipelines/bdlpipe/core.py` (stdlib only) | build + validate TESTED |
| Build/apply CLI | `configurations/pipelines/pipeline.py` | build, apply, status, live TESTED against Bindplane (configs bdl-gateway v1-v3, no collector attached) |
| Make targets | `make/pipeline.mk` | TESTED |
| Measurement | `infrastructure/generators/measure.py` (`make pipeline-measure`) | TESTED against a stand-in collector, see below |

## Generators
One image, `SOURCE` selects the source. All content is synthetic (documentation IP ranges, example.com, fake card numbers); the customer name is added by the pipeline.
| Source | Output to gateway | Content |
|---|---|---|
| `gen-app` | OTLP/HTTP 4318: logs, traces, metrics | shop services, request chains, DEBUG noise, health probes, emails and card numbers (PII for redaction) |
| `gen-infra` | OTLP/HTTP 4318: logs, metrics | 6 nodes x containers, kubelet/kernel/OOM logs, cpu/mem/disk utilization |
| `gen-security` | syslog UDP 5514 (CEF firewall), TCP 5515 (RFC5424 sshd/sudo/auditd/cron) | allow/deny/IPS, logins, brute force |
| `gen-network` | syslog TCP 5515 (netdev), HTTP 8081 (SNMP-poll JSON) | link flaps, BGP, STP/LLDP, interface octets/errors, device CPU |

Settings (env, via `.env`): `EPS_APP|INFRA|SECURITY|NETWORK`, `SEED` (deterministic), `GEN_PROFILE`. Profiles: `normal`, `high` (3x), `app-failure`, `infra-incident`, `security-incident`, `high-volume` (10x + DEBUG flood).
Live control without restart: `make gen-profile P=<profile>` or `make fault-*` write `.build/control/faults.json` (re-read every second). Control file also accepts `{"faults":["bruteforce"],"multiplier":2}`.
Each generator exposes counters on port 9100 (`make gen-stats`): events and payload bytes per signal, used as measured input.

```
make gen-up                    # build image + start gen-app/infra/security/network
make fault-security-incident   # brute force + port scan + audit clear
make fault-off
make gen-down
```
Evidence (TESTED): security generator delivered 240 logs per 10 s in `normal` and 478 per 10 s after `make fault-security-incident`; `make fault-off` restored profile `normal` on all four generators.

## Base pipeline `bdl-gateway`
Sources: `bdl-src-otlp` (4317/4318), `bdl-src-syslog-udp` (5514, rfc3164, CEF), `bdl-src-syslog-tcp` (5515, rfc5424), `bdl-src-http` (8081).
Per source: parse -> `[post-parse]` -> enrich (customer, scenario, pipeline) -> redact (email, card number) -> `[pre-route]` -> routes.
Noise is tagged in the parsers (`bdl.noise=true`: DEBUG, health probes, accepted firewall flows, LLDP/STP, cron, healthy SNMP polls).
Destinations (referenced by name, created by destination/storage tooling): `bdl-dest-elasticsearch`, `-s3`, `-splunk`, `-dynatrace`; choose with `DESTS=` / `BDL_DESTINATIONS`.
Per destination: Elasticsearch gets `filter-by-condition` (drop `bdl.noise`) and `sampling` (drop ratio 0.50 on routine INFO, never firewall/auth); Dynatrace gets `cumulative_to_delta`; S3 gets the full stream (archive).
Conditional routing: Splunk only from syslog and HTTP sources (security/network), Dynatrace only from OTLP (app/infra); metrics and traces go only to destinations that carry them (Elasticsearch `elasticsearch` type is logs only).
Insert points for scenario overlays: `post-parse`, `pre-route`, `dest:<type>`, `route:<source-id>`. Overlay is a `.py` (`def overlay(h) -> dict`, see `configurations/pipelines/overlays/example.py`) or `.json`; use `make pipeline-apply OVERLAY=path`.

### Apply flow
```
make pipeline-check                       # offline build + safety validation
make pipeline-apply DESTS=elasticsearch   # bindplane apply -f .build/pipelines/bdl-gateway.yaml ; bindplane rollout start bdl-gateway
make pipeline-live-reduce-off             # LIVE: full stream to Elasticsearch (baseline), applies + rolls out
make pipeline-live-reduce-on | pipeline-live-drop-debug | pipeline-live-sample R=0.8 | pipeline-live-undo
```
Safety: only `Configuration/bdl-gateway` is applied; every name must start with `bdl-` and carry label `lab=bindplane-demo-lab`; destinations must exist or the flow stops; no delete command is ever issued; output file is mode 600 under `.build/`. The CLI profile is `BINDPLANE_PROFILE` (default `default`). The library holds no secrets (destinations carry their own credentials).

## Measuring volume reduction
`make pipeline-measure SECS=120` runs `measure.py` in a throwaway container on `bdl-net`.
- Input: generator counters (events, payload bytes, per signal), measured at the sender.
- Output: Elasticsearch `_count` and primary store size for `logs-bdl-*`; gateway self-metrics (`otelcol_receiver_accepted_*`, `otelcol_exporter_sent_*`) when `http://gateway:8888/metrics` answers.
- Reduction % is logs only. Raw output bytes are an ESTIMATE (docs x average input bytes per log); the store-size delta is measured but compressed and includes index overhead. Use windows of 60 s or more; ES and sender counters are not sampled at the same instant.
- Compare baseline vs reduced: `make pipeline-live-reduce-off`, measure, `make pipeline-live-reduce-on`, measure.

Evidence (TESTED, stand-in collector, see limits): 60 s window, profile `normal`, 4 generators: input 2464 logs / 590150 bytes; output in Elasticsearch 1208 docs; measured reduction 51.0 percent of events (estimated 51.0 percent of raw bytes, same figure because the estimate is proportional). Gateway view in the same window: accepted 739 (otlp) + 1142 (syslog/tcp) + 716 (syslog/udp), sent 1208. That run had no sampling processor and no HTTP source, so it reflects the noise filter only.

## Known limits
- The Bindplane-managed gateway was not run: `BINDPLANE_OPAMP_ENDPOINT` and `BINDPLANE_SECRET_KEY` are empty in `.env`. The test used the same agent image (`observiq/bindplane-agent:1.113.1`) in standalone mode with the identical OTTL transform statements extracted from the built Bindplane config, syslog and OTLP receivers, a `filter` on `bdl.noise`, and the contrib `elasticsearch` exporter. Not exercised: Bindplane `http` source, `sampling` processor behaviour, the Bindplane `elasticsearch` destination, and real rollout to an agent.
- `bindplane apply` and `rollout start` succeeded server-side for `bdl-gateway` (versions 1-3, no agents attached, rollout status Stable).
- Metrics reach no Elasticsearch index (legacy `elasticsearch` type carries logs/traces; `elasticsearch_otlp` needs an APM server). Metrics are for S3 and Dynatrace.
- Parse statements for the `http` source and TCP/UDP field names after `parse_to: attributes` follow the admiral-demo behaviour; verify on first gateway run.

## Pass 2 (live, 2026-12-08)
Measured on the managed gateway (60 s windows): default noise filter + 50% sampling 68.2% logs reduction (3268 in, 1040 out), reduction off 0.1%, DEBUG drop only 13.1%. Live toggles required fix D11 (they dropped non-Elasticsearch destinations). TESTED.
